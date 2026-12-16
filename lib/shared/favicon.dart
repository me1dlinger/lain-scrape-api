import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';

/// Serves the site icon and lets a browser keep it fresh.
///
/// The response is revalidated on every load with a content ETag, so a
/// redeployed icon shows up on the next page view instead of being pinned by a
/// day-long cache entry.
Response faviconResponse(Request request, String svg) {
  final tag = '"${sha256.convert(utf8.encode(svg))}"';
  final headers = {'cache-control': 'no-cache', 'etag': tag};
  if (request.headers['if-none-match'] == tag) {
    return Response.notModified(headers: headers);
  }
  return Response.ok(
    svg,
    headers: {
      ...headers,
      'content-type': 'image/svg+xml; charset=utf-8',
    },
  );
}
