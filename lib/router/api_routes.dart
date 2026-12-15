import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../app.dart';
import '../model/api_error.dart';
import '../model/scrape_candidate.dart';
import '../model/scrape_key.dart';
import '../service/job_service.dart';
import '../service/search_service.dart';
import '../service/upstream_client.dart';
import '../shared/response.dart';
import '../shared/service_info.dart';

/// All JSON endpoints, plus the small auth surface the console uses.
class ApiRoutes {
  ApiRoutes(this.app);

  final App app;

  Router get router => Router()
    ..get('/health', _liveness)
    ..get('/api/v1/health', _health)
    ..post('/api/v1/scrape/search', _search)
    ..post('/api/v1/scrape/batch', _batch)
    ..get('/api/v1/jobs', _jobs)
    ..get('/api/v1/jobs/<id>', _job)
    ..get('/api/v1/jobs/<id>/results', _jobResults)
    ..post('/api/v1/jobs/<id>/cancel', _jobCancel)
    ..get('/api/v1/sources', _sources)
    ..get('/api/v1/images/<imageId>', _image)
    ..head('/api/v1/images/<imageId>', _image)
    ..post('/api/v1/scrape/resolve', _resolve)
    ..get('/api/v1/lyrics', _lyrics)
    ..post('/api/v1/lyrics/batch', _lyricsBatch)
    ..get('/api/v1/stats', _stats)
    ..get('/api/logs', _logs)
    ..post('/api/auth/login', _login)
    ..get('/api/auth/login', _loginMethod)
    ..post('/api/auth/logout', _logout)
    ..get('/api/auth/logout', _logout)
    ..get('/api/auth/session', _session);

  // ------------------------------------------------------------------ basics

  Response _liveness(Request request) => app.plain(request, {
    'status': 'ok',
    'service': 'lain-scrape-api',
    'version': serviceVersion,
    'uptimeMs': app.uptimeMs,
  });

  Response _health(Request request) => app.plain(request, {
    'ok': true,
    'version': serviceVersion,
    'uptimeMs': app.uptimeMs,
    'startedAt': app.metrics.startedAt.toUtc().toIso8601String(),
    'sources': [
      for (final provider in app.providers.values) provider.runtime.toJson(),
    ],
    'cache': app.cache.stats(),
    'budget': app.search.healthBudget(),
    'jobs': app.jobs.stats(),
  });

  Response _sources(Request request) => app.ok(request, {
    'sources': [
      for (final provider in app.providers.values) provider.runtime.toJson(),
    ],
  });

  // ------------------------------------------------------------------ search

  Future<Response> _search(Request request) async {
    final body = await app.readJson(request);
    final keyRaw = body['key'];
    if (keyRaw is! Map) {
      throw ApiFailure.invalidKey('body.key must be an object');
    }
    final key = ScrapeKey.fromJson(
      keyRaw.map((name, value) => MapEntry('$name', value)),
    );
    final options = _searchOptions(body['options']);
    final outcome = await app.search.search(key, options);
    final requestId = _requestId(request);
    return app.ok(request, {
      'requestId': requestId,
      'key': key.complete().toJson(),
      'normalizedKeyword': outcome.normalizedKeyword,
      'groups': {
        for (final entry in outcome.groups.entries)
          entry.key: [
            for (final candidate in entry.value)
              candidate.toJson(
                baseUrl: app.config.baseUrl,
                includeUpstreamUrl: options.includeUpstreamUrl,
              ),
          ],
      },
      'errors': {
        for (final entry in outcome.errors.entries)
          entry.key: entry.value.toJson(requestId: requestId),
      },
      'elapsedMs': outcome.elapsedMs,
      'cache': outcome.cache.toJson(),
    });
  }

