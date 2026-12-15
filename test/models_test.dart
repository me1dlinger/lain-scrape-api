import 'package:lain_scrape_api/model/api_error.dart';
import 'package:lain_scrape_api/model/lyrics.dart';
import 'package:lain_scrape_api/model/normalize.dart';
import 'package:lain_scrape_api/model/scrape_key.dart';
import 'package:lain_scrape_api/model/scoring.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('ScrapeKey', () {
    test('completes filename, directory and track rule', () {
      final key = ScrapeKey.fromJson({
        'filename': '03 - 晴天.mp3',
        'directory': '/music/周杰伦/叶惠美',
      });
      final completed = key.complete();
      expect(completed.title, '晴天');
      expect(completed.artist, '周杰伦');
      expect(completed.album, '叶惠美');
      expect(completed.track, 3);
      expect(completed.keyword, '晴天|周杰伦|叶惠美');
    });

    test('filename without separator drops only the extension', () {
      final key = ScrapeKey.fromJson({
        'filename': '晴天.flac',
        'directory': '/music/周杰伦/叶惠美',
      }).complete();
      expect(key.title, '晴天');
    });

    test('explicit fields win over filename inference', () {
      final key = ScrapeKey.fromJson({
        'title': '自定义',
        'filename': '03 - 晴天.mp3',
        'directory': '/music/周杰伦/叶惠美',
      }).complete();
      expect(key.title, '自定义');
    });

    test('keyword skips empty fields and normalizes', () {
      final key = ScrapeKey.fromJson({'title': '  晴天 ', 'artist': '周杰伦'})
          .complete();
      expect(key.normalizedKeyword, '晴天|周杰伦');
      expect(key.keyHash.length, 64);
    });
  });

  group('normalize', () {
    test('folds fullwidth ascii, trims and collapses whitespace', () {
      expect(normalizeMetadataText('  ＡＢＣ　１２３  '), 'abc 123');
      expect(normalizeMetadataText('Hello\t\nWorld'), 'hello world');
    });
  });

  group('scoring', () {
    test('exact match outranks partial match and limit applies', () {
      final key = ScrapeKey.fromJson({
        'title': '晴天',
        'artist': '周杰伦',
        'album': '叶惠美',
      }).complete();
      final exact = candidate(sourceId: '1');
      final partial = candidate(sourceId: '2', title: '晴天 (Live)', album: '');
      final ranked = rankCandidates(key, [partial, exact], limit: 5);
      expect(ranked.first.raw.sourceId, '1');
      expect(ranked.first.score, greaterThan(ranked.last.score));
    });

    test('excludeIds drops candidates instead of just lowering score', () {
      final key = ScrapeKey.fromJson({
        'title': '晴天',
        'excludeIds': ['netease:1'],
      });
      final ranked = rankCandidates(
        key,
        [candidate(sourceId: '1'), candidate(sourceId: '2')],
        limit: 5,
      );
      expect(ranked.map((c) => c.raw.sourceId), ['2']);
    });
  });

  group('errors', () {
    test('maps spec error codes to HTTP statuses', () {
      expect(ErrorCode.statusOf(ErrorCode.invalidKey), 400);
      expect(ErrorCode.statusOf(ErrorCode.invalidSize), 400);
      expect(ErrorCode.statusOf(ErrorCode.invalidImage), 502);
      expect(ErrorCode.statusOf(ErrorCode.tooLarge), 413);
      expect(ErrorCode.statusOf(ErrorCode.unauthorized), 401);
      expect(ErrorCode.statusOf(ErrorCode.notFound), 404);
      expect(ErrorCode.statusOf(ErrorCode.emptyResults), 200);
      expect(ErrorCode.statusOf(ErrorCode.upstreamRateLimited), 429);
      expect(ErrorCode.statusOf(ErrorCode.upstreamCooldown), 429);
      expect(ErrorCode.statusOf(ErrorCode.upstreamError), 502);
      expect(ErrorCode.statusOf(ErrorCode.clientThrottled), 429);
      expect(ErrorCode.statusOf(ErrorCode.internal), 500);
    });

    test('payload carries retry hints and source', () {
      final failure = ApiFailure.upstreamRateLimited(
        'netease',
        'slow down',
        retryAfterMs: 1200,
      );
      final json = failure.toJson(requestId: 'req_1');
      expect(json['code'], 'upstream_rate_limited');
      expect(json['retryable'], isTrue);
      expect(json['retryAfterMs'], 1200);
      expect(json['source'], 'netease');
      expect(json['requestId'], 'req_1');
    });
  });

  test('lyrics format detection', () {
    const lrc = LyricsPayload(
      source: 'netease',
      sourceId: '1',
      text: '[00:01.00]hello',
      fetchedAt: 0,
    );
    const plain = LyricsPayload(
      source: 'netease',
      sourceId: '1',
      text: 'hello',
      fetchedAt: 0,
    );
    expect(lrc.format, 'lrc');
    expect(plain.format, 'plain');
  });
}
