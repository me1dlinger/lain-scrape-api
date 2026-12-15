import 'dart:async';
import 'dart:math';

import '../app_config.dart';
import '../model/api_error.dart';
import 'metrics.dart';
import 'token_bucket.dart';
import 'upstream_client.dart';

/// The lane a request belongs to; each lane has its own budget and concurrency.
enum SourceLane { search, detail, lyric, cover }

/// Observable health of one upstream source.
enum SourceState { ok, degraded, cooldown, disabled }

/// Admission control, budgets, breaker and metrics for a single source.
///
/// A request first passes queue admission (interactive requests get a reserved
/// slot), then the lane gate (bounded concurrency), then the token bucket and
/// the minimum gap. Only after all of that does it reach the network.
class SourceRuntime {
  SourceRuntime({
    required this.config,
    Metrics? metrics,
    int Function()? now,
    Random? random,
    this.minGapMs = 250,
    this.jitterMs = 200,
    this.queueLimit = 200,
  }) : _metrics = metrics,
       _now = now ?? (() => DateTime.now().millisecondsSinceEpoch),
       _random = random ?? Random(),
       _searchBucket = TokenBucket(
         perMinute: config.searchPerMinute,
         burst: config.searchBurst,
         now: now,
       ),
       _detailBucket = TokenBucket(
         perMinute: config.detailPerMinute,
         burst: max(1, min(4, config.detailPerMinute ~/ 10)),
         now: now,
       ),
       _lyricBucket = TokenBucket(
         perMinute: config.lyricPerMinute,
         burst: max(1, min(3, config.lyricPerMinute ~/ 10)),
         now: now,
       ),
       _coverBucket = TokenBucket(
         perMinute: config.coverPerMinute,
         burst: max(1, min(3, config.coverPerMinute ~/ 10)),
         now: now,
       ) {
    _gates = {
      SourceLane.search: _Gate(config.concurrency),
      SourceLane.detail: _Gate(config.detailConcurrency),
      SourceLane.lyric: _Gate(max(1, config.concurrency)),
      SourceLane.cover: _Gate(max(1, config.concurrency)),
    };
    _buckets = {
      SourceLane.search: _searchBucket,
      SourceLane.detail: _detailBucket,
      SourceLane.lyric: _lyricBucket,
      SourceLane.cover: _coverBucket,
    };
  }

  final SourceConfig config;
  final Metrics? _metrics;
  final int Function() _now;
  final Random _random;
  final int minGapMs;
  final int jitterMs;
  final int queueLimit;

  final TokenBucket _searchBucket;
  final TokenBucket _detailBucket;
  final TokenBucket _lyricBucket;
  final TokenBucket _coverBucket;
  late final Map<SourceLane, TokenBucket> _buckets;
  late final Map<SourceLane, _Gate> _gates;

  int _waiting = 0;
  int _nextSlotMs = 0;
  int _lastLatencyMs = 0;
  String? _lastError;
  int _consecutiveFailures = 0;
  int _consecutiveRateLimits = 0;
  int? _cooldownUntilMs;
  bool _probing = false;
  final List<int> _requestTimes = [];

  String get id => config.id;
  bool get enabled => config.enabled;
  int get queueDepth => _waiting;
  int get inFlight => _gates.values.fold(0, (sum, gate) => sum + gate.active);

  SourceState get state {
    if (!enabled) {
      return SourceState.disabled;
    }
    final until = _cooldownUntilMs;
    if (until != null && _now() < until) {
      return SourceState.cooldown;
    }
    if (_consecutiveFailures >= 3) {
      return SourceState.degraded;
    }
    return SourceState.ok;
  }

  int get usedLastMinute {
    final cutoff = _now() - 60000;
    _requestTimes.removeWhere((at) => at < cutoff);
    return _requestTimes.length;
  }

  /// Runs [body] through the admission pipeline.
  Future<T> run<T>(
    SourceLane lane, {
    required bool interactive,
    required Future<T> Function() body,
  }) async {
    if (!enabled) {
      throw ApiFailure.upstreamError(id, 'source is disabled');
    }
    final gate = _gates[lane]!;
    _enterQueue(interactive);
    var acquired = false;
    var started = 0;
    try {
      await gate.acquire(interactive ? 0 : 1);
      acquired = true;
      await _waitForBudget(_buckets[lane]!);
      _checkCooldown();
      _nextSlotMs =
          _now() + minGapMs + _random.nextInt(jitterMs + 1);
      _recordRequest();
      started = DateTime.now().millisecondsSinceEpoch;
      try {
        final result = await body();
        _succeeded(DateTime.now().millisecondsSinceEpoch - started);
        return result;
      } on TimeoutException {
        throw _failedUpstream(
          UpstreamFailure('upstream timed out', network: true),
          DateTime.now().millisecondsSinceEpoch - started,
        );
      } on UpstreamFailure catch (failure) {
        throw _failedUpstream(
          failure,
          DateTime.now().millisecondsSinceEpoch - started,
        );
      }
    } finally {
      _waiting--;
      if (acquired) {
        gate.release();
      }
    }
  }