  Future<Response> _batch(Request request) async {
    final body = await app.readJson(request);
    final rawItems = body['items'];
    if (rawItems is! List || rawItems.isEmpty) {
      throw ApiFailure.invalidKey('body.items must be a non-empty array');
    }
    if (rawItems.length > 500) {
      throw ApiFailure.invalidKey('at most 500 items per batch');
    }
    final options = _batchOptions(body['options']);
    final items = <BatchItem>[];
    final seen = <String>{};
    for (var index = 0; index < rawItems.length; index++) {
      final raw = rawItems[index];
      if (raw is! Map) {
        throw ApiFailure.invalidKey('items[$index] must be an object');
      }
      final itemId = '${raw['itemId'] ?? ''}'.trim().isEmpty
          ? 'item_${index + 1}'
          : '${raw['itemId']}'.trim();
      if (!seen.add(itemId)) {
        throw ApiFailure.invalidKey('duplicate itemId: $itemId');
      }
      final keyRaw = raw['key'];
      if (keyRaw is! Map) {
        throw ApiFailure.invalidKey('items[$index].key must be an object');
      }
      items.add(
        BatchItem(
          itemId: itemId,
          key: ScrapeKey.fromJson(
            keyRaw.map((name, value) => MapEntry('$name', value)),
          ).complete(),
        ),
      );
    }
    final idempotencyKey = '${body['idempotencyKey'] ?? ''}'.trim();
    final record = await app.jobs.create(
      idempotencyKey: idempotencyKey.isEmpty ? null : idempotencyKey,
      items: items,
      options: options,
    );
    app.metrics.batchItems += items.length;
    final base = _base(request);
    return app.ok(
      request,
      {
        'jobId': record.id,
        'status': record.status.name,
        'total': record.total,
        'pollAfterMs': JobService.pollAfterMs,
        'statusUrl': '$base/api/v1/jobs/${record.id}',
        'resultsUrl': '$base/api/v1/jobs/${record.id}/results',
      },
      status: 202,
    );
  }

  SearchOptions _searchOptions(Object? raw) {
    if (raw != null && raw is! Map) {
      throw ApiFailure.invalidKey('body.options must be an object');
    }
    final options = raw is Map ? raw : const <Object?, Object?>{};
    var mode = '${options['mode'] ?? 'first'}';
    if (mode != 'all' && mode != 'first') {
      throw ApiFailure.invalidKey('options.mode must be all or first');
    }
    final cachePolicy = '${options['cachePolicy'] ?? 'default'}';
    if (cachePolicy != 'default' && cachePolicy != 'refresh') {
      throw ApiFailure.invalidKey(
        'options.cachePolicy must be default or refresh',
      );
    }
    final timeoutMs = _intOption(options['timeoutMs'], 'timeoutMs', 1, 60000);
    final parallelSources = _parallelOption(options['parallelSources']);
    // `parallelSources: true` is defined as "all sources, issued concurrently".
    if (parallelSources > 0) {
      mode = 'all';
    }
    return SearchOptions(
      sources: _stringList(options['sources'], 'sources'),
      mode: mode,
      parallelSources: parallelSources,
      sourcePriority: _stringList(options['sourcePriority'], 'sourcePriority'),
      limitPerSource:
          _intOption(options['limitPerSource'], 'limitPerSource', 1, 10) ?? 5,
      excludeIds: _stringList(options['excludeIds'], 'excludeIds'),
      score: _boolOption(options['score'], 'score') ?? true,
      includeUpstreamUrl:
          _boolOption(options['includeUpstreamUrl'], 'includeUpstreamUrl') ??
          false,
      timeoutMs: timeoutMs,
      refresh: cachePolicy == 'refresh',
    );
  }

  int _parallelOption(Object? raw) {
    if (raw == null) {
      return 0;
    }
    if (raw is bool) {
      return raw ? 8 : 0;
    }
    if (raw is int) {
      if (raw < 0 || raw > 8) {
        throw ApiFailure.invalidKey('options.parallelSources must be 0..8');
      }
      return raw;
    }
    throw ApiFailure.invalidKey('options.parallelSources must be a boolean');
  }

  Map<String, Object?> _batchOptions(Object? raw) {
    if (raw != null && raw is! Map) {
      throw ApiFailure.invalidKey('body.options must be an object');
    }
    final options = raw is Map ? raw : const <Object?, Object?>{};
    return {
      'sources': _stringList(options['sources'], 'sources'),
      'mode': '${options['mode'] ?? 'first'}',
      'limitPerSource':
          _intOption(options['limitPerSource'], 'limitPerSource', 1, 10) ?? 5,
      'excludeIds': _stringList(options['excludeIds'], 'excludeIds'),
      'concurrency':
          _intOption(options['concurrency'], 'concurrency', 1, 4) ?? 2,
      'concurrencyPerSource':
          _intOption(
            options['concurrencyPerSource'],
            'concurrencyPerSource',
            1,
            2,
          ) ??
          1,
      'delayMs': _intOption(options['delayMs'], 'delayMs', 0, 10000) ?? 350,
      'includeCover':
          _boolOption(options['includeCover'], 'includeCover') ?? false,
      'includeLyrics':
          _boolOption(options['includeLyrics'], 'includeLyrics') ?? false,
      'score': _boolOption(options['score'], 'score') ?? true,
      'stopOnRateLimit':
          _boolOption(options['stopOnRateLimit'], 'stopOnRateLimit') ?? true,
    };
  }

