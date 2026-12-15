import 'dart:async';
import 'dart:math';

import '../app_config.dart';
import '../model/api_error.dart';
import '../model/lyrics.dart';
import '../model/scoring.dart';
import '../model/scrape_candidate.dart';
import '../model/scrape_key.dart';
import '../providers/provider_base.dart';
import 'cache_store.dart';
import 'image_store.dart';
import 'metrics.dart';

/// Search knobs from a `/scrape/search` request (already validated).
class SearchOptions {
  const SearchOptions({
    this.sources = const [],
    this.mode = 'first',
    this.parallelSources = 0,
    this.sourcePriority = const [],
    this.limitPerSource = 5,
    this.excludeIds = const [],
    this.score = true,
    this.includeUpstreamUrl = false,
    this.timeoutMs,
    this.refresh = false,
  });

  final List<String> sources;
  final String mode;
  final int parallelSources;
  final List<String> sourcePriority;
  final int limitPerSource;
  final List<String> excludeIds;
  final bool score;
  final bool includeUpstreamUrl;
  final int? timeoutMs;
  final bool refresh;
}

class SearchOutcome {
  SearchOutcome({
    required this.key,
    required this.normalizedKeyword,
    required this.groups,
    required this.errors,
    required this.cache,
    required this.elapsedMs,
  });

  final ScrapeKey key;
  final String normalizedKeyword;
  final Map<String, List<ScrapeCandidate>> groups;
  final Map<String, ApiFailure> errors;
  final CacheInfo cache;
  final int elapsedMs;

  Iterable<ScrapeCandidate> get allCandidates => groups.values.expand((g) => g);

  ScrapeCandidate? get best {
    ScrapeCandidate? winner;
    for (final candidate in allCandidates) {
      if (winner == null || candidate.score > winner.score) {
        winner = candidate;
      }
    }
    return winner;
  }

  bool get isEmpty => groups.values.every((group) => group.isEmpty);
}

/// Runs a ScrapeKey against the enabled providers with ranking, per-source
/// error isolation and the candidate-level cache.
class SearchService {
  SearchService({
    required this.config,
    required this.providers,
    required this.cache,
    required this.images,
    required this.metrics,
  });

  final AppConfig config;
  final Map<String, ScrapeProvider> providers;
  final CacheStore cache;
  final ImageStore images;
  final Metrics metrics;

  final Map<String, List<int>> _swapHistory = {};

  Future<SearchOutcome> search(
    ScrapeKey key,
    SearchOptions options, {
    bool interactive = true,
  }) async {
    final started = DateTime.now();
    final completed = key.complete().withExcludeIds(
      options.excludeIds.isEmpty ? key.excludeIds : options.excludeIds,
    );
    final normalizedKeyword = completed.normalizedKeyword;
    if (normalizedKeyword.isEmpty) {
      throw ApiFailure.invalidKey(
        'key must provide at least one of title, artist or album',
      );
    }
    _checkSwapBudget(completed);
    metrics.searchRequests++;

    final selection = _selectSources(options, completed);
    final sources = selection.sources;
    final errors = selection.errors;
    if (sources.isEmpty) {
      return SearchOutcome(
        key: completed,
        normalizedKeyword: normalizedKeyword,
        groups: {},
        errors: errors,
        cache: const CacheInfo(hit: false),
        elapsedMs: 0,
      );
    }

    final cacheKey =
        'candidates:${completed.keyHash}:${sources.join(',')}';
    if (!options.refresh && options.mode != 'first') {
      final entry = cache.lookup(cacheKey);
      if (entry != null) {
        metrics.searchCacheHits++;
        final cachedGroups = _decodeGroups(entry.value);
        return SearchOutcome(
          key: completed,
          normalizedKeyword: normalizedKeyword,
          groups: _materialize(completed, cachedGroups, options, sources),
          errors: errors,
          cache: CacheInfo(
            hit: true,
            ageMs: entry.ageMs,
            expiresAt: entry.expiresAt,
          ),
          elapsedMs: DateTime.now().difference(started).inMilliseconds,
        );
      }
    }
    metrics.searchCacheMisses++;

    final deadline = options.timeoutMs == null
        ? null
        : started.add(Duration(milliseconds: options.timeoutMs!));
    final rawGroups = await _querySources(
      completed,
      options,
      sources,
      errors,
      deadline,
      interactive,
    );

    if (rawGroups.isNotEmpty && options.mode != 'first') {
      final stored = cache.putJson(
        cacheKey,
        {
          'groups': {
            for (final entry in rawGroups.entries)
              entry.key: entry.value.map((raw) => raw.toJson()).toList(),
          },
        },
        ttl: config.cache.candidatesTtl,
      );
      return SearchOutcome(
        key: completed,
        normalizedKeyword: normalizedKeyword,
        groups: _materialize(completed, rawGroups, options, sources),
        errors: errors,
        cache: CacheInfo(
          hit: false,
          expiresAt: stored.expiresAt,
        ),
        elapsedMs: DateTime.now().difference(started).inMilliseconds,
      );
    }

    return SearchOutcome(
      key: completed,
      normalizedKeyword: normalizedKeyword,
      groups: _materialize(completed, rawGroups, options, sources),
      errors: errors,
      cache: const CacheInfo(hit: false),
      elapsedMs: DateTime.now().difference(started).inMilliseconds,
    );
  }

