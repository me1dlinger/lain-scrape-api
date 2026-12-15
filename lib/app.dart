import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:sqlite3/sqlite3.dart';

import 'app_config.dart';
import 'model/api_error.dart';
import 'providers/provider_base.dart';
import 'providers/providers.dart';
import 'router/api_routes.dart';
import 'router/page_routes.dart';
import 'service/cache_store.dart';
import 'service/image_store.dart';
import 'service/job_service.dart';
import 'service/lyrics_service.dart';
import 'service/metrics.dart';
import 'service/search_service.dart';
import 'service/source_runtime.dart';
import 'web/login_page.dart';
import 'shared/api_key_auth.dart';
import 'shared/request_log.dart';
import 'shared/response.dart';
import 'shared/sqlite_bootstrap.dart';

/// The assembled service: one SQLite database, one provider per source and
/// the HTTP handler shared by `bin/` and the tests.
class App {
  App._({
    required this.config,
    required this.cache,
    required this.images,
    required this.logs,
    required this.metrics,
    required this.auth,
    required this.providers,
    required this.search,
    required this.lyrics,
    required this.jobs,
    DateTime? startedAt,
  }) : _startedAt = startedAt ?? DateTime.now() {
    handler = _buildHandler();
  }

  final AppConfig config;
  final CacheStore cache;
  final ImageStore images;
  final RequestLogStore logs;
  final Metrics metrics;
  final ApiKeyAuth auth;
  final Map<String, ScrapeProvider> providers;
  final SearchService search;
  final LyricsService lyrics;
  final JobService jobs;

  final DateTime _startedAt;
  final Map<String, _ClientWindow> _clientWindows = {};

  late final Handler handler;

  static const int _maxBodyBytes = 1024 * 1024;

  int get uptimeMs => DateTime.now().difference(_startedAt).inMilliseconds;

  /// Opens the database, builds providers (no network I/O) and resumes jobs
  /// that were running when the process last stopped.
  static Future<App> boot(
    AppConfig config, {
    Map<String, ScrapeProvider>? providers,
    ProviderFactory? providerFactory,
    bool resumeJobs = true,
    DateTime? startedAt,
  }) async {
    ensureSqliteLibrary();
    Directory(config.dataDir).createSync(recursive: true);
    Directory(config.imageDir).createSync(recursive: true);
    final db = sqlite3.open(config.dbPath);
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA synchronous = NORMAL');
    db.execute('PRAGMA busy_timeout = 3000');
    final cache = CacheStore(db);
    final images = ImageStore(
      db: db,
      directory: config.imageDir,
      limitBytes: config.cache.imageLimitBytes,
      maxBytes: config.cache.maxImageBytes,
    );
    final metrics = Metrics(startedAt: startedAt);
    final providersMap =
        providers ??
        providerFactory?.call(cache, metrics) ??
        buildProviders(config, cache: cache, metrics: metrics);
    final sourceRuntimes = <String, SourceRuntime>{
      for (final provider in providersMap.values) provider.id: provider.runtime,
    };
    for (final source in config.sources.values) {
      sourceRuntimes.putIfAbsent(
        source.id,
        () => SourceRuntime(config: source, metrics: metrics),
      );
    }
    final search = SearchService(
      config: config,
      providers: providersMap,
      cache: cache,
      images: images,
      metrics: metrics,
    );
    final lyrics = LyricsService(
      providers: providersMap,
      images: images,
      metrics: metrics,
    );
    final jobs = JobService(
      db: db,
      config: config,
      search: search,
      lyrics: lyrics,
      images: images,
    );
    final logs = RequestLogStore(
      file: File(config.logPath),
      retentionDays: config.logRetentionDays,
    );
    await logs.open();
    final app = App._(
      config: config,
      cache: cache,
      images: images,
      logs: logs,
      metrics: metrics,
      auth: ApiKeyAuth(key: config.apiKey, cookiePrefix: 'lain_scrape'),
      providers: providersMap,
      search: search,
      lyrics: lyrics,
      jobs: jobs,
      startedAt: startedAt,
    );
    if (resumeJobs) {
      jobs.resumeUnfinished();
    }
    return app;
  }

  /// Starts the HTTP server on [port] (0 picks a free port).
  Future<HttpServer> serve({InternetAddress? address, int? port}) =>
      shelf_io.serve(
        handler,
        address ?? InternetAddress.anyIPv4,
        port ?? config.port,
      );

  Future<void> close() async {
    await jobs.awaitIdle();
    jobs.close();
    logs.close();
    for (final provider in providers.values) {
      provider.close();
    }
    cache.close();
  }

  Handler _buildHandler() {
    final api = ApiRoutes(this).router.call;
    final pages = PageRoutes(this).router.call;
    return Pipeline()
        .addMiddleware(_requestContext)
        .addMiddleware(_limits)
        .addMiddleware(_logging)
        .addMiddleware(_apiAuth)
        .addHandler(Cascade().add(api).add(pages).handler);
  }