  // -------------------------------------------------------------------- jobs

  Future<Response> _jobs(Request request) async {
    final limit = intParam(request, 'limit', fallback: 20, min: 1, max: 100);
    final offset = intParam(request, 'offset', fallback: 0, min: 0, max: 100000);
    final status = param(request, 'status')?.toLowerCase();
    const allowed = {'queued', 'running', 'done', 'failed', 'cancelled'};
    if (status != null && !allowed.contains(status)) {
      throw ApiFailure.notFound('unknown job status: $status');
    }
    return app.ok(request, {
      'jobs': app.jobs.list(limit: limit, offset: offset, status: status),
      'limit': limit,
      'offset': offset,
    });
  }

  Future<Response> _job(Request request, String id) async {
    final record = await app.jobs.get(id);
    if (record == null) {
      throw ApiFailure.notFound('job not found');
    }
    final status = app.jobs.statusJson(record);
    return app.ok(request, {...status, 'job': status});
  }

  Future<Response> _jobResults(Request request, String id) async {
    final limit = intParam(request, 'limit', fallback: 20, min: 1, max: 100);
    final offset = intParam(request, 'offset', fallback: 0, min: 0, max: 100000);
    final result = await app.jobs.results(
      id,
      baseUrl: _base(request),
      offset: offset,
      limit: limit,
    );
    if (result == null) {
      throw ApiFailure.notFound('job not found');
    }
    return app.ok(request, result);
  }

  Future<Response> _jobCancel(Request request, String id) async {
    final record = await app.jobs.cancel(id);
    if (record == null) {
      throw ApiFailure.notFound('job not found');
    }
    return app.ok(request, {'job': app.jobs.statusJson(record)}, status: 202);
  }

  // ------------------------------------------------------------------ images

  Future<Response> _image(Request request, String imageId) async {
    final size = param(request, 'size') ?? '300';
    if (!app.images.sizeSupported(size)) {
      throw ApiFailure.invalidSize('size must be orig, 300 or 512');
    }
    var meta = app.images.lookup(imageId);
    if (meta == null || !app.images.fileExists(imageId)) {
      meta = await _downloadImage(imageId, meta);
    }
    final bytes = app.images.read(imageId, size);
    if (bytes == null) {
      throw ApiFailure.notFound('image unavailable');
    }
    final orig = app.images.read(imageId, 'orig');
    final etag = orig == null ? '"$imageId"' : '"${app.images.etag(imageId, orig)}"';
    final ifNoneMatch = request.headers['if-none-match']?.trim();
    final headers = {
      'content-type': meta.mime,
      'cache-control': 'private, max-age=31536000, immutable',
      'etag': etag,
      'x-image-source': meta.source,
      'access-control-allow-origin': '*',
    };
    if (ifNoneMatch != null && ifNoneMatch.split(',').map((v) => v.trim()).contains(etag)) {
      return Response.notModified(headers: headers);
    }
    if (request.method == 'HEAD') {
      return Response.ok(null, headers: headers);
    }
    return Response.ok(bytes, headers: headers);
  }

  /// Fetch a missing image from its recorded upstream coordinates.
  ///
  /// Unknown ids stay 404; upstream failures become 502, never a 500.
  Future<StoredImageMeta> _downloadImage(
    String imageId,
    StoredImageMeta? cached,
  ) async {
    final recorded = app.images.lookupSource(imageId);
    final source = recorded?.source ?? cached?.source;
    final url = recorded?.url ?? cached?.upstreamUrl;
    if (source == null || url == null) {
      throw ApiFailure.notFound('image unavailable');
    }
    final provider = app.providers[source];
    if (provider == null || !provider.config.enabled) {
      throw ApiFailure.notFound('image unavailable');
    }
    try {
      return await app.images.resolveById(
        imageId: imageId,
        source: source,
        url: url,
        client: provider.client,
        runtime: provider.runtime,
        timeout: provider.timeout,
      );
    } on ApiFailure {
      rethrow;
    } on UpstreamFailure {
      throw ApiFailure.upstreamError(source, 'image unavailable');
    } catch (_) {
      throw ApiFailure.upstreamError(source, 'image unavailable');
    }
  }

