import 'dart:io';

import 'shared/service_info.dart';

/// One upstream source as configured for this process.
class SourceConfig {
  SourceConfig({
    required this.id,
    required this.displayName,
    required this.enabled,
    required this.timeoutMs,
    required this.searchPerMinute,
    required this.searchBurst,
    required this.detailPerMinute,
    required this.lyricPerMinute,
    required this.coverPerMinute,
    required this.concurrency,
    required this.detailConcurrency,
    this.proxy = '',
    this.priority = 0,
  });

  final String id;
  final String displayName;
  final bool enabled;
  final int timeoutMs;
  final int searchPerMinute;
  final int searchBurst;
  final int detailPerMinute;
  final int lyricPerMinute;
  final int coverPerMinute;
  final int concurrency;
  final int detailConcurrency;
  final String proxy;
  final int priority;

  SourceConfig copyWith({bool? enabled, int? timeoutMs, String? proxy}) =>
      SourceConfig(
        id: id,
        displayName: displayName,
        enabled: enabled ?? this.enabled,
        timeoutMs: timeoutMs ?? this.timeoutMs,
        searchPerMinute: searchPerMinute,
        searchBurst: searchBurst,
        detailPerMinute: detailPerMinute,
        lyricPerMinute: lyricPerMinute,
        coverPerMinute: coverPerMinute,
        concurrency: concurrency,
        detailConcurrency: detailConcurrency,
        proxy: proxy ?? this.proxy,
        priority: priority,
      );
}

/// Timing and batching knobs for asynchronous scrape jobs.
class JobConfig {
  const JobConfig({
    this.startDelayMaxMs = 3000,
    this.minDelayMs = 350,
    this.jitterMs = 200,
    this.chunkSize = 100,
    this.chunkPauseMinMs = 3000,
    this.chunkPauseMaxMs = 8000,
    this.queueLimit = 200,
    this.maxConcurrency = 4,
  });

  final int startDelayMaxMs;
  final int minDelayMs;
  final int jitterMs;
  final int chunkSize;
  final int chunkPauseMinMs;
  final int chunkPauseMaxMs;
  final int queueLimit;
  final int maxConcurrency;
}

/// Cache lifetimes and image limits.
class CacheConfig {
  const CacheConfig({
    this.searchTtl = const Duration(hours: 24),
    this.negativeTtl = const Duration(minutes: 10),
    this.detailTtl = const Duration(days: 7),
    this.lyricsTtl = const Duration(days: 30),
    this.emptyLyricsTtl = const Duration(hours: 24),
    this.candidatesTtl = const Duration(hours: 6),
    this.imageLimitBytes = 2 * 1024 * 1024 * 1024,
    this.maxImageBytes = 5 * 1024 * 1024,
  });

  final Duration searchTtl;
  final Duration negativeTtl;
  final Duration detailTtl;
  final Duration lyricsTtl;
  final Duration emptyLyricsTtl;
  final Duration candidatesTtl;
  final int imageLimitBytes;
  final int maxImageBytes;
}

/// Effective configuration, resolved from defaults, `config.conf` and then
/// environment variables in that order of increasing priority.
class AppConfig {
  AppConfig({
    required this.port,
    required this.apiKey,
    required this.dataDir,
    required this.logRetentionDays,
    required this.rateLimitPerMinute,
    required this.baseUrl,
    required this.sources,
    required this.jobs,
    required this.cache,
    this.configFile = 'config.conf',
  });

  final int port;
  final String apiKey;
  final String dataDir;
  final int logRetentionDays;
  final int rateLimitPerMinute;

  /// Public origin used when building image URLs. Empty means relative URLs.
  final String baseUrl;
  final Map<String, SourceConfig> sources;
  final JobConfig jobs;
  final CacheConfig cache;
  final String configFile;

  String get dbPath => '$dataDir/scrape.db';
  String get logPath => '$dataDir/logs.db';
  String get imageDir => '$dataDir/images';

  SourceConfig source(String id) => sources[id] ?? _disabledSource(id);

  List<String> get enabledSourceIds => [
    for (final source in sources.values)
      if (source.enabled) source.id,
  ];