  // ---------------------------------------------------------------- middleware

  Handler _requestContext(Handler inner) => (request) {
    final requestId =
        request.headers['x-request-id'] ?? _newRequestId();
    final enriched = request.change(
      context: {
        'requestId': requestId,
        'clientIp': clientAddress(request),
      },
    );
    return inner(enriched);
  };

  Handler _limits(Handler inner) => (request) async {
    final path = request.requestedUri.path;
    final isApi = path.startsWith('/api/');
    if (!isApi || request.method == 'OPTIONS') {
      return inner(request);
    }
    final ip = request.context['clientIp'] as String? ?? 'unknown';
    final now = DateTime.now();
    final window = _clientWindows.putIfAbsent(ip, () => _ClientWindow(now));
    if (now.difference(window.start) >= const Duration(minutes: 1)) {
      window.start = now;
      window.count = 0;
    }
    window.count++;
    final remaining = max(0, config.rateLimitPerMinute - window.count);
    if (window.count > config.rateLimitPerMinute) {
      final resetSeconds =
          const Duration(minutes: 1).inSeconds -
          now.difference(window.start).inSeconds;
      final retryAfter = max(1, resetSeconds);
      return _decorate(
        request,
        jsonResponse(
          {
            'code': 429,
            'msg': 'too many requests',
            'body': null,
            'error': ApiFailure.clientThrottled(
              'client request budget exceeded',
              retryAfterMs: retryAfter * 1000,
            ).toJson(requestId: _requestId(request)),
            'requestId': _requestId(request),
          },
          status: 429,
        ),
        remaining: 0,
        retryAfterSeconds: retryAfter,
        resetAt: window.start
            .add(const Duration(minutes: 1))
            .millisecondsSinceEpoch,
      );
    }
    final response = await inner(request);
    return _decorate(
      request,
      response,
      remaining: remaining,
      resetAt:
          window.start.add(const Duration(minutes: 1)).millisecondsSinceEpoch,
    );
  };

  Handler _apiAuth(Handler inner) => (request) {
    final path = request.requestedUri.path;
    final protected = path.startsWith('/api/v1/') || path == '/api/logs';
    if (!protected || request.method == 'OPTIONS') {
      return inner(request);
    }
    if (!isAuthenticated(request)) {
      return Future.value(
        _decorate(request, failure(403, 'invalid api key')),
      );
    }
    return inner(request);
  };

  /// Pages are gated on the server: without a valid session the visitor gets
  /// the login card instead of a flash of the console underneath it.
  Response page(Request request, Response Function() render) {
    if (!isAuthenticated(request)) {
      final response = Response.ok(
        renderLoginPage(returnTo: _returnTarget(request)),
        headers: const {
          'content-type': 'text/html; charset=utf-8',
          'cache-control': 'no-store',
        },
      );
      return _decorate(request, response);
    }
    final renewal = auth.renewalCookies(request);
    final response = _decorate(request, render());
    return renewal.isEmpty ? response : _withCookies(response, renewal);
  }

  String _returnTarget(Request request) {
    final uri = request.requestedUri;
    if (uri.path.isEmpty) return '/';
    return uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
  }

  Response _withCookies(Response response, List<String> cookies) =>
      response.change(headers: {'set-cookie': cookies});

  Handler _logging(Handler inner) => (request) async {
    final stopwatch = Stopwatch()..start();
    Response response;
    try {
      response = await inner(request);
    } on ApiFailure catch (failure) {
      response = _apiFailureResponse(request, failure);
    } catch (error, stack) {
      stderr.writeln('[lain-scrape-api] unhandled: $error\n$stack');
      response = _apiFailureResponse(
        request,
        ApiFailure(ErrorCode.internal, 'internal server error'),
      );
    }
    stopwatch.stop();
    final path = request.requestedUri.path;
    if (path.startsWith('/api/') &&
        path != '/api/logs' &&
        !path.startsWith('/api/auth/')) {
      logs.record(
        at: DateTime.now(),
        method: request.method,
        path: path,
        query: _safeQuery(request.requestedUri),
        ip: request.context['clientIp'] as String? ?? 'unknown',
        status: response.statusCode,
        durationMs: stopwatch.elapsedMilliseconds,
        userAgent: request.headers['user-agent'] ?? '',
      );
    }
    return response;
  };

  /// Server-side revocation for cookies that were logged out. The signed
  /// cookie itself stays cryptographically valid until it expires, so logout
  /// has to remember the token to make the session stop working immediately.
  final Map<String, int> _revokedSessions = {};

  bool isAuthenticated(Request request) {
    if (!auth.isAuthenticated(request)) {
      return false;
    }
    final token = _sessionToken(request);
    if (token == null) {
      return true;
    }
    final expiry = _revokedSessions[token];
    if (expiry == null) {
      return true;
    }
    if (expiry <= DateTime.now().millisecondsSinceEpoch) {
      _revokedSessions.remove(token);
      return true;
    }
    return false;
  }

