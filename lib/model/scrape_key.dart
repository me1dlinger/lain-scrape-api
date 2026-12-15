import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'normalize.dart';

/// The input key of one scrape request.
///
/// All fields are optional. [complete] reproduces the App's
/// `buildMetadataQuery`: missing title/artist/album/track are recovered from
/// the filename and directory before the upstream query is built.
class ScrapeKey {
  const ScrapeKey({
    this.title = '',
    this.artist = '',
    this.album = '',
    this.track,
    this.year,
    this.filename = '',
    this.directory = '',
    this.excludeIds = const [],
  });

  final String title;
  final String artist;
  final String album;
  final int? track;
  final int? year;
  final String filename;
  final String directory;
  final List<String> excludeIds;

  bool get isEmpty =>
      title.trim().isEmpty && artist.trim().isEmpty && album.trim().isEmpty;

  String get keyword {
    final completed = complete();
    return [completed.title, completed.artist, completed.album]
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .join('|');
  }

  String get normalizedKeyword => normalizeMetadataText(keyword);

  String get keyHash => sha256Hex(jsonEncode(normalizedFields));

  Map<String, Object?> get normalizedFields => {
    'title': normalizeMetadataText(title),
    'artist': normalizeMetadataText(artist),
    'album': normalizeMetadataText(album),
    'track': track,
    'year': year,
  };

  /// Returns a copy whose exclusion list is replaced; used to fold request
  /// options into the key before scoring and swap-budget accounting.
  ScrapeKey withExcludeIds(List<String> ids) => ScrapeKey(
    title: title,
    artist: artist,
    album: album,
    track: track,
    year: year,
    filename: filename,
    directory: directory,
    excludeIds: ids,
  );

  ScrapeKey complete() {
    var nextTitle = title.trim();
    var nextArtist = artist.trim();
    var nextAlbum = album.trim();
    var nextTrack = track;

    final base = _basename(filename);
    if (nextTitle.isEmpty && base.isNotEmpty) {
      final withoutExtension = _stripExtension(base);
      final dash = withoutExtension.indexOf(' - ');
      nextTitle = dash >= 0
          ? withoutExtension.substring(dash + 3).trim()
          : withoutExtension.trim();
    }
    if (nextArtist.isEmpty) {
      nextArtist = _grandparent(directory);
    }
    if (nextAlbum.isEmpty) {
      nextAlbum = _basename(directory);
    }
    if (nextTrack == null && base.isNotEmpty) {
      final match = RegExp(r'^(\d{1,3})[.\-_ ]').firstMatch(base);
      if (match != null) {
        nextTrack = int.tryParse(match.group(1)!);
      }
    }
    return ScrapeKey(
      title: nextTitle,
      artist: nextArtist,
      album: nextAlbum,
      track: nextTrack,
      year: year,
      filename: filename,
      directory: directory,
      excludeIds: excludeIds,
    );
  }

  Map<String, Object?> toJson() {
    final value = complete();
    return {
      if (value.title.isNotEmpty) 'title': value.title,
      if (value.artist.isNotEmpty) 'artist': value.artist,
      if (value.album.isNotEmpty) 'album': value.album,
      if (value.track != null) 'track': value.track,
      if (value.year != null) 'year': value.year,
      if (value.excludeIds.isNotEmpty) 'excludeIds': value.excludeIds,
    };
  }

  static ScrapeKey fromJson(Object? raw) {
    if (raw is! Map) {
      return const ScrapeKey();
    }
    final map = raw.cast<Object?, Object?>();
    String text(String key) => switch (map[key]) {
      final String value => value,
      final num value => '$value',
      _ => '',
    };
    int? number(String key) => switch (map[key]) {
      final int value => value,
      final num value => value.toInt(),
      final String value => int.tryParse(value.trim()),
      _ => null,
    };
    final excludes = map['excludeIds'];
    return ScrapeKey(
      title: text('title'),
      artist: text('artist'),
      album: text('album'),
      track: number('track'),
      year: number('year'),
      filename: text('filename'),
      directory: text('directory'),
      excludeIds: switch (excludes) {
        final List<Object?> list => [
          for (final item in list)
            if (item != null) '$item',
        ],
        final String value when value.trim().isNotEmpty =>
          value.split(',').map((part) => part.trim()).toList(),
        _ => const <String>[],
      },
    );
  }

  static String _basename(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    final parts = trimmed.split(RegExp(r'[/\\]'));
    return parts.isEmpty ? trimmed : parts.last;
  }

  static String _grandparent(String directory) {
    final parts = directory
        .trim()
        .split(RegExp(r'[/\\]'))
        .where((part) => part.isNotEmpty && part != '.')
        .toList();
    if (parts.length >= 2) {
      return parts[parts.length - 2];
    }
    return '';
  }

  static String _stripExtension(String filename) {
    final dot = filename.lastIndexOf('.');
    if (dot <= 0 || dot == filename.length - 1) {
      return filename;
    }
    return filename.substring(0, dot);
  }
}

/// SHA-256 hex digest, shared by key hashes and image ids.
String sha256Hex(String value) =>
    sha256.convert(utf8.encode(value)).toString();
