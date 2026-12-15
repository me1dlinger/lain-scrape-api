import 'scrape_key.dart';

/// A candidate exactly as a provider parsed it, before scoring.
class RawCandidate {
  const RawCandidate({
    required this.source,
    required this.sourceId,
    required this.title,
    this.artist = '',
    this.album = '',
    this.albumArtist = '',
    this.year,
    this.track,
    this.coverUrl,
    this.hasLyrics = false,
    this.durationMs,
  });

  final String source;
  final String sourceId;
  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final int? year;
  final int? track;
  final String? coverUrl;
  final bool hasLyrics;
  final int? durationMs;

  String get coverImageId =>
      coverUrl == null ? '' : imageIdFor(coverUrl!, source);

  RawCandidate copyWith({
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    int? year,
    int? track,
    String? coverUrl,
    bool? hasLyrics,
    int? durationMs,
  }) => RawCandidate(
    source: source,
    sourceId: sourceId,
    title: title ?? this.title,
    artist: artist ?? this.artist,
    album: album ?? this.album,
    albumArtist: albumArtist ?? this.albumArtist,
    year: year ?? this.year,
    track: track ?? this.track,
    coverUrl: coverUrl ?? this.coverUrl,
    hasLyrics: hasLyrics ?? this.hasLyrics,
    durationMs: durationMs ?? this.durationMs,
  );

  Map<String, Object?> toJson() => {
    'source': source,
    'sourceId': sourceId,
    'title': title,
    'artist': artist,
    'album': album,
    'albumArtist': albumArtist,
    if (year != null) 'year': year,
    if (track != null) 'track': track,
    if (coverUrl != null) 'coverUrl': coverUrl,
    'hasLyrics': hasLyrics,
    if (durationMs != null) 'durationMs': durationMs,
  };

  factory RawCandidate.fromJson(Map<String, Object?> json) => RawCandidate(
    source: json['source'] as String,
    sourceId: '${json['sourceId']}',
    title: json['title'] as String? ?? '',
    artist: json['artist'] as String? ?? '',
    album: json['album'] as String? ?? '',
    albumArtist: json['albumArtist'] as String? ?? '',
    year: (json['year'] as num?)?.toInt(),
    track: (json['track'] as num?)?.toInt(),
    coverUrl: json['coverUrl'] as String?,
    hasLyrics: json['hasLyrics'] as bool? ?? true,
    durationMs: (json['durationMs'] as num?)?.toInt(),
  );
}

/// Image metadata known at response time; `null` means "not cached yet".
class StoredImageMeta {
  const StoredImageMeta({
    required this.imageId,
    required this.source,
    required this.upstreamUrl,
    required this.mime,
    required this.width,
    required this.height,
    required this.bytes,
    required this.cached,
  });

  final String imageId;
  final String source;
  final String upstreamUrl;
  final String mime;
  final int? width;
  final int? height;
  final int bytes;
  final bool cached;
}

/// A scored candidate with the service's own cover URL.
class ScrapeCandidate {
  const ScrapeCandidate({
    required this.raw,
    required this.score,
    this.image,
  });

  final RawCandidate raw;
  final double score;
  final StoredImageMeta? image;

  String get key => '${raw.source}:${raw.sourceId}';

  Map<String, Object?> toJson({
    String baseUrl = '',
    bool includeUpstreamUrl = false,
  }) {
    final coverUrl = raw.coverUrl;
    final meta = image;
    final imageId = raw.coverImageId;
    return {
      'source': raw.source,
      'sourceId': raw.sourceId,
      'key': key,
      'title': raw.title,
      'artist': raw.artist,
      'album': raw.album,
      'albumArtist': raw.albumArtist,
      'year': raw.year,
      'track': raw.track,
      'score': _scoreValue(score),
      if (coverUrl != null && coverUrl.isNotEmpty)
        'cover': {
          'imageId': imageId,
          'url': imageUrl(baseUrl, imageId),
          'thumbUrl': imageUrl(baseUrl, imageId, size: 300),
          'width': meta?.width,
          'height': meta?.height,
          'cached': meta?.cached ?? false,
          'mime': meta?.mime ?? 'image/jpeg',
          if (includeUpstreamUrl) 'upstreamCoverUrl': coverUrl,
        }
      else
        'cover': null,
      'hasLyrics': raw.hasLyrics,
      'durationMs': raw.durationMs,
    };
  }

  static num _scoreValue(double value) =>
      value == value.roundToDouble() ? value.round() : value;
}

/// `img_` + sha256(upstreamUrl + '|' + source)[:16].
String imageIdFor(String upstreamUrl, String source) =>
    'img_${sha256Hex('$upstreamUrl|$source').substring(0, 16)}';

/// The stable, service-owned URL of a cached cover.
String imageUrl(String baseUrl, String imageId, {int? size}) {
  final origin = baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  final query = size == null ? '' : '?size=$size';
  return '$origin/api/v1/images/$imageId$query';
}