  void revokeSession(Request request) {
    final token = _sessionToken(request);
    if (token == null) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    _revokedSessions.removeWhere((_, expiry) => expiry <= now);
    if (_revokedSessions.length >= 4096) {
      _revokedSessions.clear();
    }
    _revokedSessions[token] = now + const Duration(hours: 12).inMilliseconds;
  }

  String? _sessionToken(Request request) {
    final header = request.headers['cookie'];
    if (header == null) {
      return null;
    }
    for (final part in header.split(';')) {
      final value = part.trim();
      if (value.startsWith('lain_scrape_session=')) {
        final token = value.substring('lain_scrape_session='.length);
        return token.isEmpty ? null : token;
      }
    }
    return null;
  }

  // ------------------------------------------------------------------ helpers

  Response _apiFailureResponse(Request request, ApiFailure failure) {
    final requestId = _requestId(request);
    final body = <String, Object?>{
      'code': failure.status,
      'msg': failure.message,
      'body': null,
      'error': failure.toJson(requestId: requestId),
      'requestId': requestId,
    };
    final headers = <String, Object>{};
    if (failure.retryAfterMs != null) {
      headers['retry-after'] = '${(failure.retryAfterMs! / 1000).ceil()}';
    }
    if (failure.source != null) {
      headers['x-upstream-source'] = failure.source!;
    }
    return _decorate(
      request,
      Response(
        failure.status,
        body: jsonEncode(body),
        headers: {...apiHeaders, ...headers},
      ),
    );
  }

  Response _decorate(
    Request request,
    Response response, {
    int? remaining,
    int? retryAfterSeconds,
    int? resetAt,
  }) {
    final requestId = _requestId(request);
    return response.change(
      headers: {
        'access-control-allow-origin': '*',
        'access-control-allow-methods': 'GET, POST, HEAD, OPTIONS',
        'access-control-allow-headers': '*',
        'x-request-id': requestId,
        'x-content-type-options': 'nosniff',
        'referrer-policy': 'same-origin',
        if (response.statusCode < 400) ...{
          'x-ratelimit-limit': '${config.rateLimitPerMinute}',
          if (remaining != null) 'x-ratelimit-remaining': '$remaining',
          'x-ratelimit-window': '60',
          if (resetAt != null) 'x-ratelimit-reset': '$resetAt',
        },
        if (retryAfterSeconds != null) 'retry-after': '$retryAfterSeconds',
      },
    );
  }

  String _requestId(Request request) =>
      request.context['requestId'] as String? ?? _newRequestId();

  String _newRequestId() =>
      'req_${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}'
      '${Random().nextInt(1 << 24).toRadixString(16).padLeft(6, '0')}';

  /// Request logs must never contain the API key, and query payloads can be
  /// arbitrarily large; keep only the first few parameters.
  String _safeQuery(Uri uri) {
    final safe = Map<String, String>.from(uri.queryParameters)
      ..remove('token')
      ..remove('key')
      ..remove('api_key')
      ..remove('apikey');
    if (safe.isEmpty) {
      return '';
    }
    return Uri(queryParameters: safe).query;
  }

  /// Reads a JSON object body, bounded to [_maxBodyBytes].
  Future<Map<String, Object?>> readJson(Request request) async {
    final text = await request.readAsString();
    if (text.length > _maxBodyBytes) {
      throw ApiFailure(ErrorCode.tooLarge, 'request body is too large');
    }
    if (text.trim().isEmpty) {
      return const {};
    }
    Object? raw;
    try {
      raw = jsonDecode(text);
    } on FormatException {
      throw ApiFailure(ErrorCode.invalidKey, 'body must be valid JSON');
    }
    if (raw is! Map) {
      throw ApiFailure(ErrorCode.invalidKey, 'body must be a JSON object');
    }
    return raw.map((key, value) => MapEntry('$key', value));
  }

  /// Health answers the protocol shape exactly: the payload alone, without
  /// the kit envelope mirror that would duplicate every field.
  Response plain(Request request, Map<String, Object?> payload) =>
      _decorate(request, jsonResponse(payload, status: 200));

  /// Successful payloads carry the protocol fields at the top level and the
  /// kit envelope fields the console and other Lain services expect.
  Response ok(
    Request request,
    Map<String, Object?> payload, {
    int status = 200,
    String? msg,
  }) {
    return _decorate(
      request,
      jsonResponse(
        {
          ...payload,
          'code': status,
          'msg': msg ?? envelopeMsg(status),
          'body': payload,
        },
        status: status,
      ),
    );
  }
}

String envelopeMsg(int status) => switch (status) {
  202 => 'accepted',
  _ => 'success',
};

/// Test seam: builds the provider map against the app-owned cache before the
/// services are constructed.
typedef ProviderFactory =
    Map<String, ScrapeProvider> Function(CacheStore cache, Metrics metrics);

class _ClientWindow {
  _ClientWindow(this.start);

  DateTime start;
  int count = 0;
}
