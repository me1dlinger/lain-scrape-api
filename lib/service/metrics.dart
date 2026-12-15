/// Process-local counters exposed by `/api/v1/stats`.
class Metrics {
  Metrics({DateTime? startedAt})
    : startedAt = startedAt ?? DateTime.now();

  final DateTime startedAt;

  int searchRequests = 0;
  int batchItems = 0;
  int imageRequests = 0;
  int lyricRequests = 0;

  int searchCacheHits = 0;
  int searchCacheMisses = 0;
  int imageCacheHits = 0;
  int imageCacheMisses = 0;

  final Map<String, UpstreamMetrics> upstream = {};

  UpstreamMetrics upstreamFor(String source) =>
      upstream.putIfAbsent(source, UpstreamMetrics.new);

  void recordUpstream(
    String source, {
    required int latencyMs,
    int? statusCode,
    bool rateLimited = false,
  }) {
    final entry = upstreamFor(source);
    entry.requests++;
    entry.totalLatencyMs += latencyMs;
    if (statusCode == 403) {
      entry.forbidden++;
    } else if (statusCode == 429) {
      entry.rateLimited++;
    }
    if (rateLimited) {
      entry.rateLimited++;
    }
  }

  int get uptimeMs => DateTime.now().difference(startedAt).inMilliseconds;

  Map<String, Object?> toJson({
    required Map<String, Object?> jobs,
  }) => {
    'since': startedAt.millisecondsSinceEpoch,
    'requests': {
      'search': searchRequests,
      'batchItems': batchItems,
      'images': imageRequests,
      'lyrics': lyricRequests,
    },
    'upstream': {
      for (final entry in upstream.entries)
        entry.key: entry.value.toJson(),
    },
    'cache': {
      'search': {'hits': searchCacheHits, 'misses': searchCacheMisses},
      'images': {'hits': imageCacheHits, 'misses': imageCacheMisses},
    },
    'jobs': jobs,
  };
}

class UpstreamMetrics {
  int requests = 0;
  int forbidden = 0;
  int rateLimited = 0;
  int totalLatencyMs = 0;

  Map<String, Object?> toJson() => {
    'requests': requests,
    '403': forbidden,
    '429': rateLimited,
    if (requests > 0) 'avgLatencyMs': (totalLatencyMs / requests).round(),
  };
}
