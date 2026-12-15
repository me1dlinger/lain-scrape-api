import 'dart:convert';
import '../model/lyrics.dart';
import '../model/scrape_candidate.dart';
import '../service/source_runtime.dart';
import '../service/upstream_client.dart';
import 'json_util.dart';
import 'provider_base.dart';

/// QQ Music, using the `musicu.fcg` desktop search endpoint with the legacy
/// `search_for_qq_cp` endpoint as a fallback.
class QqProvider extends ScrapeProvider {
  QqProvider({
    required super.client,
    required super.cache,
    required super.runtime,
    required super.cacheConfig,
  });

  static const _headers = {
    'Referer': 'https://y.qq.com/',
    'Origin': 'https://y.qq.com',
  };

  @override
  Future<List<RawCandidate>> fetchSearch(
    String keyword, {
    required bool interactive,
  }) => runtime.run(
    SourceLane.search,
    interactive: interactive,
    body: () async {
      final body = {
        'req_1': {
          'method': 'DoSearchForQQMusicDesktop',
          'module': 'music.search.SearchCgiService',
          'param': {
            'grp': 1,
            'num_per_page': 20,
            'page_num': 1,
            'query': keyword,
            'search_type': 0,
          },
        },
      };
      var response = await client.post(
        Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode(body),
        timeout: timeout,
      );
      var candidates = _parseMusicu(response);
      if (candidates == null) {
        if (response.statusCode == 403 || response.statusCode == 429) {
          throw UpstreamFailure(
            'qq search rate limited',
            statusCode: response.statusCode,
          );
        }
        response = await client.get(
          Uri.parse(
            'https://shc.y.qq.com/soso/fcgi-bin/search_for_qq_cp'
            '?w=${Uri.encodeQueryComponent(keyword)}&p=1&n=20&format=json',
          ),
          headers: _headers,
          timeout: timeout,
        );
        candidates = _parseLegacy(response);
      }
      if (candidates == null) {
        if (!response.ok) {
          throw UpstreamFailure(
            'qq search returned ${response.statusCode}',
            statusCode: response.statusCode,
          );
        }
        throw UpstreamFailure('qq search response missing song list');
      }
      return candidates;
    },
  );

  List<RawCandidate>? _parseMusicu(UpstreamResponse response) {
    if (!response.ok) {
      return null;
    }
    final root = asMap(response.jsonOrJsonp);
    final req = asMap(root?['req_1']);
    final data = asMap(req?['data']);
    final body = asMap(data?['body']);
    final songs = _songList(body?['song']);
    final merged = songs.isEmpty ? _songList(data?['song']) : songs;
    if (merged.isEmpty) {
      return null;
    }
    return merged
        .map(asMap)
        .whereType<Map<String, Object?>>()
        .map(_mapSong)
        .where((candidate) => candidate.sourceId.isNotEmpty)
        .toList();
  }

  List<RawCandidate>? _parseLegacy(UpstreamResponse response) {
    if (!response.ok) {
      return null;
    }
    final root = asMap(response.jsonOrJsonp);
    final data = asMap(root?['data']);
    final songs = _songList(data?['song']);
    if (songs.isEmpty) {
      return null;
    }
    return songs.map(asMap).whereType<Map<String, Object?>>().map((song) {
      final album = asMap(song['album']);
      return _candidate(
        songId: asText(song['songmid']),
        title: asText(song['songname'] ?? song['title']),
        artists: asList(song['singer']),
        albumName: asText(album?['name'] ?? song['albumname']),
        albumMid: asText(album?['mid'] ?? song['albummid']),
        year: yearFrom(song['pubtime'] ?? song['time_public']),
        track: asInt(song['index_album']),
        durationMs: (asInt(song['interval']) ?? 0) * 1000,
      );
    }).where((candidate) => candidate.sourceId.isNotEmpty).toList();
  }

  @override
  Future<RawCandidate?> fetchDetail(
    String sourceId, {
    required bool interactive,
  }) => runtime.run(
    SourceLane.detail,
    interactive: interactive,
    body: () async {
      final body = {
        'req_1': {
          'method': 'GetSongDetail',
          'module': 'music.pf_song_detail_svr',
          'param': {'song_mid': sourceId},
        },
      };
      final response = await client.post(
        Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode(body),
        timeout: timeout,
      );
      if (!response.ok) {
        throw UpstreamFailure(
          'qq detail returned ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      final root = asMap(response.jsonOrJsonp);
      final req = asMap(root?['req_1']);
      final data = asMap(req?['data']);
      final track = asMap(data?['track_info']);
      if (track == null) {
        return null;
      }
      return _mapSong(track);
    },
  );

  @override
  Future<LyricsPayload?> fetchLyrics(
    String sourceId, {
    required bool interactive,
  }) => runtime.run(
    SourceLane.lyric,
    interactive: interactive,
    body: () async {
      final response = await client.get(
        Uri.parse(
          'https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg'
          '?songmid=$sourceId&format=json&nobase64=1&g_tk=5381',
        ),
        headers: _headers,
        timeout: timeout,
      );
      if (!response.ok) {
        throw UpstreamFailure(
          'qq lyric returned ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      final root = asMap(response.jsonOrJsonp);
      if (root == null) {
        throw UpstreamFailure('qq lyric response is not JSON');
      }
      var text = asText(root['lyric']);
      if (text.isEmpty) {
        return null;
      }
      if (!text.contains('[')) {
        text = _decodeBase64(text);
      }
      var translated = asText(root['trans']);
      if (translated.isNotEmpty && !translated.contains('[')) {
        translated = _decodeBase64(translated);
      }
      return LyricsPayload(
        source: id,
        sourceId: sourceId,
        text: text,
        translated: translated.trim().isEmpty ? null : translated,
        fetchedAt: DateTime.now().millisecondsSinceEpoch,
      );
    },
  );

  /// Both QQ endpoints wrap the songs in `{"list": [...]}`; plain arrays are
  /// tolerated so a minor upstream change does not empty every search.
  static List<Object?> _songList(Object? value) {
    final map = asMap(value);
    if (map != null) {
      return asList(map['list']);
    }
    return asList(value);
  }

  RawCandidate _mapSong(Map<String, Object?> song) {
    final album = asMap(song['album']);
    final singers = asList(song['singer']);
    return _candidate(
      songId: asText(song['mid'] ?? song['songmid']),
      title: asText(song['name'] ?? song['title'] ?? song['songname']),
      artists: singers,
      albumName: asText(album?['name'] ?? song['albumname']),
      albumMid: asText(album?['mid'] ?? song['albummid']),
      year: yearFrom(song['time_public'] ?? song['pubtime']),
      track: asInt(song['index_album']),
      durationMs: (asInt(song['interval']) ?? 0) * 1000,
    );
  }

  RawCandidate _candidate({
    required String songId,
    required String title,
    required List<Object?> artists,
    required String albumName,
    required String albumMid,
    int? year,
    int? track,
    int durationMs = 0,
  }) {
    final artist = joinNames(artists);
    return RawCandidate(
      source: id,
      sourceId: songId,
      title: title,
      artist: artist,
      album: albumName,
      albumArtist: artist,
      year: year,
      track: track,
      coverUrl: albumMid.isEmpty
          ? null
          : 'https://y.gtimg.cn/music/photo_new/T002R300x300M000$albumMid.jpg',
      hasLyrics: true,
      durationMs: durationMs == 0 ? null : durationMs,
    );
  }

  static String _decodeBase64(String value) {
    try {
      return utf8.decode(base64Decode(value), allowMalformed: true);
    } on FormatException {
      return value;
    }
  }
}
