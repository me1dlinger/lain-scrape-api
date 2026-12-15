import 'package:test/test.dart';

import 'support.dart';

Map<String, Object?> batchBody({
  int items = 2,
  Map<String, Object?> options = const {},
}) => {
  'items': [
    for (var i = 1; i <= items; i++)
      {
        'itemId': 'item_$i',
        'key': {'title': '晴天', 'artist': '周杰伦'},
      },
  ],
  'options': {'sources': ['netease'], ...options},
};

Future<Map<String, Object?>> pollUntilDone(
  TestApp harness,
  String jobId, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final json = await harness.json('GET', '/api/v1/jobs/$jobId');
    final status = json['status'];
    if (status == 'done' || status == 'failed' || status == 'cancelled') {
      return json;
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
  fail('job $jobId did not finish in $timeout');
}

void main() {
  test('batch job runs to completion and returns stored results', () async {
    final harness = await createTestApp(candidates: [candidate()]);
    addTearDown(harness.close);
    final created = await harness.json(
      'POST',
      '/api/v1/scrape/batch',
      body: batchBody(items: 3),
    );
    expect(created['code'], 202);
    expect(created['total'], 3);
    expect(created['statusUrl'], contains('/api/v1/jobs/'));
    final jobId = created['jobId'] as String;

    final done = await pollUntilDone(harness, jobId);
    expect(done['status'], 'done');
    expect(done['done'], 3);
    expect(done['succeeded'], 3);
    expect(done['finishedAt'], isNotNull);

    final results = await harness.json(
      'GET',
      '/api/v1/jobs/$jobId/results?limit=10&offset=0',
    );
    final items = (results['items'] as List).cast<Map<String, Object?>>();
    expect(items, hasLength(3));
    expect(items.every((item) => item['status'] == 'ok'), isTrue);
    expect((items.first['groups'] as Map)['netease'], hasLength(1));
    expect((items.first['best'] as Map)['key'], 'netease:1');

    final list = await harness.json('GET', '/api/v1/jobs?limit=10');
    expect((list['jobs'] as List), isNotEmpty);
  });

  test('idempotency key returns the same job', () async {
    final harness = await createTestApp(candidates: [candidate()]);
    addTearDown(harness.close);
    final body = batchBody(items: 1)..['idempotencyKey'] = 'abc';
    final first = await harness.json('POST', '/api/v1/scrape/batch', body: body);
    final second = await harness.json('POST', '/api/v1/scrape/batch', body: body);
    expect(second['jobId'], first['jobId']);
    await pollUntilDone(harness, first['jobId'] as String);
  });

  test('empty results are marked empty, failures carry the error', () async {
    final harness = await createTestApp(candidates: const []);
    addTearDown(harness.close);
    final created = await harness.json(
      'POST',
      '/api/v1/scrape/batch',
      body: batchBody(items: 1),
    );
    final jobId = created['jobId'] as String;
    final done = await pollUntilDone(harness, jobId);
    expect(done['empty'], 1);
    final errors = (done['errors'] as List).cast<Map<String, Object?>>();
    expect(errors.single['itemId'], 'item_1');
    expect(errors.single['code'], 'empty_results');
    final results = await harness.json('GET', '/api/v1/jobs/$jobId/results');
    final item = (results['items'] as List).first as Map<String, Object?>;
    expect(item['status'], 'empty');
  });

  test('cancel stops a running job', () async {
    final harness = await createTestApp(candidates: [candidate()]);
    addTearDown(harness.close);
    final created = await harness.json(
      'POST',
      '/api/v1/scrape/batch',
      body: batchBody(
        items: 10,
        options: {'concurrency': 1, 'delayMs': 300},
      ),
    );
    final jobId = created['jobId'] as String;
    final cancel = await harness.request(
      'POST',
      '/api/v1/jobs/$jobId/cancel',
    );
    expect(cancel.statusCode, 202);
    final done = await pollUntilDone(harness, jobId);
    expect(done['status'], 'cancelled');
    expect((done['done'] as num) < 10, isTrue);
    final results = await harness.json('GET', '/api/v1/jobs/$jobId/results');
    final items = (results['items'] as List).cast<Map<String, Object?>>();
    expect(items.any((item) => item['status'] == 'pending'), isTrue);
  });

  test('unknown job ids return 404', () async {
    final harness = await createTestApp();
    addTearDown(harness.close);
    final json = await harness.json('GET', '/api/v1/jobs/job_missing');
    expect(json['code'], 404);
    expect((json['error'] as Map)['code'], 'not_found');
  });

  test('batch validation rejects duplicate item ids', () async {
    final harness = await createTestApp();
    addTearDown(harness.close);
    final json = await harness.json(
      'POST',
      '/api/v1/scrape/batch',
      body: {
        'items': [
          {
            'itemId': 'same',
            'key': {'title': 'a'},
          },
          {
            'itemId': 'same',
            'key': {'title': 'b'},
          },
        ],
      },
    );
    expect((json['error'] as Map)['code'], 'invalid_key');
  });
}
