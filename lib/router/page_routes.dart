import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../app.dart';
import '../shared/service_info.dart';
import '../web/common_js.dart';
import '../web/docs_page.dart';
import '../web/logs_view.dart';
import '../web/pages.dart';
import '../web/theme.dart';

/// HTML console. The page gate in `App` wraps this router, so every route
/// here is only reached by an authenticated visitor (assets are public and
/// handled before the gate).
class PageRoutes {
  PageRoutes(this.app);

  final App app;

  Router get router => Router()
    ..get('/', (request) => _html(renderSearchPage()))
    ..get('/jobs', (request) => _html(renderJobsPage()))
    ..get('/logs', (request) => _html(renderLogsPage()))
    ..get('/docs', _docs)
    ..get('/favicon.svg', _favicon)
    ..get('/assets/favicon.svg', _favicon)
    ..get('/assets/app.css', _asset(appCss, 'text/css; charset=utf-8'))
    ..get(
      '/assets/app.js',
      _asset(appJs, 'application/javascript; charset=utf-8'),
    )
    ..get(
      '/assets/logs.js',
      _asset(logsJs, 'application/javascript; charset=utf-8'),
    )
    ..get(
      '/assets/docs.js',
      _asset(docsJs, 'application/javascript; charset=utf-8'),
    );

  Response _html(String html) => Response.ok(
    html,
    headers: const {
      'content-type': 'text/html; charset=utf-8',
      'cache-control': 'no-store',
    },
  );

  Response _favicon(Request request) => Response.ok(
    faviconSvg,
    headers: const {
      'content-type': 'image/svg+xml',
      'cache-control': 'public, max-age=86400',
    },
  );

  Response Function(Request) _asset(String body, String type) =>
      (request) => Response.ok(
        body,
        headers: {
          'content-type': type,
          'cache-control': 'no-cache',
        },
      );

  Response _docs(Request request) {
    final markdown = _readMarkdown();
    if (request.requestedUri.queryParameters['raw'] == '1') {
      return Response.ok(
        markdown,
        headers: const {
          'content-type': 'text/markdown; charset=utf-8',
          'cache-control': 'no-store',
        },
      );
    }
    final sections = RegExp(r'^##\s', multiLine: true)
        .allMatches(markdown)
        .length;
    return _html(
      renderDocsPage(
        markdown: markdown,
        version: serviceVersion,
        indexEntries: sections,
      ),
    );
  }

  String _readMarkdown() {
    for (final path in const ['README.md', 'docs/lain-scrape-api.md']) {
      final file = File(path);
      if (file.existsSync()) {
        return file.readAsStringSync();
      }
    }
    return '# Lain Scrape\n\n接口文档尚未部署。';
  }
}
