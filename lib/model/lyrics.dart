/// Lyric text fetched from a provider.
class LyricsPayload {
  const LyricsPayload({
    required this.source,
    required this.sourceId,
    required this.text,
    this.translated,
    this.fetchedAt,
    this.cache,
  });

  final String source;
  final String sourceId;
  final String text;
  final String? translated;
  final int? fetchedAt;
  final CacheInfo? cache;

  bool get isEmpty => text.trim().isEmpty;

  String get format {
    if (text.contains('[')) {
      return 'lrc';
    }
    return text.trim().isEmpty ? 'unknown' : 'plain';
  }

  Map<String, Object?> toJson({bool inline = true}) => {
    'source': source,
    'sourceId': sourceId,
    'format': format,
    'text': inline ? text : null,
    'translated': inline ? translated : null,
    'fetchedAt': fetchedAt,
    'cache': cache?.toJson() ?? const {'hit': false, 'ageMs': 0},
  };

  LyricsPayload withCache(CacheInfo info) => LyricsPayload(
    source: source,
    sourceId: sourceId,
    text: text,
    translated: translated,
    fetchedAt: fetchedAt,
    cache: info,
  );

  LyricsPayload withFetchedAt(int value) => LyricsPayload(
    source: source,
    sourceId: sourceId,
    text: text,
    translated: translated,
    fetchedAt: value,
    cache: cache,
  );
}

/// The cache descriptor carried by every cached payload.
class CacheInfo {
  const CacheInfo({
    required this.hit,
    this.ageMs = 0,
    this.expiresAt,
  });

  final bool hit;
  final int ageMs;
  final int? expiresAt;

  Map<String, Object?> toJson() => {
    'hit': hit,
    'ageMs': ageMs,
    if (expiresAt != null) 'expiresAt': expiresAt,
  };
}
