/// Error codes returned by the API, with their HTTP status mapping.
abstract final class ErrorCode {
  static const invalidKey = 'invalid_key';
  static const invalidSize = 'invalid_size';
  static const invalidImage = 'invalid_image';
  static const tooLarge = 'too_large';
  static const unauthorized = 'unauthorized';
  static const notFound = 'not_found';
  static const emptyResults = 'empty_results';
  static const upstreamRateLimited = 'upstream_rate_limited';
  static const upstreamCooldown = 'upstream_cooldown';
  static const upstreamError = 'upstream_error';
  static const clientThrottled = 'client_throttled';
  static const internal = 'internal';

  static int statusOf(String code) => switch (code) {
    invalidKey || invalidSize => 400,
    tooLarge => 413,
    unauthorized => 401,
    notFound => 404,
    emptyResults => 200,
    upstreamRateLimited || upstreamCooldown || clientThrottled => 429,
    invalidImage || upstreamError => 502,
    _ => 500,
  };
}

/// An API error that carries everything the JSON error object needs.
class ApiFailure implements Exception {
  ApiFailure(
    this.code,
    this.message, {
    this.retryable = false,
    this.retryAfterMs,
    this.source,
    int? status,
  }) : status = status ?? ErrorCode.statusOf(code);

  factory ApiFailure.invalidKey([String message = 'key is empty']) =>
      ApiFailure(ErrorCode.invalidKey, message);

  factory ApiFailure.invalidSize([String message = 'invalid image size']) =>
      ApiFailure(ErrorCode.invalidSize, message);

  factory ApiFailure.notFound([String message = 'not found']) =>
      ApiFailure(ErrorCode.notFound, message);

  factory ApiFailure.clientThrottled(
    String message, {
    int? retryAfterMs,
    String? source,
  }) => ApiFailure(
    ErrorCode.clientThrottled,
    message,
    retryable: true,
    retryAfterMs: retryAfterMs,
    source: source,
  );

  factory ApiFailure.upstreamError(String source, String message) =>
      ApiFailure(
        ErrorCode.upstreamError,
        message,
        retryable: true,
        source: source,
      );

  factory ApiFailure.upstreamRateLimited(
    String source,
    String message, {
    int? retryAfterMs,
  }) => ApiFailure(
    ErrorCode.upstreamRateLimited,
    message,
    retryable: true,
    retryAfterMs: retryAfterMs,
    source: source,
  );

  factory ApiFailure.upstreamCooldown(
    String source, {
    required int retryAfterMs,
    String? message,
  }) => ApiFailure(
    ErrorCode.upstreamCooldown,
    message ?? '$source is cooling down',
    retryable: true,
    retryAfterMs: retryAfterMs,
    source: source,
  );

  factory ApiFailure.invalidImage(String source, String message) => ApiFailure(
    ErrorCode.invalidImage,
    message,
    retryable: false,
    source: source,
  );

  final String code;
  final String message;
  final int status;
  final bool retryable;
  final int? retryAfterMs;
  final String? source;

  Map<String, Object?> toJson({String? requestId}) => {
    'code': code,
    'message': message,
    'retryable': retryable,
    'retryAfterMs': ?retryAfterMs,
    'source': ?source,
    'requestId': ?requestId,
  };

  /// The compact shape embedded in per-source `errors` maps.
  Map<String, Object?> toSourceJson() => {
    'code': code,
    'message': message,
    if (retryAfterMs != null) 'retryAfterMs': retryAfterMs,
  };

  @override
  String toString() => '$code: $message';
}
