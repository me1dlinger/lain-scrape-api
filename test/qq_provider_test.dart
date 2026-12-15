import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:lain_scrape_api/app_config.dart';
import 'package:lain_scrape_api/model/scrape_candidate.dart';
import 'package:lain_scrape_api/providers/qq_provider.dart';
import 'package:lain_scrape_api/service/cache_store.dart';
import 'package:lain_scrape_api/service/source_runtime.dart';
import 'package:lain_scrape_api/service/upstream_client.dart';
import 'package:lain_scrape_api/shared/sqlite_bootstrap.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// Answers the musicu POST and the legacy GET with the payloads a test sets.
class ShapeClient implements UpstreamClient {
  ShapeClient({this.musicu, this.legacy});

  final Map<String, Object?>? musicu;
  final Map<String, Object?>? legacy;
  int posts = 0;
  int gets = 0;

  @override
  Future<UpstreamResponse> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Duration? timeout,
  }) async {
    posts++;
    return _response(url, musicu);
  }

  @override
  Future<UpstreamResponse> get(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async {
    gets++;
    return _response(url, legacy);
  }

  UpstreamResponse _response(Uri url, Map<String, Object?>? payload) =>
      UpstreamResponse(
        statusCode: 200,
        bodyBytes: Uint8List.fromList(utf8.encode(jsonEncode(payload ?? {}))),
        headers: const {'content-type': 'application/json'},
        url: url,
      );

  @override
  void close() {}
}

const musicuSong = <String, Object?>{
  'mid': '0039MnYb0qxYhV',
  'name': '晴天',
  'singer': [
    {'name': '周杰伦'},
  ],
  'album': {'name': '叶惠美', 'mid': '002fRO0N4FftzY'},
  'time_public': '2003-07-31',
  'interval': 269,
  'index_album': 3,
};

const legacySong = <String, Object?>{
  'songmid': '0039MnYb0qxYhV',
  'songname': '晴天',
  'singer': [
    {'name': '周杰伦'},
  ],
  'album': {'name': '叶惠美', 'mid': '002fRO0N4FftzY'},
  'pubtime': 1059667200,
  'interval': 269,
  'index_album': 3,
};

Map<String, Object?> musicuPayload(Object? song) => {
  'req_1': {
    'code': 0,
    'data': {
      'body': {'song': song},
    },
  },
};

Map<String, Object?> legacyPayload(Object? song) => {
  'code': 0,
  'data': {
    'song': song,
  },
};

QqProvider buildQqProvider(ShapeClient client) {
  ensureSqliteLibrary();
  final dir = Directory.systemTemp.createTempSync('lain-qq-test-');
  final config = AppConfig.load(
    environment: {
      'DATA_DIR': dir.path,
      'API_KEY': 'test-key',
      'PORT': '0',
      'CONFIG_FILE': '${dir.path}/missing.conf',
      'QQ_ENABLED': 'true',
    },
  );
  final db = sqlite3.openInMemory();
  final cache = CacheStore(db);
  addTearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });
  return QqProvider(
    client: client,
    cache: cache,
    runtime: SourceRuntime(config: config.source('qq')),
    cacheConfig: config.cache,
  );
}

void expectCandidate(List<RawCandidate> candidates) {
  final raw = candidates.single;
  expect(raw.sourceId, '0039MnYb0qxYhV');
  expect(raw.title, '晴天');
  expect(raw.artist, '周杰伦');
  expect(raw.album, '叶惠美');
  expect(raw.year, 2003);
  expect(raw.track, 3);
  expect(raw.coverUrl, contains('002fRO0N4FftzY.jpg'));
}

void main() {
  test('musicu maps body.song.list', () async {
    final client = ShapeClient(
      musicu: musicuPayload({
        'curnum': 1,
        'curpage': 1,
        'list': [musicuSong],
      }),
    );
    final provider = buildQqProvider(client);
    final candidates = await provider.fetchSearch('晴天', interactive: false);
    expectCandidate(candidates);
    expect(client.posts, 1);
    expect(client.gets, 0, reason: 'legacy fallback must not run');
  });

  test('musicu tolerates a plain song array', () async {
    final client = ShapeClient(musicu: musicuPayload([musicuSong]));
    final provider = buildQqProvider(client);
    final candidates = await provider.fetchSearch('晴天', interactive: false);
    expectCandidate(candidates);
  });

  test('legacy maps data.song.list when musicu is empty', () async {
    final client = ShapeClient(
      musicu: musicuPayload({
        'curnum': 0,
        'curpage': 1,
        'list': <Object?>[],
      }),
      legacy: legacyPayload({
        'curnum': 20,
        'curpage': 1,
        'list': [legacySong],
      }),
    );
    final provider = buildQqProvider(client);
    final candidates = await provider.fetchSearch('晴天', interactive: false);
    expectCandidate(candidates);
    expect(client.posts, 1);
    expect(client.gets, 1);
  });

  test('legacy tolerates a plain song array', () async {
    final client = ShapeClient(
      musicu: musicuPayload({'curnum': 0, 'list': <Object?>[]}),
      legacy: legacyPayload([legacySong]),
    );
    final provider = buildQqProvider(client);
    final candidates = await provider.fetchSearch('晴天', interactive: false);
    expectCandidate(candidates);
  });
}