  static AppConfig load({
    Map<String, String>? environment,
    String? configPath,
  }) {
    final env = environment ?? Platform.environment;
    final path =
        configPath ??
        _nonEmpty(env['CONFIG_FILE']) ??
        _nonEmpty(env['CONFIG_PATH']) ??
        'config.conf';
    final file = File(path);
    final values = file.existsSync()
        ? _parseIni(file.readAsStringSync())
        : const <String, Map<String, String>>{};

    String pick(String section, String key, String? envKey, String fallback) {
      final fromEnv = envKey == null ? null : _nonEmpty(env[envKey]);
      if (fromEnv != null) {
        return fromEnv;
      }
      return _nonEmpty(values[section]?[key]) ?? fallback;
    }

    int pickInt(String section, String key, String? envKey, int fallback) {
      final raw = pick(section, key, envKey, '$fallback');
      return int.tryParse(raw) ?? fallback;
    }


    final port = _clampInt(pickInt('server', 'port', 'PORT', defaultPort), 1, 65535);
    final dataDir = pick('server', 'data_dir', 'DATA_DIR', './data');
    final baseUrl = pick('upstream', 'base_url', 'BASE_URL', defaultBaseUrl);
    final rateLimit = pickInt('api', 'rate_limit', 'RATE_LIMIT_PER_MINUTE', 600);
    final retention = pickInt('log', 'retention_days', 'LOG_RETENTION_DAYS', 30);

    final sources = <String, SourceConfig>{
      'netease': _sourceConfig(
        id: 'netease',
        displayName: '网易云音乐',
        values: values,
        env: env,
        defaults: SourceConfig(
          id: 'netease',
          displayName: '网易云音乐',
          enabled: true,
          timeoutMs: 8000,
          searchPerMinute: 12,
          searchBurst: 3,
          detailPerMinute: 40,
          lyricPerMinute: 40,
          coverPerMinute: 30,
          concurrency: 1,
          detailConcurrency: 4,
          priority: 0,
        ),
      ),
      'qq': _sourceConfig(
        id: 'qq',
        displayName: 'QQ 音乐',
        values: values,
        env: env,
        defaults: SourceConfig(
          id: 'qq',
          displayName: 'QQ 音乐',
          enabled: true,
          timeoutMs: 8000,
          searchPerMinute: 12,
          searchBurst: 3,
          detailPerMinute: 20,
          lyricPerMinute: 20,
          coverPerMinute: 15,
          concurrency: 1,
          detailConcurrency: 1,
          priority: 1,
        ),
      ),
    };

    return AppConfig(
      port: port,
      apiKey: pick('api', 'api_key', 'API_KEY', defaultApiKey),
      dataDir: dataDir,
      logRetentionDays: retention < 1 ? 1 : retention,
      rateLimitPerMinute: rateLimit < 1 ? 1 : rateLimit,
      baseUrl: baseUrl,
      sources: sources,
      jobs: JobConfig(
        startDelayMaxMs: _nonNegative(
          pickInt('jobs', 'start_delay_max_ms', 'JOBS_START_DELAY_MAX_MS', 3000),
        ),
        minDelayMs: _nonNegative(
          pickInt('jobs', 'delay_ms', 'JOBS_DELAY_MS', 350),
        ),
        jitterMs: _nonNegative(
          pickInt('jobs', 'jitter_ms', 'JOBS_JITTER_MS', 200),
        ),
        chunkPauseMinMs: _nonNegative(
          pickInt('jobs', 'chunk_pause_min_ms', 'JOBS_CHUNK_PAUSE_MIN_MS', 3000),
        ),
        chunkPauseMaxMs: _nonNegative(
          pickInt('jobs', 'chunk_pause_max_ms', 'JOBS_CHUNK_PAUSE_MAX_MS', 8000),
        ),
        queueLimit: _clampInt(
          pickInt('jobs', 'queue_limit', 'JOBS_QUEUE_LIMIT', 200),
          1,
          10000,
        ),
      ),
      cache: CacheConfig(
        searchTtl: Duration(
          milliseconds: pickInt(
            'cache',
            'search_ttl_ms',
            'CACHE_SEARCH_TTL_MS',
            86400000,
          ),
        ),
        negativeTtl: Duration(
          milliseconds: pickInt(
            'cache',
            'negative_ttl_ms',
            'CACHE_NEGATIVE_TTL_MS',
            600000,
          ),
        ),
        detailTtl: Duration(
          milliseconds: pickInt(
            'cache',
            'detail_ttl_ms',
            'CACHE_DETAIL_TTL_MS',
            604800000,
          ),
        ),
        lyricsTtl: Duration(
          milliseconds: pickInt(
            'cache',
            'lyrics_ttl_ms',
            'CACHE_LYRICS_TTL_MS',
            2592000000,
          ),
        ),
        emptyLyricsTtl: Duration(
          milliseconds: pickInt(
            'cache',
            'empty_lyrics_ttl_ms',
            'CACHE_EMPTY_LYRICS_TTL_MS',
            86400000,
          ),
        ),
        candidatesTtl: Duration(
          milliseconds: pickInt(
            'cache',
            'candidates_ttl_ms',
            'CACHE_CANDIDATES_TTL_MS',
            21600000,
          ),
        ),
        imageLimitBytes: pickInt(
          'images',
          'cache_limit_bytes',
          'IMAGE_CACHE_LIMIT_BYTES',
          2 * 1024 * 1024 * 1024,
        ),
        maxImageBytes: _clampInt(
          pickInt('images', 'max_bytes', 'IMAGE_MAX_BYTES', 5 * 1024 * 1024),
          1024,
          64 * 1024 * 1024,
        ),
      ),
      configFile: path,
    );
  }

