import 'dart:convert';

import 'package:lain_scrape_api/web/login_page.dart';
import 'package:test/test.dart';

import 'support.dart';

Map<String, Object?> searchBody() => {
  'key': {'title': '晴天', 'artist': '周杰伦'},
  'options': {
    'sources': ['netease'],
  },
};

String? cookieFrom(String? header) {
  if (header == null) {
    return null;
  }
  final match = RegExp(r'lain_scrape_session=([^;,\s]+)').firstMatch(header);
  return match == null ? null : 'lain_scrape_session=${match.group(1)}';
}

void main() {
  late TestApp harness;

  setUpAll(() async {
    harness = await createTestApp(candidates: [candidate()]);
  });

  tearDownAll(() async {
    await harness.close();
  });

  test('anonymous API request gets the kit 403 envelope', () async {
    final response = await harness.request(
      'POST',
      '/api/v1/scrape/search',
      body: searchBody(),
      authenticated: false,
    );
    expect(response.statusCode, 403);
    final body = jsonDecode(await response.readAsString()) as Map<String, Object?>;
    expect(body['code'], 403);
    expect(body['msg'], 'invalid api key');
    expect(body['body'], isNull);
  });

  test('X-API-Key header authenticates', () async {
    final json = await harness.json('POST', '/api/v1/scrape/search', body: searchBody());
    expect(json['code'], 200);
    expect(json['groups'], isA<Map<String, Object?>>());
    expect(json['requestId'], isA<String>());
  });

  test('Bearer token authenticates', () async {
    final response = await harness.request(
      'GET',
      '/api/v1/stats',
      authenticated: false,
      headers: {'authorization': 'Bearer test-key'},
    );
    expect(response.statusCode, 200);
  });

  test('query api_key authenticates', () async {
    final response = await harness.request(
      'GET',
      '/api/v1/stats?api_key=test-key',
      authenticated: false,
    );
    expect(response.statusCode, 200);
  });

  test('wrong key is rejected', () async {
    final response = await harness.request(
      'GET',
      '/api/v1/stats',
      authenticated: false,
      headers: {'x-api-key': 'nope'},
    );
    expect(response.statusCode, 403);
  });

  test('login sets a session cookie usable for API and pages', () async {
    final login = await harness.request(
      'POST',
      '/api/auth/login',
      authenticated: false,
      body: {'key': 'test-key', 'remember': false},
    );
    expect(login.statusCode, 200);
    final cookie = cookieFrom(login.headers['set-cookie']);
    expect(cookie, isNotNull);

    final api = await harness.request(
      'GET',
      '/api/v1/stats',
      authenticated: false,
      headers: {'cookie': cookie!},
    );
    expect(api.statusCode, 200);

    final page = await harness.request(
      'GET',
      '/',
      authenticated: false,
      headers: {'cookie': cookie},
    );
    expect(page.statusCode, 200);
    expect(await page.readAsString(), contains('id="scrape-form"'));
  });

  test('wrong login key is rejected with 401', () async {
    final login = await harness.request(
      'POST',
      '/api/auth/login',
      authenticated: false,
      body: {'key': 'nope'},
    );
    expect(login.statusCode, 401);
  });

  test('logout expires the session cookie', () async {
    final login = await harness.request(
      'POST',
      '/api/auth/login',
      authenticated: false,
      body: {'key': 'test-key'},
    );
    final cookie = cookieFrom(login.headers['set-cookie'])!;
    final logout = await harness.request(
      'POST',
      '/api/auth/logout',
      authenticated: false,
      headers: {'cookie': cookie},
    );
    expect(logout.statusCode, 200);
    final expired = logout.headers['set-cookie'] ?? '';
    expect(expired, contains('lain_scrape_session=;'));
    final api = await harness.request(
      'GET',
      '/api/v1/stats',
      authenticated: false,
      headers: {'cookie': cookie},
    );
    expect(api.statusCode, 403);
  });

  test('tampered cookie is rejected', () async {
    final login = await harness.request(
      'POST',
      '/api/auth/login',
      authenticated: false,
      body: {'key': 'test-key'},
    );
    final cookie = cookieFrom(login.headers['set-cookie'])!;
    final tampered = cookie.substring(0, cookie.length - 1) +
        (cookie.endsWith('a') ? 'b' : 'a');
    final api = await harness.request(
      'GET',
      '/api/v1/stats',
      authenticated: false,
      headers: {'cookie': tampered},
    );
    expect(api.statusCode, 403);
  });

  test('session endpoint reports anonymous and authenticated states', () async {
    final anon = await harness.json(
      'GET',
      '/api/auth/session',
      authenticated: false,
    );
    expect(anon['authenticated'], isFalse);
    final authed = await harness.json('GET', '/api/auth/session');
    expect(authed['authenticated'], isTrue);
  });

  test('every page shows the login card without a session', () async {
    const pageShells = [
      'id="scrape-form"',
      'id="jobs-table"',
      'id="log-summary"',
      'id="docs-rendered"',
    ];
    const pages = <String, String>{
      '/': 'var target = "/";',
      '/jobs': 'var target = "/jobs";',
      '/logs': 'var target = "/logs";',
      '/docs': 'var target = "/docs";',
      '/docs?raw=1': 'var target = "/docs?raw=1";',
    };
    for (final entry in pages.entries) {
      final response = await harness.request(
        'GET',
        entry.key,
        authenticated: false,
      );
      expect(response.statusCode, 200, reason: entry.key);
      expect(
        response.headers['content-type'],
        contains('text/html'),
        reason: entry.key,
      );
      final html = await response.readAsString();
      expect(html, contains('id="login-form"'), reason: entry.key);
      expect(html, contains(entry.value), reason: entry.key);
      for (final shell in pageShells) {
        expect(html, isNot(contains(shell)), reason: '${entry.key} $shell');
      }
    }
  });

  test('a session opens every page without a key field', () async {
    final login = await harness.request(
      'POST',
      '/api/auth/login',
      authenticated: false,
      body: {'key': 'test-key', 'remember': false},
    );
    final cookie = cookieFrom(login.headers['set-cookie'])!;

    const pages = <String, String>{
      '/': 'id="scrape-form"',
      '/jobs': 'id="jobs-table"',
      '/logs': 'id="log-summary"',
      '/docs': 'id="docs-rendered"',
    };
    for (final entry in pages.entries) {
      final response = await harness.request(
        'GET',
        entry.key,
        authenticated: false,
        headers: {'cookie': cookie},
      );
      expect(response.statusCode, 200, reason: entry.key);
      final html = await response.readAsString();
      expect(html, contains(entry.value), reason: entry.key);
      expect(html, isNot(contains('id="login-form"')), reason: entry.key);
      expect(html, isNot(contains('id="api-key"')), reason: entry.key);
      expect(html, isNot(contains('type="password"')), reason: entry.key);
    }

    final raw = await harness.request(
      'GET',
      '/docs?raw=1',
      authenticated: false,
      headers: {'cookie': cookie},
    );
    expect(raw.statusCode, 200);
    expect(raw.headers['content-type'], contains('text/markdown'));
    expect(await raw.readAsString(), isNot(contains('id="login-form"')));
  });

  test('page assets stay public and carry no key handling', () async {
    for (final path in ['/assets/app.css', '/assets/app.js', '/favicon.svg']) {
      final response = await harness.request('GET', path, authenticated: false);
      expect(response.statusCode, 200, reason: path);
    }
    expect(
      (await harness.request(
        'GET',
        '/health',
        authenticated: false,
      )).statusCode,
      200,
    );
    final appJs = await (await harness.request(
      'GET',
      '/assets/app.js',
      authenticated: false,
    )).readAsString();
    expect(appJs, contains("credentials: 'same-origin'"));
    expect(appJs, isNot(contains('X-API-Key')));
    expect(appJs, isNot(contains('localStorage')));
  });

  test('request log never stores secret query parameters', () async {
    await harness.request(
      'GET',
      '/api/v1/stats?api_key=test-key&token=secret&note=keep',
    );
    final result = harness.app.logs.query(limit: 100);
    final items = (result['items'] as List).cast<Map<String, Object?>>();
    final row = items.firstWhere(
      (item) => item['path'] == '/api/v1/stats' && '${item['query']}'.contains('note'),
    );
    expect(row['query'], 'note=keep');
    expect('${row['query']}', isNot(contains('test-key')));
    expect('${row['query']}', isNot(contains('secret')));
  });

  test('login page escapes the return target inside the script block', () {
    final html = renderLoginPage(
      returnTo: '/x</script><script>alert(1)</script>',
    );
    expect(html, isNot(contains('</script><script>')));
    expect(html, contains(r'\u003c'));
    final unsafe = renderLoginPage(returnTo: 'https://evil.example/x');
    expect(unsafe, contains('var target = "/";'));
    final protocolRelative = renderLoginPage(returnTo: '//evil.example/x');
    expect(protocolRelative, contains('var target = "/";'));
  });

  test('rate limit headers carry a reset timestamp', () async {
    final harness = await createTestApp();
    addTearDown(harness.close);
    final response = await harness.request('GET', '/api/v1/stats');
    expect(response.statusCode, 200);
    expect(response.headers['x-ratelimit-limit'], '6000');
    expect(int.tryParse(response.headers['x-ratelimit-reset'] ?? ''), isNotNull);
  });
}
