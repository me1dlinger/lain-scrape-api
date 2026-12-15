import '../app_config.dart';
import '../model/lyrics.dart';
import '../model/normalize.dart';
import '../model/scrape_candidate.dart';
import '../model/scrape_key.dart';
import '../service/cache_store.dart';
import '../service/source_runtime.dart';
import '../service/upstream_client.dart';

/// One upstream metadata source. Implementations only talk to the network in
/// [fetchSearch] / [fetchDetail] / [fetchLyrics]; everything else (cache,
/// single-flight, admission control, breaker) happens here.
abstract class ScrapeProvider {
  ScrapeProvider({
    required this.client,
    required this.cache,
    required this.runtime,
    required this.cacheConfig,
  });

  final UpstreamClient client;
  final CacheStore cache;
  final SourceRuntime runtime;
  final CacheConfig cacheConfig;

  String get id => runtime.id;
  SourceConfig get config => runtime.config;

  Duration get timeout => Duration(milliseconds: config.timeoutMs);

  Future<List<RawCandidate>> search(
    String keyword, {
    required bool interactive,
    bool refresh = false,
  }) async {
    final normalized = normalizeMetadataText(keyword);
    final key = 'search:$id:${sha256Hex(normalized)}';
    if (!refresh) {
      final cached = cache.lookupJson(key);
      if (cached is List) {
        return _decodeList(cached);
      }
    }
    return cache.singleFlight<List<RawCandidate>>(key, () async {
      if (!refresh) {
        final again = cache.lookupJson(key);
        if (again is List) {
          return _decodeList(again);
        }
      }
      final result = await fetchSearch(keyword, interactive: interactive);
      cache.putJson(
        key,
        result.map((candidate) => candidate.toJson()).toList(),
        ttl: result.isEmpty ? cacheConfig.negativeTtl : cacheConfig.searchTtl,
      );
      return result;
    });
  }

  Future<RawCandidate?> detail(
    String sourceId, {
    required bool interactive,
    bool refresh = false,
  }) async {
    final key = 'detail:$id:$sourceId';
    if (!refresh) {
      final cached = cache.lookupJson(key);
      if (cached is Map) {
        return RawCandidate.fromJson(cached.cast<String, Object?>());
      }
    }
    return cache.singleFlight<RawCandidate?>(key, () async {
      if (!refresh) {
        final again = cache.lookupJson(key);
        if (again is Map) {
          return RawCandidate.fromJson(again.cast<String, Object?>());
        }
      }
      final result = await fetchDetail(sourceId, interactive: interactive);
      if (result != null) {
        cache.putJson(key, result.toJson(), ttl: cacheConfig.detailTtl);
      }
      return result;
    });
  }

  Future<LyricsPayload?> lyrics(
    String sourceId, {
    required bool interactive,
    bool refresh = false,
  }) async {
    final key = 'lyrics:$id:$sourceId';
    if (!refresh) {
      final cached = cache.lookupJson(key);
      if (cached is Map) {
        return _cachedLyrics(sourceId, cached.cast<String, Object?>());
      }
    }
    return cache.singleFlight<LyricsPayload?>(key, () async {
      if (!refresh) {
        final again = cache.lookupJson(key);
        if (again is Map) {
          return _cachedLyrics(sourceId, again.cast<String, Object?>());
        }
      }
      final result = await fetchLyrics(sourceId, interactive: interactive);
      final fetchedAt = DateTime.now().millisecondsSinceEpoch;
      if (result == null || result.isEmpty) {
        cache.putJson(
          key,
          {'text': '', 'fetchedAt': fetchedAt},
          ttl: cacheConfig.emptyLyricsTtl,
        );
        return result;
      }
      cache.putJson(
        key,
        {
          'text': result.text,
          if (result.translated != null) 'translated': result.translated,
          'fetchedAt': fetchedAt,
        },
        ttl: cacheConfig.lyricsTtl,
      );
      return result.withFetchedAt(fetchedAt);
    });
  }

  LyricsPayload _cachedLyrics(String sourceId, Map<String, Object?> map) =>
      LyricsPayload(
        source: id,
        sourceId: sourceId,
        text: map['text'] as String? ?? '',
        translated: map['translated'] as String?,
        fetchedAt: (map['fetchedAt'] as num?)?.toInt(),
        cache: CacheInfo(hit: true),
      );

  Future<List<RawCandidate>> fetchSearch(
    String keyword, {
    required bool interactive,
  });

  Future<RawCandidate?> fetchDetail(
    String sourceId, {
    required bool interactive,
  });

  Future<LyricsPayload?> fetchLyrics(
    String sourceId, {
    required bool interactive,
  });

  List<RawCandidate> _decodeList(List<Object?> items) => items
      .whereType<Map<String, Object?>>()
      .map(RawCandidate.fromJson)
      .toList();

  void close() => client.close();
}
