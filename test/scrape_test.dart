import 'dart:convert';
import 'dart:typed_data';

import 'package:lain_scrape_api/model/api_error.dart';
import 'package:lain_scrape_api/service/source_runtime.dart';
import 'package:lain_scrape_api/service/upstream_client.dart';
import 'package:test/test.dart';

import 'support.dart';

Map<String, Object?> searchBody({
  List<String> sources = const ['netease', 'qq'],
  String keyword = '晴天|周杰伦',
  Map<String, Object?> options = const {},
}) => {
  'key': {'title': keyword.split('|').first},
  'options': {'sources': sources, 'mode': 'all', ...options},
};

class ImageClient implements UpstreamClient {
  ImageClient(this.bytes);

  final Uint8List bytes;

  @override
  Future<UpstreamResponse> get(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async => UpstreamResponse(
    statusCode: 200,
    bodyBytes: bytes,
    headers: const {'content-type': 'image/jpeg'},
    url: url,
  );

  @override
  Future<UpstreamResponse> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Duration? timeout,
  }) async => throw StateError('not used');

  @override
  void close() {}
}

void main() {
  test('search returns candidates with provenance and real scores', () async {
    final harness = await createTestApp(
      candidates: [
        candidate(source: 'netease', sourceId: '1'),
        candidate(source: 'qq', sourceId: 'm1'),
      ],
    );
    addTearDown(harness.close);
    final json = await harness.json('POST', '/api/v1/scrape/search', body: searchBody());
    expect(json['code'], 200);
    final groups = json['groups'] as Map<String, Object?>;
    expect(groups.keys, containsAll(['netease', 'qq']));
    final first = (groups['netease'] as List).first as Map<String, Object?>;
    expect(first['source'], 'netease');
    expect(first['sourceId'], '1');
    expect(first['key'], 'netease:1');
    expect(first['title'], '晴天');
    expect(first['score'], isA<num>());
    expect(first['cover'], isNull);
    expect(first['hasLyrics'], isTrue);
  });

  test('a failing source is reported but does not fail the search', () async {
    final harness = await createTestApp(
      candidates: [candidate(source: 'qq', sourceId: 'm1')],
      failures: {
        'netease': ApiFailure.upstreamError('netease', 'boom'),
      },
    );
    addTearDown(harness.close);
    final json = await harness.json('POST', '/api/v1/scrape/search', body: searchBody());
    expect(json['code'], 200);
    final groups = json['groups'] as Map<String, Object?>;
    expect((groups['netease'] as List?) ?? const <Object?>[], isEmpty);
    expect((groups['qq'] as List), hasLength(1));
    final errors = json['errors'] as Map<String, Object?>;
    expect((errors['netease'] as Map)['code'], 'upstream_error');
    expect((errors['netease'] as Map)['source'], 'netease');
  });

  test('cache hit skips upstream and refresh bypasses it', () async {
    final harness = await createTestApp(candidates: [candidate()]);
    addTearDown(harness.close);
    final provider = harness.app.providers['netease'] as FakeProvider;

    final first = await harness.json('POST', '/api/v1/scrape/search', body: searchBody());
    expect((first['cache'] as Map)['hit'], isFalse);
    expect(provider.searchCalls, 1);

    final second = await harness.json('POST', '/api/v1/scrape/search', body: searchBody());
    expect((second['cache'] as Map)['hit'], isTrue);
    expect(provider.searchCalls, 1);

    final refreshed = await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: searchBody(options: {'cachePolicy': 'refresh'}),
    );
    expect((refreshed['cache'] as Map)['hit'], isFalse);
    expect(provider.searchCalls, 2);
  });

  test('excluded ids are filtered locally even on a cache hit', () async {
    final harness = await createTestApp(
      candidates: [
        candidate(source: 'netease', sourceId: '1'),
        candidate(source: 'netease', sourceId: '2'),
      ],
    );
    addTearDown(harness.close);
    final provider = harness.app.providers['netease'] as FakeProvider;
    final first = await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: searchBody(options: {'excludeIds': ['netease:1']}),
    );
    expect(((first['groups'] as Map)['netease'] as List), hasLength(1));
    final second = await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: searchBody(options: {'excludeIds': ['netease:2']}),
    );
    expect((second['cache'] as Map)['hit'], isTrue);
    expect(provider.searchCalls, 1);
    expect(((second['groups'] as Map)['netease'] as List), hasLength(1));
  });

  test('omitted mode defaults to first', () async {
    final harness = await createTestApp(candidates: [candidate(source: 'netease')]);
    addTearDown(harness.close);
    final json = await harness.json('POST', '/api/v1/scrape/search', body: {
      'key': {'title': '晴天'},
      'options': {'sources': ['netease', 'qq']},
    });
    expect((json['groups'] as Map).keys, ['netease']);
    expect((harness.app.providers['qq'] as FakeProvider).searchCalls, 0);
  });

  test('mode first stops after the first non-empty source', () async {
    final harness = await createTestApp(candidates: [candidate(source: 'netease')]);
    addTearDown(harness.close);
    await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: searchBody(options: {'mode': 'first'}),
    );
    final qq = harness.app.providers['qq'] as FakeProvider;
    expect(qq.searchCalls, 0);
  });

  test('resolve returns lyrics and lyrics endpoint honours inline', () async {
    final harness = await createTestApp(
      candidates: [candidate()],
      lyricText: '[00:01.00]晴天',
    );
    addTearDown(harness.close);
    final resolved = await harness.json(
      'POST',
      '/api/v1/scrape/resolve',
      body: {
        'items': [
          {
            'source': 'netease',
            'sourceId': '1',
            'want': ['lyrics'],
            'lyrics': {'inline': true},
          },
        ],
      },
    );
    final item = ((resolved['items'] as List).first as Map<String, Object?>);
    final lyrics = item['lyrics'] as Map<String, Object?>;
    expect(lyrics['text'], '[00:01.00]晴天');
    expect(lyrics['format'], 'lrc');

    final plain = await harness.json(
      'GET',
      '/api/v1/lyrics?source=netease&sourceId=1&inline=false',
    );
    expect(plain['text'], isNull);
    expect(plain['format'], 'lrc');
  });

  test('empty lyrics are a normal outcome', () async {
    final harness = await createTestApp(
      candidates: [candidate()],
      lyricText: '',
    );
    addTearDown(harness.close);
    final json = await harness.json(
      'GET',
      '/api/v1/lyrics?source=netease&sourceId=1',
    );
    expect(json['code'], 200);
    expect(json['lyrics'], isNull);
    expect(json['hasLyrics'], isFalse);
  });

  test('unknown source is a per-item error, not a 500', () async {
    final harness = await createTestApp(candidates: [candidate()]);
    addTearDown(harness.close);
    final response = await harness.json(
      'POST',
      '/api/v1/scrape/resolve',
      body: {
        'items': [
          {'source': 'nope', 'sourceId': '1', 'want': ['lyrics']},
        ],
      },
    );
    final item = (response['items'] as List).first as Map<String, Object?>;
    expect((item['error'] as Map)['code'], 'not_found');
  });

  test('image is downloadable in every size with ETag and 304', () async {
    final harness = await createTestApp();
    addTearDown(harness.close);
    final runtime = SourceRuntime(
      config: harness.app.config.source('netease'),
    );
    final meta = await harness.app.images.resolve(
      source: 'netease',
      url: 'https://example.invalid/cover.jpg',
      client: ImageClient(tinyJpeg()),
      runtime: runtime,
    );
    expect(meta.mime, 'image/jpeg');

    final response = await harness.request('GET', '/api/v1/images/${meta.imageId}');
    expect(response.statusCode, 200);
    expect(response.headers['content-type'], 'image/jpeg');
    final etag = response.headers['etag'];
    expect(etag, isNotNull);
    expect(response.headers['cache-control'], contains('immutable'));

    final notModified = await harness.request(
      'GET',
      '/api/v1/images/${meta.imageId}',
      headers: {'if-none-match': etag!},
    );
    expect(notModified.statusCode, 304);
    final head = await harness.request('HEAD', '/api/v1/images/${meta.imageId}');
    expect(head.statusCode, 200);

    for (final size in ['orig', '300', '512']) {
      final sized = await harness.request(
        'GET',
        '/api/v1/images/${meta.imageId}?size=$size',
      );
      expect(sized.statusCode, 200);
      expect((sized.headers['content-type'] ?? ''), startsWith('image/'));
    }
    final badSize = await harness.json(
      'GET',
      '/api/v1/images/${meta.imageId}?size=999',
    );
    expect((badSize['error'] as Map)['code'], 'invalid_size');
    final missing = await harness.json('GET', '/api/v1/images/img_missing');
    expect((missing['error'] as Map)['code'], 'not_found');
  });

  test('image store rejects non-image payloads', () async {
    final harness = await createTestApp();
    addTearDown(harness.close);
    final runtime = SourceRuntime(config: harness.app.config.source('netease'));
    await expectLater(
      harness.app.images.resolve(
        source: 'netease',
        url: 'https://example.invalid/fake.jpg',
        client: ImageClient(Uint8List.fromList(utf8.encode('not an image'))),
        runtime: runtime,
      ),
      throwsA(
        isA<ApiFailure>().having((e) => e.code, 'code', 'invalid_image'),
      ),
    );
  });

  test('validation errors use the documented shape', () async {
    final harness = await createTestApp();
    addTearDown(harness.close);
    final empty = await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: {'key': {'title': '   '}},
    );
    expect(empty['code'], 400);
    expect((empty['error'] as Map)['code'], 'invalid_key');
    final badKey = await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: {'key': 'nope'},
    );
    expect((badKey['error'] as Map)['code'], 'invalid_key');
  });
}
