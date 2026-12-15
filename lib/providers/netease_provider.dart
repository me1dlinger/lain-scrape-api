import '../model/lyrics.dart';
import '../model/scrape_candidate.dart';
import '../service/source_runtime.dart';
import '../service/upstream_client.dart';
import 'json_util.dart';
import 'provider_base.dart';

/// NetEase Cloud Music, using the same public web endpoints the reference
/// implementations use. Search falls back to the legacy endpoint once.
class NetEaseProvider extends ScrapeProvider {
  NetEaseProvider({
    required super.client,
    required super.cache,
    required super.runtime,
    required super.cacheConfig,
  });

  static const _headers = {
    'Referer': 'https://music.163.com/',
    'Cookie': 'appver=8.7.01; os=pc',
  };

  @override
  Future<List<RawCandidate>> fetchSearch(
    String keyword, {
    required bool interactive,
  }) => runtime.run(
    SourceLane.search,
    interactive: interactive,
    body: () async {
      final encoded = Uri.encodeQueryComponent(keyword);
      var response = await client.get(
        Uri.parse(
          'https://music.163.com/api/cloudsearch/pc?s=$encoded&type=1&limit=20&offset=0',
        ),
        headers: _headers,
        timeout: timeout,
      );
      if (response.statusCode == 403 || response.statusCode == 429) {
        throw UpstreamFailure(
          'netease search rate limited',
          statusCode: response.statusCode,
        );
      }
      if (!response.ok || response.json?['result'] == null) {
        response = await client.get(
          Uri.parse(
            'https://music.163.com/api/search/get?s=$encoded&type=1&limit=20&offset=0',
          ),
          headers: _headers,
          timeout: timeout,
        );
      }
      if (!response.ok) {
        throw UpstreamFailure(
          'netease search returned ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      final root = asMap(response.json);
      final result = asMap(root?['result']);
      if (result == null) {
        throw UpstreamFailure('netease search response missing result');
      }
      return asList(result['songs'])
          .map(asMap)
          .whereType<Map<String, Object?>>()
          .map(_mapSong)
          .where((candidate) => candidate.sourceId.isNotEmpty)
          .toList();
    },
  );

  @override
  Future<RawCandidate?> fetchDetail(
    String sourceId, {
    required bool interactive,
  }) => runtime.run(
    SourceLane.detail,
    interactive: interactive,
    body: () async {
      final encoded = Uri.encodeQueryComponent(sourceId);
      final response = await client.get(
        Uri.parse(
          'https://music.163.com/api/song/detail/?id=$encoded&ids=%5B$encoded%5D',
        ),
        headers: _headers,
        timeout: timeout,
      );
      if (!response.ok) {
        throw UpstreamFailure(
          'netease detail returned ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      final songs = asList(asMap(response.json)?['songs']);
      if (songs.isEmpty) {
        return null;
      }
      return _mapSong(asMap(songs.first)!);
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
          'https://music.163.com/api/song/lyric?id=$sourceId&lv=-1&kv=-1&tv=-1',
        ),
        headers: _headers,
        timeout: timeout,
      );
      if (!response.ok) {
        throw UpstreamFailure(
          'netease lyric returned ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      final root = asMap(response.json);
      if (root == null) {
        throw UpstreamFailure('netease lyric response is not JSON');
      }
      final lrc = asText(asMap(root['lrc'])?['lyric']);
      if (lrc.trim().isEmpty) {
        return null;
      }
      final translated = asText(asMap(root['tlyric'])?['lyric']);
      return LyricsPayload(
        source: id,
        sourceId: sourceId,
        text: lrc,
        translated: translated.trim().isEmpty ? null : translated,
        fetchedAt: DateTime.now().millisecondsSinceEpoch,
      );
    },
  );

  RawCandidate _mapSong(Map<String, Object?> song) {
    final album = asMap(song['al'] ?? song['album']);
    final artist = joinNames(song['ar'] ?? song['artists']);
    final albumArtist = asText(asMap(album?['artist'])?['name']);
    final cover = asText(album?['picUrl'] ?? song['picUrl']);
    final year = yearFrom(album?['publishTime'] ?? song['publishTime']);
    final track = asInt(song['no'] ?? song['trackNumber']);
    final duration = asInt(song['dt'] ?? song['duration']);
    return RawCandidate(
      source: id,
      sourceId: asText(song['id']),
      title: asText(song['name']),
      artist: artist,
      album: asText(album?['name']),
      albumArtist: albumArtist,
      year: year,
      track: track,
      coverUrl: cover.isEmpty ? null : cover.replaceFirst('http://', 'https://'),
      hasLyrics: true,
      durationMs: duration,
    );
  }
}
