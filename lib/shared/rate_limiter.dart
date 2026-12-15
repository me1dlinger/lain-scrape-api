/// A fixed-window rate limiter, keyed by client address.
///
/// The service exists to protect AMLL's raw endpoints from a single client
/// hammering it (and itself from being used as an amplifier). It is deliberately
/// tiny: a per-key window start and counter, swept when the map grows.
class RateLimiter {
  RateLimiter({required this.limit, this.window = const Duration(minutes: 1)})
    : assert(limit > 0);

  final int limit;
  final Duration window;

  final _buckets = <String, _Bucket>{};

  /// Null when the request is allowed; otherwise the seconds until the window
  /// resets, which the handler returns as `Retry-After`.
  int? check(String key) {
    final now = DateTime.now();
    final bucket = _buckets[key];
    if (bucket == null || now.difference(bucket.start) >= window) {
      _buckets[key] = _Bucket(now, 1);
      _sweep(now);
      return null;
    }
    if (bucket.count >= limit) {
      final remaining = window - now.difference(bucket.start);
      final seconds = remaining.inSeconds;
      final maxSeconds = window.inSeconds < 1 ? 1 : window.inSeconds;
      return seconds < 1 ? 1 : (seconds > maxSeconds ? maxSeconds : seconds);
    }
    bucket.count++;
    return null;
  }

  void _sweep(DateTime now) {
    if (_buckets.length < 4096) {
      return;
    }
    _buckets.removeWhere((_, bucket) => now.difference(bucket.start) >= window);
  }
}

class _Bucket {
  _Bucket(this.start, this.count);

  final DateTime start;
  int count;
}
