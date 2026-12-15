import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:lain_scrape_api/app.dart';
import 'package:lain_scrape_api/app_config.dart';
import 'package:lain_scrape_api/model/api_error.dart';
import 'package:lain_scrape_api/model/lyrics.dart';
import 'package:lain_scrape_api/model/scrape_candidate.dart';
import 'package:lain_scrape_api/providers/provider_base.dart';
import 'package:lain_scrape_api/service/source_runtime.dart';
import 'package:image/image.dart' as img;
import 'package:lain_scrape_api/service/upstream_client.dart';
import 'package:shelf/shelf.dart';

/// An offline upstream: every request fails loudly. Fake providers never call
/// it; a call means a test leaked into the network.
class OfflineClient implements UpstreamClient {
  @override
  Future<UpstreamResponse> get(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async => throw UpstreamFailure('no network in tests', network: true);

  @override
  Future<UpstreamResponse> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Duration? timeout,
  }) async => throw UpstreamFailure('no network in tests', network: true);

  @override
  void close() {}
}

/// An upstream that serves [bytes] for every image request and counts calls.
class FakeUpstream implements UpstreamClient {
  FakeUpstream(this.bytes, {this.failStatus});

  final Uint8List bytes;
  int? failStatus;
  int gets = 0;
  final List<Uri> requested = [];

  /// When set, a GET waits for the completer, so tests can overlap requests.
  Completer<void>? gate;

  @override
  Future<UpstreamResponse> get(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async {
    gets++;
    requested.add(url);
    final wait = gate;
    if (wait != null) {
      await wait.future;
    }
    final status = failStatus ?? 200;
    return UpstreamResponse(
      statusCode: status,
      bodyBytes: status == 200 ? bytes : Uint8List(0),
      headers: const {'content-type': 'image/jpeg'},
      url: url,
    );
  }

  @override
  Future<UpstreamResponse> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Duration? timeout,
  }) async => throw StateError('fake upstream does not accept POST');

  @override
  void close() {}
}

class FakeProvider extends ScrapeProvider {
  FakeProvider({
    required super.cache,
    required super.runtime,
    required super.cacheConfig,
    required super.client,
    this.candidates = const [],
    this.detailCandidate,
    this.lyricText,
    this.searchFailure,
    this.detailFailure,
    this.lyricsFailure,
  });

  final List<RawCandidate> candidates;
  final RawCandidate? detailCandidate;
  final String? lyricText;
  final ApiFailure? searchFailure;
  final ApiFailure? detailFailure;
  final ApiFailure? lyricsFailure;

  int searchCalls = 0;
  int detailCalls = 0;
  int lyricsCalls = 0;

  @override
  Future<List<RawCandidate>> fetchSearch(
    String keyword, {
    required bool interactive,
  }) async {
    searchCalls++;
    if (searchFailure != null) {
      throw searchFailure!;
    }
    return candidates;
  }

  @override
  Future<RawCandidate?> fetchDetail(
    String sourceId, {
    required bool interactive,
  }) async {
    detailCalls++;
    if (detailFailure != null) {
      throw detailFailure!;
    }
    return detailCandidate ??
        candidates.where((item) => item.sourceId == sourceId).firstOrNull;
  }

  @override
  Future<LyricsPayload?> fetchLyrics(
    String sourceId, {
    required bool interactive,
  }) async {
    lyricsCalls++;
    if (lyricsFailure != null) {
      throw lyricsFailure!;
    }
    final text = lyricText;
    if (text == null) {
      return null;
    }
    return LyricsPayload(
      source: runtime.id,
      sourceId: sourceId,
      text: text,
      fetchedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class TestApp {
  TestApp(this.app, this.dir);

  final App app;
  final Directory dir;

  Future<void> close() async {
    await app.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows can keep the WAL file open briefly; nothing depends on it.
    }
  }

  Future<Response> request(
    String method,
    String path, {
    Map<String, String> headers = const {},
    Object? body,
    bool authenticated = true,
    String key = 'test-key',
  }) {
    final merged = <String, String>{
      'x-api-key': key,
      if (authenticated) ...headers,
    };
    if (!authenticated) {
      merged.remove('x-api-key');
      merged.addAll(headers);
    }
    final payload = body == null
        ? null
        : (body is String ? body : jsonEncode(body));
    return _dispatch(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        headers: merged,
        body: payload,
      ),
    );
  }

  Future<Response> _dispatch(Request request) async =>
      await app.handler(request);

  Future<Map<String, dynamic>> json(
    String method,
    String path, {
    Map<String, String> headers = const {},
    Object? body,
    bool authenticated = true,
    String key = 'test-key',
  }) async {
    final response = await request(
      method,
      path,
      headers: {
        if (body != null) 'content-type': 'application/json',
        ...headers,
      },
      body: body,
      authenticated: authenticated,
      key: key,
    );
    final text = await response.readAsString();
    return jsonDecode(text) as Map<String, dynamic>;
  }
}

/// Builds a fully offline service instance with fake providers.
Future<TestApp> createTestApp({
  List<RawCandidate> candidates = const [],
  String? lyricText = 'plain lyrics',
  ApiFailure? searchFailure,
  Map<String, ApiFailure>? failures,
  List<String>? enabledSources,
  bool? enabled,
  UpstreamClient? providerClient,
  Map<String, String> extraEnv = const {},
}) async {
  final dir = Directory.systemTemp.createTempSync('lain-scrape-test-');
  final enabledIds = enabledSources ?? const ['netease', 'qq'];
  final env = <String, String>{
    'DATA_DIR': dir.path,
    'API_KEY': 'test-key',
    'PORT': '0',
    'CONFIG_FILE': '${dir.path}/missing.conf',
    'LOG_RETENTION_DAYS': '30',
    'RATE_LIMIT_PER_MINUTE': '6000',
    'NETEASE_ENABLED': '${enabled ?? enabledIds.contains('netease')}',
    'QQ_ENABLED': '${enabled ?? enabledIds.contains('qq')}',
    'JOBS_START_DELAY_MAX_MS': '0',
    'JOBS_DELAY_MS': '0',
    'JOBS_JITTER_MS': '0',
    ...extraEnv,
  };
  final config = AppConfig.load(environment: env);
  final app = await App.boot(
    config,
    providerFactory: (cache, metrics) {
      final providers = <String, ScrapeProvider>{};
      for (final id in const ['netease', 'qq']) {
        final runtime = SourceRuntime(config: config.source(id));
        providers[id] = FakeProvider(
          cache: cache,
          runtime: runtime,
          cacheConfig: config.cache,
          client: providerClient ?? OfflineClient(),
          candidates: candidates
              .where((item) => item.source == id)
              .toList(growable: false),
          lyricText: lyricText,
          searchFailure:
              failures?[id] ?? (id == 'netease' ? searchFailure : null),
        );
      }
      return providers;
    },
    resumeJobs: false,
  );
  return TestApp(app, dir);
}

RawCandidate candidate({
  String source = 'netease',
  String sourceId = '1',
  String title = '晴天',
  String artist = '周杰伦',
  String album = '叶惠美',
  int? year = 2003,
  int? track = 3,
  String? coverUrl,
}) => RawCandidate(
  source: source,
  sourceId: sourceId,
  title: title,
  artist: artist,
  album: album,
  year: year,
  track: track,
  coverUrl: coverUrl,
  hasLyrics: true,
);

/// A 1x1 JPEG built at runtime so image tests need no fixture file.
Uint8List tinyJpeg() => Uint8List.fromList(
  img.encodeJpg(img.Image(width: 1, height: 1)),
);
