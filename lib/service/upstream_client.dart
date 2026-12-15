import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// A raw upstream response, already decoded as UTF-8 with malformed bytes
/// replaced rather than throwing.
class UpstreamResponse {
  UpstreamResponse({
    required this.statusCode,
    required this.bodyBytes,
    required this.headers,
    required this.url,
  }) : body = utf8.decode(bodyBytes, allowMalformed: true);

  final int statusCode;
  final String body;
  final Uint8List bodyBytes;
  final Map<String, String> headers;
  final Uri url;

  bool get ok => statusCode >= 200 && statusCode < 300;

  Map<String, Object?>? get json {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map ? decoded.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    }
  }

  /// Upstreams occasionally wrap JSON in a JSONP callback.
  Map<String, Object?>? get jsonp {
    final start = body.indexOf('(');
    final end = body.lastIndexOf(')');
    if (start < 0 || end <= start) {
      return null;
    }
    try {
      final decoded = jsonDecode(body.substring(start + 1, end));
      return decoded is Map ? decoded.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    }
  }

  Object? get jsonOrJsonp => json ?? jsonp;
}

/// Why an upstream call failed, before the protocol maps it to an error code.
class UpstreamFailure implements Exception {
  UpstreamFailure(
    this.message, {
    this.statusCode,
    this.retryAfterMs,
    this.network = false,
  });

  final String message;
  final int? statusCode;
  final int? retryAfterMs;
  final bool network;

  bool get isRateLimit => statusCode == 403 || statusCode == 429;

  @override
  String toString() => message;
}

/// The seam every provider is built on, so tests never touch the network.
abstract class UpstreamClient {
  Future<UpstreamResponse> get(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  });

  Future<UpstreamResponse> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Duration? timeout,
  });

  void close();
}

/// Default client: `package:http`, an optional HTTP proxy and browser-like
/// defaults. SOCKS5 proxies are not supported by `dart:io`'s HttpClient; the
/// configuration parser warns and falls back to a direct connection.
class HttpUpstreamClient implements UpstreamClient {
  HttpUpstreamClient({String proxy = '', http.Client? inner})
    : _client = inner ?? _build(proxy);

  final http.Client _client;

  static http.Client _build(String proxy) {
    final target = _proxyTarget(proxy);
    if (target == null) {
      return http.Client();
    }
    final httpClient = HttpClient()
      ..findProxy = ((Uri uri) => 'PROXY $target')
      ..connectionTimeout = const Duration(seconds: 10);
    return IOClient(httpClient);
  }

  static String? _proxyTarget(String raw) {
    final value = raw.trim();
    if (value.isEmpty) {
      return null;
    }
    final lower = value.toLowerCase();
    if (lower.startsWith('socks')) {
      stderr.writeln(
        '[lain-scrape-api] SOCKS proxies are not supported by dart:io; '
        'falling back to a direct connection',
      );
      return null;
    }
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return value.replaceFirst(RegExp(r'^//'), '');
    }
    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty) {
      return null;
    }
    return '${uri.host}:${uri.hasPort ? uri.port : 80}';
  }

  static const Map<String, String> _baseHeaders = {
    'User-Agent':
        'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.6',
    'Accept': 'application/json, text/plain, */*',
  };

  @override
  Future<UpstreamResponse> get(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) => _send('GET', url, headers: headers, timeout: timeout);

  @override
  Future<UpstreamResponse> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Duration? timeout,
  }) => _send('POST', url, headers: headers, body: body, timeout: timeout);

  Future<UpstreamResponse> _send(
    String method,
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Duration? timeout,
  }) async {
    final merged = {..._baseHeaders, ...?headers};
    final request = http.Request(method, url)..headers.addAll(merged);
    if (body != null) {
      if (body is String) {
        request.body = body;
      } else {
        request.headers['Content-Type'] ??= 'application/json; charset=utf-8';
        request.body = jsonEncode(body);
      }
    }
    try {
      final streamed = await _client
          .send(request)
          .timeout(timeout ?? const Duration(seconds: 10));
      final response = await http.Response.fromStream(streamed);
      return UpstreamResponse(
        statusCode: response.statusCode,
        bodyBytes: response.bodyBytes,
        headers: response.headers,
        url: url,
      );
    } on TimeoutException {
      throw UpstreamFailure('upstream timed out', network: true);
    } on SocketException catch (error) {
      throw UpstreamFailure('upstream network error: ${error.message}', network: true);
    } on http.ClientException catch (error) {
      throw UpstreamFailure('upstream network error: ${error.message}', network: true);
    }
  }

  @override
  void close() => _client.close();
}
