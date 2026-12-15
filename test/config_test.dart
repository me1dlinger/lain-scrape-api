import 'dart:io';

import 'package:lain_scrape_api/app_config.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late String configPath;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('lain-scrape-config');
    configPath = '${dir.path}/config.conf';
    File(configPath).writeAsStringSync('''
[server]
port = 9000
data_dir = ${dir.path}/file-data

[api]
api_key = file-key
rate_limit = 42

[netease]
enabled = false
timeout_ms = 1234

[jobs]
delay_ms = 900

[cache]
search_ttl_ms = 1000
''');
  });

  tearDown(() {
    dir.deleteSync(recursive: true);
  });

  test('built-in defaults apply without a config file', () {
    final config = AppConfig.load(
      environment: {'CONFIG_FILE': '${dir.path}/missing.conf'},
      configPath: '${dir.path}/missing.conf',
    );
    expect(config.port, 8385);
    expect(config.apiKey, 'admin@scrape');
    expect(config.dataDir, './data');
    expect(config.source('netease').enabled, isTrue);
  });

  test('config.conf overrides defaults', () {
    final config = AppConfig.load(
      environment: {'CONFIG_FILE': configPath},
      configPath: configPath,
    );
    expect(config.port, 9000);
    expect(config.apiKey, 'file-key');
    expect(config.rateLimitPerMinute, 42);
    expect(config.source('netease').enabled, isFalse);
    expect(config.source('netease').timeoutMs, 1234);
    expect(config.jobs.minDelayMs, 900);
    expect(config.cache.searchTtl.inMilliseconds, 1000);
  });

  test('environment wins over config.conf', () {
    final config = AppConfig.load(
      environment: {
        'CONFIG_FILE': configPath,
        'PORT': '9999',
        'API_KEY': 'env-key',
        'DATA_DIR': '${dir.path}/env-data',
        'NETEASE_ENABLED': 'true',
        'QQ_ENABLED': 'false',
        'JOBS_DELAY_MS': '10',
      },
      configPath: configPath,
    );
    expect(config.port, 9999);
    expect(config.apiKey, 'env-key');
    expect(config.dataDir, '${dir.path}/env-data');
    expect(config.source('netease').enabled, isTrue);
    expect(config.source('qq').enabled, isFalse);
    expect(config.jobs.minDelayMs, 10);
  });
}
