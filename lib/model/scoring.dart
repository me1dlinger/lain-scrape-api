import 'normalize.dart';
import 'scrape_candidate.dart';
import 'scrape_key.dart';

const double titleWeight = 10;
const double artistWeight = 8;
const double albumWeight = 6;
const double trackWeight = 5;
const double yearWeight = 4;
const double excludePenalty = -1000;

/// Scores one candidate against the completed key, mirroring the App's
/// `scoreCandidate` byte for byte in its decisions (weights and thresholds).
double scoreCandidate(ScrapeKey key, RawCandidate candidate) {
  final query = key.complete();
  var score = 0.0;
  score += _textScore(query.title, candidate.title, titleWeight);
  score += _textScore(query.artist, candidate.artist, artistWeight);
  score += _textScore(query.album, candidate.album, albumWeight);

  if (query.track != null && candidate.track != null) {
    score += query.track == candidate.track ? trackWeight : -trackWeight * 0.8;
  }
  if (query.year != null && candidate.year != null) {
    score += query.year == candidate.year ? yearWeight : -yearWeight * 0.75;
  }
  if (_isExcluded(query.excludeIds, candidate)) {
    score += excludePenalty;
  }
  return score;
}

double _textScore(String expected, String actual, double weight) {
  final left = normalizeMetadataText(expected);
  final right = normalizeMetadataText(actual);
  if (left.isEmpty || right.isEmpty) {
    return -0.8 * weight;
  }
  if (left == right) {
    return weight;
  }
  if (left.contains(right) || right.contains(left)) {
    return 0.5 * weight;
  }
  return -0.8 * weight;
}

bool _isExcluded(List<String> excludeIds, RawCandidate candidate) {
  if (excludeIds.isEmpty) {
    return false;
  }
  final full = '${candidate.source}:${candidate.sourceId}';
  return excludeIds.contains(full) || excludeIds.contains(candidate.sourceId);
}

/// Drops excluded candidates, then sorts by score descending while keeping the
/// upstream order for ties, and truncates to [limit].
List<ScrapeCandidate> rankCandidates(
  ScrapeKey key,
  List<RawCandidate> raw, {
  int limit = 5,
  bool score = true,
}) {
  final indexed = <({int index, ScrapeCandidate candidate})>[];
  for (var index = 0; index < raw.length; index++) {
    final candidate = raw[index];
    final value = score ? scoreCandidate(key, candidate) : 0.0;
    if (score && value <= excludePenalty / 2) {
      continue;
    }
    indexed.add((
      index: index,
      candidate: ScrapeCandidate(raw: candidate, score: value),
    ));
  }
  indexed.sort((a, b) {
    final byScore = b.candidate.score.compareTo(a.candidate.score);
    return byScore != 0 ? byScore : a.index.compareTo(b.index);
  });
  return [
    for (final entry in indexed.take(limit)) entry.candidate,
  ];
}
