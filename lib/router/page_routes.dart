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

/// HTML console. Every page handler goes through [App.page], which checks the
/// session on the server and returns the login card instead of the page shell
/// when there is none. Assets and the favicon stay public.
class PageRoutes {
  PageRoutes(this.app);

  final App app;

  Router get router => Router()
    ..get('/', _searchPage)
    ..get('/jobs', _jobsPage)
    ..get('/logs', _logsPage)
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

  Response _searchPage(Request request) =>
      _page(request, () => _html(renderSearchPage()));

  Response _jobsPage(Request request) =>
      _page(request, () => _html(renderJobsPage()));

  Response _logsPage(Request request) =>
      _page(request, () => _html(renderLogsPage()));

  Response _page(Request request, Response Function() render) =>
      app.page(request, render);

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
    final raw = request.requestedUri.queryParameters['raw'] == '1';
    return _page(request, () {
      final markdown = _readMarkdown();
      if (raw) {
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
    });
  }

  /// `/docs` renders the integration manual; the README is the fallback for an
  /// image that ships without `docs/`.
  String _readMarkdown() {
    for (final path in const ['docs/API.md', 'README.md']) {
      final file = File(path);
      if (file.existsSync()) {
        return file.readAsStringSync();
      }
    }
    return '# Lain Scrape\n\n接口文档尚未部署。';
  }
}