  _Selection _selectSources(SearchOptions options, ScrapeKey key) {
    // Default to every configured source, not only the enabled ones: a
    // disabled source must still show up as a per-source error instead of
    // silently disappearing from the response.
    final requested =
        options.sources.isEmpty ? providers.keys.toList() : options.sources;
    final errors = <String, ApiFailure>{};
    final available = <String>[];
    for (final source in requested) {
      if (available.contains(source)) {
        continue;
      }
      final provider = providers[source];
      if (provider == null) {
        errors[source] = ApiFailure.upstreamError(
          source,
          'unknown source',
        );
        continue;
      }
      if (!provider.config.enabled) {
        errors[source] = ApiFailure.upstreamError(
          source,
          'source is disabled',
        );
        continue;
      }
      available.add(source);
    }
    if (options.mode == 'first') {
      final priority = <String, int>{};
      for (var index = 0; index < options.sourcePriority.length; index++) {
        priority[options.sourcePriority[index]] = index;
      }
      final requestedOrder = <String, int>{
        for (var index = 0; index < requested.length; index++)
          requested[index]: index,
      };
      available.sort((left, right) {
        final byOption = (priority[left] ?? 1000) - (priority[right] ?? 1000);
        if (byOption != 0) {
          return byOption;
        }
        final byConfig =
            (providers[left]?.config.priority ?? 0) -
            (providers[right]?.config.priority ?? 0);
        if (byConfig != 0) {
          return byConfig;
        }
        return (requestedOrder[left] ?? 0) - (requestedOrder[right] ?? 0);
      });
    }
    return _Selection(available, errors);
  }

