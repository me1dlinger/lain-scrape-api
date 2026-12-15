import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';

import 'service_info.dart';

/// One secret, two doors: the JSON API and the web console.
///
/// The secret comes from `API_KEY` (environment, highest priority), the config
/// file, or [defaultApiKey]. The API accepts it as `X-API-Key`,
/// `Authorization: Bearer …` or `?api_key=`. Browsers exchange it for a signed
/// HttpOnly cookie through `POST /api/auth/login`, so the console never asks
/// again on refresh and never stores the key in JavaScript.
///
/// Sessions are stateless — `"<expiry-ms>.<hmac>"` — signed with a secret
/// derived from [key] and a per-cookie [scope]. A restart keeps them alive;
/// rotating the key revokes every one of them at once.
class ApiKeyAuth {
  ApiKeyAuth({
    required this.key,
    required this.cookiePrefix,
    this.sessionTtl = const Duration(hours: 12),
    this.rememberTtl = const Duration(days: 30),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Login/password pair is not supported: one key is the whole user model.
  final String key;

  /// Cookie names are host-scoped (ports do not isolate them), so every
  /// service prefixes its own: `lain_cover_session`, `lain_cover_remember`.
  final String cookiePrefix;

  final Duration sessionTtl;
  final Duration rememberTtl;
  final DateTime Function() _now;

  late final String _keyHash = sha256.convert(utf8.encode(key)).toString();

  bool get enabled => key.isNotEmpty;

  String get sessionCookieName => '${cookiePrefix}_session';
  String get rememberCookieName => '${cookiePrefix}_remember';

  /// Constant-time comparison; both sides are hashed first so the length of
  /// the expected key is not observable through timing.
  bool verifyKey(String candidate) {
    if (!enabled) {
      return false;
    }
    final candidateHash = sha256.convert(utf8.encode(candidate)).toString();
    return _constantTimeEquals(candidateHash, _keyHash);
  }

  /// A fresh signed token bound to [scope] (`session` or `remember`).
  String issueToken(Duration ttl, {required String scope}) {
    final expiry = _now().add(ttl).toUtc().millisecondsSinceEpoch;
    return '$expiry.${_sign(scope, expiry)}';
  }

  /// Expiry of a valid token, or null when it is missing, malformed, tampered
  /// with, expired, or was issued for a different [scope].
  DateTime? tokenExpiry(String? token, {required String scope}) {
    if (token == null || token.isEmpty) {
      return null;
    }
    final dot = token.indexOf('.');
    if (dot <= 0 || dot == token.length - 1) {
      return null;
    }
    final expiryMs = int.tryParse(token.substring(0, dot));
    if (expiryMs == null) {
      return null;
    }
    if (!_constantTimeEquals(token.substring(dot + 1), _sign(scope, expiryMs))) {
      return null;
    }
    final expiry = DateTime.fromMillisecondsSinceEpoch(expiryMs, isUtc: true);
    return expiry.isAfter(_now().toUtc()) ? expiry : null;
  }

  /// The raw session cookie value, without validation.
  String? sessionToken(Request request) =>
      _cookieValue(request, sessionCookieName);

  /// The raw remember cookie value, without validation.
  String? rememberToken(Request request) =>
      _cookieValue(request, rememberCookieName);

  DateTime? sessionExpiryOf(Request request) =>
      tokenExpiry(sessionToken(request), scope: 'session');

  DateTime? rememberExpiryOf(Request request) =>
      tokenExpiry(rememberToken(request), scope: 'remember');

  /// The key carried by [request] when it authenticates, otherwise null.
  ///
  /// Order: explicit header, bearer token, query parameter, session cookie,
  /// remember cookie. Cookies are accepted so page scripts can call the API
  /// with no key handling at all.
  String? credential(Request request) {
    if (!enabled) {
      return null;
    }
    final header = request.headers['x-api-key']?.trim();
    if (header != null && header.isNotEmpty) {
      return verifyKey(header) ? key : null;
    }
    final authorization = request.headers['authorization']?.trim();
    if (authorization != null && authorization.isNotEmpty) {
      final parts = authorization.split(RegExp(r'\s+'));
      if (parts.length == 2 && parts.first.toLowerCase() == 'bearer') {
        return verifyKey(parts[1].trim()) ? key : null;
      }
    }
    final query = request.requestedUri.queryParameters['api_key']?.trim();
    if (query != null && query.isNotEmpty) {
      return verifyKey(query) ? key : null;
    }
    if (sessionExpiryOf(request) != null) {
      return key;
    }
    if (rememberExpiryOf(request) != null) {
      return key;
    }
    return null;
  }

  bool isAuthenticated(Request request) => credential(request) != null;

  /// `Set-Cookie` values for a successful sign-in.
  ///
  /// The short session cookie is always refreshed; with [remember] a 30-day
  /// cookie is added so the browser can silently re-authenticate later.
  List<String> loginCookies(Request request, {required bool remember}) {
    final cookies = <String>[
      _cookieHeader(
        request,
        sessionCookieName,
        issueToken(sessionTtl, scope: 'session'),
        sessionTtl,
      ),
    ];
    if (remember) {
      cookies.add(_cookieHeader(
        request,
        rememberCookieName,
        issueToken(rememberTtl, scope: 'remember'),
        rememberTtl,
      ));
    }
    return cookies;
  }

  /// `Set-Cookie` values for a sign-out; both cookies are expired.
  List<String> logoutCookies() => <String>[
    '$sessionCookieName=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0',
    '$rememberCookieName=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0',
  ];

  /// Renewed session cookie when the browser holds a valid remember cookie but
  /// an expired session — lets a returning visitor skip the login page.
  /// Empty when nothing needs renewing.
  List<String> renewalCookies(Request request) {
    if (sessionExpiryOf(request) != null) {
      return const [];
    }
    if (rememberExpiryOf(request) == null) {
      return const [];
    }
    return [
      _cookieHeader(
        request,
        sessionCookieName,
        issueToken(sessionTtl, scope: 'session'),
        sessionTtl,
      ),
    ];
  }

  String _cookieHeader(
    Request request,
    String name,
    String token,
    Duration ttl,
  ) {
    final secure = request.requestedUri.scheme == 'https' ? '; Secure' : '';
    return '$name=$token; Path=/; HttpOnly; SameSite=Lax; '
        'Max-Age=${ttl.inSeconds}$secure';
  }

  String _sign(String scope, int expiryMs) => Hmac(
    sha256,
    utf8.encode('$serviceSlug/$scope:$key'),
  ).convert(utf8.encode('$scope:$expiryMs')).toString();

  static String? _cookieValue(Request request, String name) {
    final header = request.headers['cookie'];
    if (header == null || header.isEmpty) {
      return null;
    }
    for (final part in header.split(';')) {
      final equals = part.indexOf('=');
      if (equals <= 0) {
        continue;
      }
      if (part.substring(0, equals).trim() == name) {
        return Uri.decodeComponent(part.substring(equals + 1).trim());
      }
    }
    return null;
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
