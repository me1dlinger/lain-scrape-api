import 'dart:math';

import 'package:lain_scrape_api/app_config.dart';
import 'package:lain_scrape_api/model/api_error.dart';
import 'package:lain_scrape_api/service/upstream_client.dart';
import 'package:lain_scrape_api/service/source_runtime.dart';
import 'package:lain_scrape_api/service/token_bucket.dart';
import 'package:test/test.dart';

void main() {
  test('token bucket spends burst then reports the refill wait', () {
    var now = 1000;
    final bucket = TokenBucket(
      perMinute: 12,
      burst: 3,
      now: () => now,
    );
    expect(bucket.tryTake(), isTrue);
    expect(bucket.tryTake(), isTrue);
    expect(bucket.tryTake(), isTrue);
    expect(bucket.waitMs(), closeTo(5000, 1));
    now += 5000;
    expect(bucket.tryTake(), isTrue);
  });

  test('token bucket never overdraws after a partial refill', () {
    var now = 0;
    final bucket = TokenBucket(perMinute: 60, burst: 1, now: () => now);
    expect(bucket.tryTake(), isTrue);
    now = 500;
    expect(bucket.waitMs(), 500);
    now = 1000;
    expect(bucket.tryTake(), isTrue);
  });

  group('SourceRuntime', () {
    SourceRuntime build({int Function()? now}) => SourceRuntime(
      config: AppConfig.load(environment: const {
        'NETEASE_ENABLED': 'true',
        'NETEASE_SEARCH_PER_MINUTE': '12',
        'NETEASE_SEARCH_BURST': '3',
        'NETEASE_CONCURRENCY': '1',
        'NETEASE_DETAIL_CONCURRENCY': '1',
      }).source('netease'),
      now: now,
      random: Random(1),
      minGapMs: 0,
      jitterMs: 0,
    );

    test('two rate-limit responses open a cooldown and skip upstream', () async {
      var now = 0;
      final runtime = build(now: () => now);
      Future<void> failing() async {
        throw UpstreamFailure('upstream 403', statusCode: 403);
      }

      for (var i = 0; i < 2; i++) {
        await expectLater(
          runtime.run(SourceLane.search, interactive: true, body: failing),
          throwsA(isA<ApiFailure>()),
        );
      }
      expect(runtime.toJson()['state'], 'cooldown');
      var upstreamCalls = 0;
      await expectLater(
        runtime.run(
          SourceLane.search,
          interactive: true,
          body: () async {
            upstreamCalls++;
          },
        ),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.code,
            'code',
            ErrorCode.upstreamCooldown,
          ),
        ),
      );
      expect(upstreamCalls, 0);
      now += 60000;
      await runtime.run(SourceLane.search, interactive: true, body: () async {});
      expect(runtime.toJson()['state'], 'ok');
    });

    test('three generic failures degrade the source', () async {
      final runtime = build();
      for (var i = 0; i < 3; i++) {
        await expectLater(
          runtime.run(
            SourceLane.search,
            interactive: true,
            body: () async => throw UpstreamFailure('x', statusCode: 500),
          ),
          throwsA(isA<ApiFailure>()),
        );
      }
      expect(runtime.toJson()['state'], 'degraded');
      expect(runtime.toJson()['consecutiveFailures'], 3);
    });
  });
}