  Future<Map<String, List<RawCandidate>>> _querySources(
    ScrapeKey key,
    SearchOptions options,
    List<String> sources,
    Map<String, ApiFailure> errors,
    DateTime? deadline,
    bool interactive,
  ) async {
    final rawGroups = <String, List<RawCandidate>>{};
    if (options.mode == 'first') {
      for (final source in sources) {
        try {
          final raw = await _call(
            providers[source]!,
            key,
            options,
            deadline,
            interactive,
          );
          rawGroups[source] = raw;
          if (raw.isNotEmpty) {
            break;
          }
        } on ApiFailure catch (failure) {
          errors[source] = failure;
        }
      }
      return rawGroups;
    }

    final limit = options.parallelSources <= 0
        ? sources.length
        : min(options.parallelSources, sources.length);
    final results = List<List<RawCandidate>?>.filled(sources.length, null);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= sources.length) {
          return;
        }
        final source = sources[index];
        try {
          results[index] = await _call(
            providers[source]!,
            key,
            options,
            deadline,
            interactive,
          );
        } on ApiFailure catch (failure) {
          errors[source] = failure;
        } catch (error) {
          errors[source] = ApiFailure.upstreamError(source, '$error');
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < min(limit, sources.length); i++) worker(),
    ]);
    for (var index = 0; index < sources.length; index++) {
      final raw = results[index];
      if (raw != null && raw.isNotEmpty) {
        rawGroups[sources[index]] = raw;
      }
    }
    return rawGroups;
  }

  Future<List<RawCandidate>> _call(
    ScrapeProvider provider,
    ScrapeKey key,
    SearchOptions options,
    DateTime? deadline,
    bool interactive,
  ) {
    final future = provider.search(
      key.normalizedKeyword,
      interactive: interactive,
      refresh: options.refresh,
    );
    if (deadline == null) {
      return future;
    }
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      throw ApiFailure.upstreamError(provider.id, 'search timed out');
    }
    return future.timeout(
      remaining,
      onTimeout: () =>
          throw ApiFailure.upstreamError(provider.id, 'search timed out'),
    );
  }

  Map<String, List<ScrapeCandidate>> _materialize(
    ScrapeKey key,
    Map<String, List<RawCandidate>> rawGroups,
    SearchOptions options,
    List<String> sources,
  ) {
    final groups = <String, List<ScrapeCandidate>>{};
    for (final source in sources) {
      final raw = rawGroups[source];
      if (raw == null || raw.isEmpty) {
        continue;
      }
      final ranked = rankCandidates(
        key,
        raw,
        limit: options.limitPerSource,
        score: options.score,
      );
      final items = <ScrapeCandidate>[];
      for (final candidate in ranked) {
        final url = candidate.raw.coverUrl;
        if (url != null && url.isNotEmpty) {
          // One cheap upsert per candidate: no download until the browser asks.
          images.recordSource(source: candidate.raw.source, url: url);
        }
        items.add(
          ScrapeCandidate(
            raw: candidate.raw,
            score: candidate.score,
            image: _imageFor(candidate.raw),
          ),
        );
      }
      groups[source] = items;
    }
    return groups;
  }

  StoredImageMeta? _imageFor(RawCandidate raw) {
    final url = raw.coverUrl;
    if (url == null || url.isEmpty) {
      return null;
    }
    return images.lookupForUrl(raw.source, url);
  }

  Map<String, List<RawCandidate>> _decodeGroups(String value) {
    final decoded = cache.decode(value);
    final root = decoded is Map ? decoded['groups'] : null;
    final groups = <String, List<RawCandidate>>{};
    if (root is! Map) {
      return groups;
    }
    for (final entry in root.entries) {
      final key = '${entry.key}';
      final list = entry.value;
      if (list is! List) {
        continue;
      }
      groups[key] = [
        for (final item in list)
          if (item is Map) RawCandidate.fromJson(item.cast<String, Object?>()),
      ];
    }
    return groups;
  }

  void _checkSwapBudget(ScrapeKey key) {
    if (key.excludeIds.isEmpty) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final history = _swapHistory.putIfAbsent(key.keyHash, () => []);
    history.removeWhere((at) => now - at > 60000);
    if (history.length >= 3) {
      final retryAfter = 60000 - (now - history.first);
      throw ApiFailure.clientThrottled(
        'too many refreshes for this key, retry later',
        retryAfterMs: max(1000, retryAfter),
      );
    }
    history.add(now);
  }

  Map<String, Object?> statusMap() => {
    'sources': providers.values.map((provider) => provider.runtime.toJson()).toList(),
  };

  Map<String, Object?> healthBudget() => {
    for (final provider in providers.values)
      provider.id: provider.runtime.budgetJson(),
  };

  void close() {
    for (final provider in providers.values) {
      provider.close();
    }
  }
}

class _Selection {
  _Selection(this.sources, this.errors);

  final List<String> sources;
  final Map<String, ApiFailure> errors;
}