  static SourceConfig _sourceConfig({
    required String id,
    required String displayName,
    required Map<String, Map<String, String>> values,
    required Map<String, String> env,
    required SourceConfig defaults,
  }) {
    final section = values[id] ?? const <String, String>{};
    final upper = id.toUpperCase();
    String pick(String key, String envKey, String fallback) =>
        _nonEmpty(env[envKey]) ?? _nonEmpty(section[key]) ?? fallback;
    int pickInt(String key, String envKey, int fallback) =>
        int.tryParse(pick(key, envKey, '$fallback')) ?? fallback;
    return SourceConfig(
      id: id,
      displayName: displayName,
      enabled:
          _parseBool(pick('enabled', '${upper}_ENABLED', 'true')) ??
          defaults.enabled,
      timeoutMs: _clampInt(
        pickInt('timeout_ms', '${upper}_TIMEOUT_MS', defaults.timeoutMs),
        500,
        120000,
      ),
      searchPerMinute: _clampInt(
        pickInt(
          'search_per_minute',
          '${upper}_SEARCH_PER_MINUTE',
          defaults.searchPerMinute,
        ),
        1,
        600,
      ),
      searchBurst: _clampInt(
        pickInt('search_burst', '${upper}_SEARCH_BURST', defaults.searchBurst),
        1,
        60,
      ),
      detailPerMinute: _clampInt(
        pickInt(
          'detail_per_minute',
          '${upper}_DETAIL_PER_MINUTE',
          defaults.detailPerMinute,
        ),
        1,
        600,
      ),
      lyricPerMinute: _clampInt(
        pickInt(
          'lyric_per_minute',
          '${upper}_LYRIC_PER_MINUTE',
          defaults.lyricPerMinute,
        ),
        1,
        600,
      ),
      coverPerMinute: _clampInt(
        pickInt(
          'cover_per_minute',
          '${upper}_COVER_PER_MINUTE',
          defaults.coverPerMinute,
        ),
        1,
        600,
      ),
      concurrency: _clampInt(
        pickInt('concurrency', '${upper}_CONCURRENCY', defaults.concurrency),
        1,
        8,
      ),
      detailConcurrency: _clampInt(
        pickInt(
          'detail_concurrency',
          '${upper}_DETAIL_CONCURRENCY',
          defaults.detailConcurrency,
        ),
        1,
        8,
      ),
      proxy: pick('proxy', '${upper}_PROXY', defaults.proxy),
      priority: defaults.priority,
    );
  }

  static Map<String, Map<String, String>> _parseIni(String text) {
    final result = <String, Map<String, String>>{};
    var section = 'server';
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      var line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        section = line.substring(1, line.length - 1).trim().toLowerCase();
        continue;
      }
      final equals = line.indexOf('=');
      if (equals <= 0) {
        continue;
      }
      line = line.substring(0, equals).trim().toLowerCase();
      final value = rawLine.substring(rawLine.indexOf('=') + 1).trim();
      result.putIfAbsent(section, () => <String, String>{})[line] = value;
    }
    return result;
  }

  static String? _nonEmpty(String? value) {
    if (value == null) {
      return null;
    }
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static bool? _parseBool(String value) {
    switch (value.trim().toLowerCase()) {
      case '1':
      case 'true':
      case 'yes':
      case 'on':
        return true;
      case '0':
      case 'false':
      case 'no':
      case 'off':
        return false;
    }
    return null;
  }

  static int _clampInt(int value, int min, int max) =>
      value < min ? min : (value > max ? max : value);

  static int _nonNegative(int value) => value < 0 ? 0 : value;

  static SourceConfig _disabledSource(String id) => SourceConfig(
    id: id,
    displayName: id,
    enabled: false,
    timeoutMs: 8000,
    searchPerMinute: 1,
    searchBurst: 1,
    detailPerMinute: 1,
    lyricPerMinute: 1,
    coverPerMinute: 1,
    concurrency: 1,
    detailConcurrency: 1,
  );
}
