import 'dart:async';
import 'dart:convert';

import 'package:lain_scrape_api/app.dart';
import 'package:lain_scrape_api/providers/provider_base.dart';
import 'package:lain_scrape_api/service/source_runtime.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'support.dart';

Map<String, Object?> searchBody() => {
  'key': {'title': '晴天'},
  'options': {
    'sources': ['netease'],
  },
};

String coverImageId(Map<String, dynamic> search) {
  final groups = search['groups'] as Map<String, dynamic>;
  final list = groups['netease'] as List;
  final first = list.first as Map<String, dynamic>;
  final cover = first['cover'] as Map<String, dynamic>;
  return cover['imageId'] as String;
}

Future<List<int>> bodyBytes(Response response) async =>
    (await response.read().toList()).expand((chunk) => chunk).toList();

void main() {
  test('search records cover ids; HEAD and GET fetch once', () async {
    final upstream = FakeUpstream(tinyJpeg());
    final harness = await createTestApp(
      candidates: [candidate(coverUrl: 'https://img.example/cover.jpg')],
      providerClient: upstream,
    );
    addTearDown(harness.close);

    final search = await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: searchBody(),
    );
    final imageId = coverImageId(search);
    expect(imageId, startsWith('img_'));
    expect(upstream.gets, 0, reason: 'search must not download covers');
    expect(harness.app.images.lookup(imageId), isNull);
    final recorded = harness.app.images.lookupSource(imageId);
    expect(recorded?.source, 'netease');
    expect(recorded?.url, 'https://img.example/cover.jpg');

    final head = await harness.request('HEAD', '/api/v1/images/$imageId');
    expect(head.statusCode, 200);
    expect(head.headers['content-type'], 'image/jpeg');
    expect(await bodyBytes(head), isEmpty);
    expect(upstream.gets, 1);

    final get = await harness.request(
      'GET',
      '/api/v1/images/$imageId?size=orig',
    );
    expect(get.statusCode, 200);
    expect(get.headers['content-type'], 'image/jpeg');
    expect(await bodyBytes(get), tinyJpeg());
    expect(upstream.gets, 1);

    final sized = await harness.request(
      'GET',
      '/api/v1/images/$imageId?size=512',
    );
    expect(sized.statusCode, 200);
    expect(upstream.gets, 1);
  });

  test('concurrent requests share one download', () async {
    final upstream = FakeUpstream(tinyJpeg());
    final gate = Completer<void>();
    upstream.gate = gate;
    final harness = await createTestApp(
      candidates: [candidate(coverUrl: 'https://img.example/cover.jpg')],
      providerClient: upstream,
    );
    addTearDown(harness.close);

    final search = await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: searchBody(),
    );
    final imageId = coverImageId(search);

    final first = harness.request('GET', '/api/v1/images/$imageId?size=orig');
    final second = harness.request('GET', '/api/v1/images/$imageId?size=300');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(upstream.gets, 1);
    gate.complete();

    final responses = await Future.wait([first, second]);
    expect(responses.map((item) => item.statusCode), everyElement(200));
    expect(upstream.gets, 1);
  });

  test('unknown id is a 404 envelope and stays behind the api key', () async {
    final harness = await createTestApp();
    addTearDown(harness.close);

    final missing = await harness.json('GET', '/api/v1/images/img_missing');
    expect(missing['code'], 404);
    expect(missing['msg'], 'image unavailable');
    expect(missing['body'], isNull);
    expect((missing['error'] as Map)['code'], 'not_found');
    expect(missing['requestId'], isA<String>());

    final anonymous = await harness.request(
      'GET',
      '/api/v1/images/img_missing',
      authenticated: false,
    );
    expect(anonymous.statusCode, 403);
    final body =
        jsonDecode(await anonymous.readAsString()) as Map<String, dynamic>;
    expect(body['code'], 403);
  });

  test('upstream failure is a 502 envelope, never a 500', () async {
    final upstream = FakeUpstream(tinyJpeg(), failStatus: 500);
    final harness = await createTestApp(
      candidates: [candidate(coverUrl: 'https://img.example/cover.jpg')],
      providerClient: upstream,
    );
    addTearDown(harness.close);

    final search = await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: searchBody(),
    );
    final imageId = coverImageId(search);

    final response = await harness.json('GET', '/api/v1/images/$imageId');
    expect(response['code'], 502);
    expect(response['body'], isNull);
    expect((response['error'] as Map)['code'], 'invalid_image');
    expect((response['error'] as Map)['retryable'], isFalse);
  });

  test('recorded cover mapping survives a restart', () async {
    final upstream = FakeUpstream(tinyJpeg());
    final harness = await createTestApp(
      candidates: [candidate(coverUrl: 'https://img.example/cover.jpg')],
      providerClient: upstream,
    );
    final config = harness.app.config;
    final dir = harness.dir;

    final search = await harness.json(
      'POST',
      '/api/v1/scrape/search',
      body: searchBody(),
    );
    final imageId = coverImageId(search);
    expect(harness.app.images.lookupSource(imageId), isNotNull);
    await harness.app.close();

    final reopened = await App.boot(
      config,
      providerFactory: (cache, metrics) {
        final providers = <String, ScrapeProvider>{};
        for (final source in const ['netease', 'qq']) {
          providers[source] = FakeProvider(
            cache: cache,
            runtime: SourceRuntime(config: config.source(source)),
            cacheConfig: config.cache,
            client: upstream,
          );
        }
        return providers;
      },
      resumeJobs: false,
    );
    final restarted = TestApp(reopened, dir);
    addTearDown(restarted.close);

    final response = await restarted.request(
      'GET',
      '/api/v1/images/$imageId?size=orig',
    );
    expect(response.statusCode, 200);
    expect(await bodyBytes(response), tinyJpeg());
    expect(upstream.gets, 1);
  });
}