  // --------------------------------------------------------- resolve, lyrics

  Future<Response> _resolve(Request request) async {
    final body = await app.readJson(request);
    final rawItems = body['items'];
    if (rawItems is! List || rawItems.isEmpty) {
      throw ApiFailure.invalidKey('body.items must be a non-empty array');
    }
    if (rawItems.length > 20) {
      throw ApiFailure.invalidKey('at most 20 items per resolve');
    }
    final items = <Map<String, Object?>>[];
    for (final raw in rawItems) {
      if (raw is! Map) {
        throw ApiFailure.invalidKey('items must be objects');
      }
      items.add(
        await app.lyrics.resolve(
          raw.map((key, value) => MapEntry('$key', value)),
        ),
      );
    }
    return app.ok(request, {'items': items});
  }

  Future<Response> _lyrics(Request request) async {
    final source = param(request, 'source');
    final sourceId = param(request, 'sourceId');
    if (source == null || sourceId == null) {
      throw ApiFailure.invalidKey('source and sourceId are required');
    }
    final inline = boolParam(request, 'inline', fallback: true);
    final refresh = boolParam(request, 'refresh', fallback: false);
    final payload = await app.lyrics.lyrics(
      source,
      sourceId,
      inline: inline,
      refresh: refresh,
    );
    final requestId = _requestId(request);
    if (payload == null) {
      return app.ok(request, {
        'requestId': requestId,
        'source': source,
        'sourceId': sourceId,
        'lyrics': null,
        'hasLyrics': false,
      });
    }
    return app.ok(request, {
      'requestId': requestId,
      'hasLyrics': true,
      ...payload.toJson(inline: inline),
    });
  }

  Future<Response> _lyricsBatch(Request request) async {
    final body = await app.readJson(request);
    final rawItems = body['items'];
    if (rawItems is! List || rawItems.isEmpty) {
      throw ApiFailure.invalidKey('body.items must be a non-empty array');
    }
    if (rawItems.length > 50) {
      throw ApiFailure.invalidKey('at most 50 items per batch');
    }
    final items = <({String source, String sourceId})>[];
    for (final raw in rawItems) {
      if (raw is! Map) {
        throw ApiFailure.invalidKey('items must be objects');
      }
      final source = '${raw['source'] ?? ''}'.trim();
      final sourceId = '${raw['sourceId'] ?? ''}'.trim();
      if (source.isEmpty || sourceId.isEmpty) {
        throw ApiFailure.invalidKey('each item needs source and sourceId');
      }
      items.add((source: source, sourceId: sourceId));
    }
    final inline = body['inline'] is bool ? body['inline'] as bool : true;
    final refresh = body['refresh'] is bool && body['refresh'] as bool;
    final results = await app.lyrics.batchLyrics(
      items,
      inline: inline,
      refresh: refresh,
    );
    return app.ok(request, {'items': results});
  }

  // ------------------------------------------------------------------- stats

  Response _stats(Request request) => app.ok(request, {
    ...app.metrics.toJson(jobs: app.jobs.stats()),
  });

  Future<Response> _logs(Request request) async {
    final limit = intParam(request, 'limit', fallback: 50, min: 1, max: 200);
    final offset = intParam(request, 'offset', fallback: 0, min: 0, max: 1000000);
    final status = param(request, 'status');
    if (status != null &&
        !RegExp(r'^[1-5]xx$').hasMatch(status) &&
        int.tryParse(status) == null) {
      throw ApiFailure.invalidKey('status must be an HTTP code or 2xx..5xx');
    }
    final sinceRaw = param(request, 'since');
    DateTime? since;
    if (sinceRaw != null) {
      since = DateTime.tryParse(sinceRaw);
      if (since == null) {
        throw ApiFailure.invalidKey('since must be an ISO-8601 timestamp');
      }
    }
    final result = app.logs.query(
      limit: limit,
      offset: offset,
      q: param(request, 'q'),
      status: status,
      method: param(request, 'method'),
      ok: _optionalBool(param(request, 'ok')),
      since: since,
    );
    return app.ok(request, result);
  }

