import 'dart:convert';
import 'dart:io' show HttpConnectionInfo;

import 'package:shelf/shelf.dart';

/// The envelope every JSON endpoint answers in, the same shape the
/// `ncm-comment-api` uses: `{"code":200,"msg":"success","body":...}`. Failures
/// use the same envelope so a client has one thing to parse.
Map<String, dynamic> envelope(
  Object? body, {
  int code = 200,
  String msg = 'success',
}) => {'code': code, 'msg': msg, 'body': body};

const Map<String, String> apiHeaders = {
  'Content-Type': 'application/json; charset=utf-8',
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, OPTIONS',
  'Access-Control-Allow-Headers': '*',
  'x-powered-by': 'lain-scrape-api server',
};

Response jsonResponse(Map<String, dynamic> payload, {required int status}) =>
    Response(status, body: jsonEncode(payload), headers: apiHeaders);

Response failure(int status, String msg, {Object? body}) => jsonResponse(
  envelope(body, code: status, msg: msg),
  status: status,
);

/// Reads one query parameter, trimmed; empty counts as absent.
String? param(Request request, String name) {
  final value = request.requestedUri.queryParameters[name]?.trim();
  return value == null || value.isEmpty ? null : value;
}

/// Reads an integer parameter, clamped into [min]..[max].
int intParam(
  Request request,
  String name, {
  required int fallback,
  required int min,
  required int max,
}) {
  final raw = param(request, name);
  final parsed = raw == null ? null : int.tryParse(raw);
  final value = parsed ?? fallback;
  return value < min ? min : (value > max ? max : value);
}

bool boolParam(Request request, String name, {required bool fallback}) {
  final raw = param(request, name)?.toLowerCase();
  if (raw == null) {
    return fallback;
  }
  if (raw == '1' || raw == 'true' || raw == 'yes' || raw == 'on') {
    return true;
  }
  if (raw == '0' || raw == 'false' || raw == 'no' || raw == 'off') {
    return false;
  }
  return fallback;
}

/// The address of the caller, used as the rate-limit key.
String clientAddress(Request request) {
  final info = request.context['shelf.io.connection_info'];
  if (info is HttpConnectionInfo) {
    return info.remoteAddress.address;
  }
  return 'unknown';
}
