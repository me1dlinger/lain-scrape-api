// Runs the full server with fixture providers instead of real upstreams.
//
// Used for manual smoke tests on a host without outbound access:
//
//   PORT=18114 DATA_DIR=/tmp/lain-scrape-fake dart run tool/serve_fake.dart
//
// It exercises the same routing, auth, job and persistence paths as the real
// binary; only the provider results are fixed.
import 'dart:async';
import 'dart:io';

import 'package:lain_scrape_api/app.dart';
import 'package:lain_scrape_api/app_config.dart';
import 'package:lain_scrape_api/model/lyrics.dart';
import 'package:lain_scrape_api/model/scrape_candidate.dart';
import 'package:lain_scrape_api/providers/provider_base.dart';
import 'package:lain_scrape_api/service/source_runtime.dart';
import 'package:lain_scrape_api/service/upstream_client.dart';

class _NoNetwork implements UpstreamClient {
  @override
  Future<UpstreamResponse> get(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async => throw UpstreamFailure('fixture provider has no upstream', network: true);

  @override
  Future<UpstreamResponse> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Duration? timeout,
  }) async => throw UpstreamFailure('fixture provider has no upstream', network: true);

  @override
  void close() {}
}

class FixtureProvider extends ScrapeProvider {
  FixtureProvider({
    required super.cache,
    required super.runtime,
    required super.cacheConfig,
    required this.entries,
    required this.lyricsText,
  }) : super(client: _NoNetwork());

  final List<RawCandidate> entries;
  final String lyricsText;

  @override
  Future<List<RawCandidate>> fetchSearch(
    String keyword, {
    required bool interactive,
  }) async => entries;

  @override
  Future<RawCandidate?> fetchDetail(
    String sourceId, {
    required bool interactive,
  }) async => entries.where((item) => item.sourceId == sourceId).firstOrNull;

  @override
  Future<LyricsPayload?> fetchLyrics(
    String sourceId, {
    required bool interactive,
  }) async => LyricsPayload(
    source: runtime.id,
    sourceId: sourceId,
    text: lyricsText,
    fetchedAt: DateTime.now().millisecondsSinceEpoch,
  );
}

RawCandidate _song(String source, String id, String title) => RawCandidate(
  source: source,
  sourceId: id,
  title: title,
  artist: '周杰伦',
  album: '叶惠美',
  year: 2003,
  track: 3,
  hasLyrics: true,
);

Future<void> main() async {
  final config = AppConfig.load(
    environment: {
      ...Platform.environment,
      'NETEASE_ENABLED': 'true',
      'QQ_ENABLED': 'true',
    },
  );
  final app = await App.boot(
    config,
    providerFactory: (cache, metrics) => {
      'netease': FixtureProvider(
        cache: cache,
        runtime: SourceRuntime(config: config.source('netease')),
        cacheConfig: config.cache,
        entries: [_song('netease', '186016', '晴天')],
        lyricsText: '[00:01.00]故事的小黄花\n[00:05.00]从出生那年就飘着',
      ),
      'qq': FixtureProvider(
        cache: cache,
        runtime: SourceRuntime(config: config.source('qq')),
        cacheConfig: config.cache,
        entries: [_song('qq', '0039MnYb0qxYhV', '晴天')],
        lyricsText: '[00:01.00]故事的小黄花',
      ),
    },
  );
  final server = await app.serve(port: config.port);
  stdout.writeln(
    'fixture server on http://127.0.0.1:${server.port} '
    '(api key ${config.apiKey}, data ${config.dataDir})',
  );
  Future<void> shutdown() async {
    await server.close(force: true);
    await app.close();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen((_) => unawaited(shutdown()));
  ProcessSignal.sigterm.watch().listen((_) => unawaited(shutdown()));
}