  void _enterQueue(bool interactive) {
    if (_waiting >= queueLimit) {
      // Interactive requests own the last slot so a user query is never
      // rejected by a job that filled the queue first.
      if (!interactive) {
        throw ApiFailure.clientThrottled(
          '$id queue is full',
          retryAfterMs: 1000,
          source: id,
        );
      }
    }
    _waiting++;
  }

  Future<void> _waitForBudget(TokenBucket bucket) async {
    while (true) {
      final now = _now();
      final budgetWait = bucket.waitMs();
      final gapWait = _nextSlotMs - now;
      final wait = max(budgetWait, gapWait);
      if (wait <= 0) {
        if (bucket.tryTake()) {
          return;
        }
        continue;
      }
      await Future<void>.delayed(Duration(milliseconds: min(wait, 100)));
    }
  }

  void _recordRequest() {
    _requestTimes.add(_now());
    if (_requestTimes.length > 500) {
      _requestTimes.removeRange(0, _requestTimes.length - 500);
    }
  }

  void _checkCooldown() {
    final until = _cooldownUntilMs;
    if (until == null) {
      return;
    }
    final now = _now();
    if (now < until) {
      throw ApiFailure.upstreamCooldown(
        id,
        retryAfterMs: until - now,
      );
    }
    if (_probing) {
      throw ApiFailure.upstreamCooldown(id, retryAfterMs: 1000);
    }
    _probing = true;
  }

  void _succeeded(int latencyMs) {
    _lastLatencyMs = latencyMs;
    _lastError = null;
    _consecutiveFailures = 0;
    _consecutiveRateLimits = 0;
    _cooldownUntilMs = null;
    _probing = false;
    _metrics?.recordUpstream(id, latencyMs: latencyMs, statusCode: 200);
  }

  Never _failedUpstream(UpstreamFailure failure, int latencyMs) {
    _lastLatencyMs = latencyMs;
    _lastError = failure.message;
    _metrics?.recordUpstream(
      id,
      latencyMs: latencyMs,
      statusCode: failure.statusCode,
      rateLimited: failure.isRateLimit,
    );
    if (failure.isRateLimit) {
      _consecutiveRateLimits++;
      _enterCooldown(failure.retryAfterMs);
      throw ApiFailure.upstreamRateLimited(
        id,
        failure.message,
        retryAfterMs: _cooldownRemainingMs() ?? failure.retryAfterMs,
      );
    }
    _consecutiveFailures++;
    throw ApiFailure.upstreamError(id, failure.message);
  }

  void _enterCooldown(int? retryAfterMs) {
    final hits = _consecutiveRateLimits;
    if (hits < 2) {
      return;
    }
    var durationMs = 60000 * pow(2, min(hits - 2, 10)).toInt();
    durationMs = min(durationMs, 3600000);
    if (retryAfterMs != null && retryAfterMs > 0) {
      durationMs = min(max(retryAfterMs, 1000), 3600000);
    }
    _cooldownUntilMs = _now() + durationMs;
    _probing = false;
  }

  int? _cooldownRemainingMs() {
    final until = _cooldownUntilMs;
    if (until == null) {
      return null;
    }
    return max(0, until - _now());
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'displayName': config.displayName,
    'enabled': enabled,
    'state': state.name,
    'reqPerMinute': config.searchPerMinute,
    'inFlight': inFlight,
    'queueDepth': queueDepth,
    'cooldownUntil': _cooldownUntilMs,
    'consecutiveFailures': _consecutiveFailures,
    'lastLatencyMs': _lastLatencyMs,
    'lastError': _lastError,
    'hasLyrics': true,
    'hasCover': true,
  };

  Map<String, Object?> budgetJson() => {
    'usedLastMinute': usedLastMinute,
    'limit': config.searchPerMinute,
  };
}

class _Gate {
  _Gate(this.capacity);

  final int capacity;
  int _active = 0;
  int _sequence = 0;
  final List<_Waiter> _waiters = [];

  int get active => _active;

  Future<void> acquire(int priority) {
    if (_waiters.isEmpty && _active < capacity) {
      _active++;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _waiters.add(_Waiter(priority, _sequence++, completer));
    return completer.future;
  }

  void release() {
    if (_active > 0) {
      _active--;
    }
    _drain();
  }

  void _drain() {
    while (_waiters.isNotEmpty) {
      _waiters.sort((left, right) {
        if (left.priority != right.priority) {
          return left.priority - right.priority;
        }
        return left.sequence - right.sequence;
      });
      final next = _waiters.first;
      // Interactive callers (priority 0) may occupy a single reserved slot.
      final limit = capacity + (next.priority == 0 ? 1 : 0);
      if (_active >= limit) {
        return;
      }
      _waiters.removeAt(0);
      _active++;
      next.completer.complete();
    }
  }
}

class _Waiter {
  _Waiter(this.priority, this.sequence, this.completer);

  final int priority;
  final int sequence;
  final Completer<void> completer;
}