  // -------------------------------------------------------------------- auth

  Future<Response> _login(Request request) async {
    final credentials = await _credentials(request);
    final key = credentials.$1;
    final remember = credentials.$2;
    if (!app.auth.verifyKey(key)) {
      return failure(401, 'invalid api key');
    }
    final cookies = app.auth.loginCookies(request, remember: remember);
    final response = Response(
      200,
      body: jsonEncode({
        'code': 200,
        'msg': 'success',
        'body': {'authenticated': true},
        'authenticated': true,
      }),
      headers: apiHeaders,
    );
    return response.change(headers: {'set-cookie': cookies});
  }

  Response _loginMethod(Request request) {
    throw ApiFailure.invalidKey('use POST to sign in');
  }

  Response _logout(Request request) {
    app.revokeSession(request);
    final response = Response(
      200,
      body: jsonEncode({
        'code': 200,
        'msg': 'success',
        'body': {'authenticated': false},
        'authenticated': false,
      }),
      headers: apiHeaders,
    );
    return response.change(
      headers: {'set-cookie': app.auth.logoutCookies()},
    );
  }

  Response _session(Request request) {
    final authenticated = app.auth.isAuthenticated(request);
    return app.ok(request, {
      'authenticated': authenticated,
      if (authenticated) 'via': _credentialKind(request),
    });
  }

  String _credentialKind(Request request) {
    if (request.headers['x-api-key'] != null) {
      return 'header';
    }
    if (request.headers['authorization'] != null) {
      return 'bearer';
    }
    if (request.requestedUri.queryParameters['api_key'] != null) {
      return 'query';
    }
    return 'cookie';
  }

  Future<(String, bool)> _credentials(Request request) async {
    final text = await request.readAsString();
    final contentType = request.headers['content-type'] ?? '';
    Object? raw;
    if (text.trim().isNotEmpty) {
      if (contentType.contains('application/json') || text.trimLeft().startsWith('{')) {
        try {
          raw = jsonDecode(text);
        } on FormatException {
          throw ApiFailure.invalidKey('body must be valid JSON');
        }
      } else {
        raw = Uri.splitQueryString(text);
      }
    }
    if (raw != null && raw is! Map) {
      throw ApiFailure.invalidKey('body must be an object');
    }
    final map = raw is Map ? raw : const <Object?, Object?>{};
    final key = '${map['key'] ?? ''}'.trim();
    if (key.isEmpty) {
      throw ApiFailure.invalidKey('key is required');
    }
    final remember = map['remember'] is bool
        ? map['remember'] as bool
        : '${map['remember'] ?? ''}'.toLowerCase() == 'true';
    return (key, remember);
  }

  // ----------------------------------------------------------------- helpers

  String _base(Request request) {
    if (app.config.baseUrl.isNotEmpty) {
      return app.config.baseUrl.replaceAll(RegExp(r'/+$'), '');
    }
    final scheme = request.requestedUri.scheme;
    final host = request.headers['host'] ?? request.requestedUri.authority;
    return '$scheme://$host';
  }

  String _requestId(Request request) =>
      request.context['requestId'] as String? ?? '';

  List<String> _stringList(Object? raw, String name) {
    if (raw == null) {
      return const [];
    }
    if (raw is String) {
      return [raw];
    }
    if (raw is! List) {
      throw ApiFailure.invalidKey('options.$name must be an array');
    }
    return [for (final value in raw) '$value'];
  }

  int? _intOption(Object? raw, String name, int min, int max) {
    if (raw == null) {
      return null;
    }
    final value = raw is int ? raw : int.tryParse('$raw');
    if (value == null || value < min || value > max) {
      throw ApiFailure.invalidKey('options.$name must be $min..$max');
    }
    return value;
  }

  bool? _boolOption(Object? raw, String name) {
    if (raw == null) {
      return null;
    }
    if (raw is bool) {
      return raw;
    }
    final text = '$raw'.toLowerCase();
    if (text == 'true' || text == '1') {
      return true;
    }
    if (text == 'false' || text == '0') {
      return false;
    }
    throw ApiFailure.invalidKey('options.$name must be a boolean');
  }

  bool? _optionalBool(String? raw) => switch (raw?.toLowerCase()) {
    '1' || 'true' || 'yes' => true,
    '0' || 'false' || 'no' => false,
    _ => null,
  };
}
