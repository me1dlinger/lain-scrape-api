import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('log store records API requests and filters by status', () async {
    final harness = await createTestApp();
    addTearDown(harness.close);

    await harness.json('GET', '/api/v1/stats');
    await harness.request(
      'GET',
      '/api/v1/stats',
      authenticated: false,
    );

    final all = harness.app.logs.query(limit: 50);
    expect(all['enabled'], isTrue);
    final items = (all['items'] as List).cast<Map<String, Object?>>();
    expect(items, isNotEmpty);
    final paths = items.map((item) => item['path']).toSet();
    expect(paths, contains('/api/v1/stats'));

    final ok = harness.app.logs.query(limit: 50, status: '200');
    expect((ok['items'] as List), isNotEmpty);
    final failed = harness.app.logs.query(limit: 50, status: '403');
    expect((failed['items'] as List), isNotEmpty);
    final noMatch = harness.app.logs.query(limit: 50, q: 'nothing-matches-this');
    expect((noMatch['items'] as List), isEmpty);

    final summary = all['summary'] as Map<String, Object?>;
    expect((summary['total'] as num), greaterThanOrEqualTo(2));
    expect((summary['success'] as num), greaterThanOrEqualTo(1));
    expect((summary['failed'] as num), greaterThanOrEqualTo(1));

    final api = await harness.json('GET', '/api/logs?limit=5&status=200');
    expect(api['enabled'], isTrue);
    expect(api['limit'], 5);
    expect((api['items'] as List), isNotEmpty);
  });

  test('log store ignores its own endpoint and auth traffic', () async {
    final harness = await createTestApp();
    addTearDown(harness.close);
    await harness.json('GET', '/api/logs');
    await harness.request(
      'POST',
      '/api/auth/login',
      authenticated: false,
      body: {'key': 'test-key'},
    );
    final items = (harness.app.logs.query(limit: 50)['items'] as List)
        .cast<Map<String, Object?>>();
    expect(items.where((item) => item['path'] == '/api/logs'), isEmpty);
    expect(
      items.where((item) => '${item['path']}'.startsWith('/api/auth/')),
      isEmpty,
    );
  });
}
