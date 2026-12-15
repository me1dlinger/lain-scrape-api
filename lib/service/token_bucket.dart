import 'dart:math';

/// A monotonic token bucket with burst capacity and per-minute refill.
///
/// Time is injected so boundary tests do not sleep. [now] is milliseconds since
/// the epoch (any monotonic source works).
class TokenBucket {
  TokenBucket({
    required this.perMinute,
    required this.burst,
    int Function()? now,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _tokens = burst.toDouble();
    _lastRefillMs = _now();
  }

  final int perMinute;
  final int burst;
  final int Function() _now;

  late double _tokens;
  late int _lastRefillMs;

  int get tokens => _tokens.floor();

  double get refillPerMs => perMinute / 60000.0;

  /// Milliseconds until at least one token is available (0 when it is now).
  int waitMs() {
    _refill();
    if (_tokens >= 1) {
      return 0;
    }
    final missing = 1 - _tokens;
    return max(1, (missing / refillPerMs).ceil());
  }

  /// Consumes one token when available.
  bool tryTake() {
    _refill();
    if (_tokens < 1) {
      return false;
    }
    _tokens -= 1;
    return true;
  }

  void reset({int? burstOverride}) {
    _tokens = (burstOverride ?? burst).toDouble();
    _lastRefillMs = _now();
  }

  void _refill() {
    final now = _now();
    if (now <= _lastRefillMs) {
      return;
    }
    _tokens = min(
      burst.toDouble(),
      _tokens + (now - _lastRefillMs) * refillPerMs,
    );
    _lastRefillMs = now;
  }
}
