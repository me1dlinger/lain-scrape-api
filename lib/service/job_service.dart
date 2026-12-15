import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart';

import '../app_config.dart';
import '../model/api_error.dart';
import '../model/job.dart';
import '../model/scrape_candidate.dart';
import '../model/scrape_key.dart';
import 'image_store.dart';
import 'lyrics_service.dart';
import 'search_service.dart';

/// One item submitted to a batch scrape.
class BatchItem {
  const BatchItem({required this.itemId, required this.key});

  final String itemId;
  final ScrapeKey key;
}

/// A persisted job plus its counters.
class JobRecord {
  JobRecord({
    required this.id,
    required this.status,
    required this.total,
    required this.done,
    required this.succeeded,
    required this.empty,
    required this.failed,
    required this.createdAt,
    required this.startedAt,
    required this.finishedAt,
    required this.options,
    required this.rateLimitedSources,
    required this.errors,
    required this.cancelRequested,
  });

  final String id;
  JobStatus status;
  final int total;
  int done;
  int succeeded;
  int empty;
  int failed;
  final int createdAt;
  int? startedAt;
  int? finishedAt;
  final Map<String, Object?> options;
  final List<String> rateLimitedSources;
  final Map<String, Object?> errors;
  bool cancelRequested;
}

/// Asynchronous, observable and resumable batch execution.
///
/// Jobs and item results live in SQLite; a process restart marks running jobs
/// queued and starts them again without re-querying completed items.
class JobService {
  JobService({
    required Database db,
    required this.config,
    required this.search,
    required this.lyrics,
    required this.images,
    Random? random,
  }) : _db = db,
       _random = random ?? Random() {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS jobs (
        id TEXT PRIMARY KEY,
        status TEXT NOT NULL,
        total INTEGER NOT NULL,
        done INTEGER NOT NULL DEFAULT 0,
        succeeded INTEGER NOT NULL DEFAULT 0,
        empty INTEGER NOT NULL DEFAULT 0,
        failed INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        started_at INTEGER,
        finished_at INTEGER,
        options TEXT NOT NULL,
        rate_limited TEXT NOT NULL DEFAULT '[]',
        errors TEXT NOT NULL DEFAULT '{}',
        cancel_requested INTEGER NOT NULL DEFAULT 0,
        idempotency_key TEXT
      )
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS job_items (
        job_id TEXT NOT NULL,
        item_id TEXT NOT NULL,
        position INTEGER NOT NULL,
        key_json TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        result_json TEXT,
        error_json TEXT,
        updated_at INTEGER,
        PRIMARY KEY (job_id, item_id)
      )
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS job_items_job ON job_items(job_id, position)',
    );
    _db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS jobs_idempotency '
      'ON jobs(idempotency_key) WHERE idempotency_key IS NOT NULL',
    );
  }

  final Database _db;
  final AppConfig config;
  final SearchService search;
  final LyricsService lyrics;
  final ImageStore images;
  final Random _random;
  final Map<String, Future<void>> _running = {};

  static const int pollAfterMs = 1000;

  Future<JobRecord> create({
    String? idempotencyKey,
    required List<BatchItem> items,
    required Map<String, Object?> options,
  }) async {
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      final existing = _db.select(
        'SELECT * FROM jobs WHERE idempotency_key = ?',
        [idempotencyKey],
      );
      if (existing.isNotEmpty) {
        return _record(existing.first);
      }
    }
    final id = _newId();
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('BEGIN');
    try {
      _db.execute(
        'INSERT INTO jobs(id, status, total, created_at, options, idempotency_key) '
        'VALUES(?, ?, ?, ?, ?, ?)',
        [
          id,
          JobStatus.queued.name,
          items.length,
          now,
          jsonEncode(options),
          idempotencyKey == null || idempotencyKey.isEmpty
              ? null
              : idempotencyKey,
        ],
      );
      final statement = _db.prepare(
        'INSERT INTO job_items(job_id, item_id, position, key_json) '
        'VALUES(?, ?, ?, ?)',
      );
      try {
        for (var index = 0; index < items.length; index++) {
          statement.execute([
            id,
            items[index].itemId,
            index,
            jsonEncode(items[index].key.toJson()),
          ]);
        }
      } finally {
        statement.dispose();
      }
      _db.execute('COMMIT');
    } catch (error) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    launch(id);
    return (await get(id))!;
  }

  void launch(String id) {
    if (_running.containsKey(id)) {
      return;
    }
    final record = _lookup(id);
    if (record == null || record.status.terminal) {
      return;
    }
    final future = _startAfterJitter(id);
    _running[id] = future;
    unawaited(future.whenComplete(() => _running.remove(id)));
  }

  Future<void> _startAfterJitter(String id) async {
    final maxDelay = config.jobs.startDelayMaxMs;
    if (maxDelay > 0) {
      await Future<void>.delayed(
        Duration(milliseconds: _random.nextInt(maxDelay + 1)),
      );
    }
    await _run(id);
  }

  Future<void> _run(String id) async {
    var record = _lookup(id);
    if (record == null || record.status.terminal) {
      return;
    }
    if (record.cancelRequested) {
      _finalize(id, JobStatus.cancelled);
      return;
    }
    _db.execute(
      'UPDATE jobs SET status = ?, started_at = COALESCE(started_at, ?) '
      'WHERE id = ? AND status = ?',
      [
        JobStatus.running.name,
        DateTime.now().millisecondsSinceEpoch,
        id,
        JobStatus.queued.name,
      ],
    );
    final pending = _db.select(
      "SELECT item_id, position, key_json FROM job_items "
      "WHERE job_id = ? AND status = 'pending' ORDER BY position",
      [id],
    );
    final options = record.options;
    final concurrency = _int(options['concurrency'], 2).clamp(1, 4);
    final delayMs = _int(options['delayMs'], 350).clamp(0, 10000);
    final stopOnRateLimit = options['stopOnRateLimit'] == true;
    var next = 0;

    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= pending.length) {
          return;
        }
        if (await _isCancelled(id)) {
          return;
        }
        if (index > 0) {
          if (config.jobs.chunkSize > 0 &&
              index % config.jobs.chunkSize == 0) {
            final pause = config.jobs.chunkPauseMinMs +
                _random.nextInt(
                  max(
                    0,
                    config.jobs.chunkPauseMaxMs - config.jobs.chunkPauseMinMs + 1,
                  ),
                );
            await Future<void>.delayed(Duration(milliseconds: pause));
          }
          await Future<void>.delayed(
            Duration(
              milliseconds:
                  delayMs + _random.nextInt(config.jobs.jitterMs + 1),
            ),
          );
        }
        if (await _isCancelled(id)) {
          return;
        }
        final row = pending[index];
        await _processItem(
          id,
          row['item_id'] as String,
          asKey(row['key_json'] as String),
          options,
          stopOnRateLimit,
        );
      }
    }

    await Future.wait([
      for (var i = 0; i < min(concurrency, pending.length); i++) worker(),
    ]);
    record = _lookup(id);
    if (record == null) {
      return;
    }
    if (await _isCancelled(id)) {
      _finalize(id, JobStatus.cancelled);
    } else {
      _finalize(id, JobStatus.done);
    }
  }

  Future<void> _processItem(
    String jobId,
    String itemId,
    ScrapeKey key,
    Map<String, Object?> options,
    bool stopOnRateLimit,
  ) async {
    final searchOptions = SearchOptions(
      sources: _strings(options['sources']),
      mode: '${options['mode'] ?? 'all'}',
      limitPerSource: _int(options['limitPerSource'], 5).clamp(1, 10),
      score: options['score'] != false,
    );
    Map<String, Object?>? result;
    Map<String, Object?>? failure;
    var attempts = 0;
    while (attempts < 2) {
      attempts++;
      try {
        final outcome = await search.search(
          key,
          searchOptions,
          interactive: false,
        );
        result = _encodeOutcome(outcome, options);
        if (outcome.errors.isNotEmpty) {
          _mergeErrors(jobId, outcome.errors);
        }
        break;
      } on ApiFailure catch (error) {
        if (stopOnRateLimit &&
            (error.code == ErrorCode.upstreamRateLimited ||
                error.code == ErrorCode.upstreamCooldown) &&
            attempts == 1) {
          _markRateLimited(jobId, error.source);
          final waitMs = (error.retryAfterMs ?? 5000).clamp(100, 60000);
          await Future<void>.delayed(Duration(milliseconds: waitMs));
          continue;
        }
        failure = error.toSourceJson();
        break;
      }
    }
    final status = failure != null
        ? JobItemStatus.failed
        : result!['groups'] == null
        ? JobItemStatus.empty
        : (result['groups'] as Map).isEmpty
        ? JobItemStatus.empty
        : JobItemStatus.ok;
    if (status == JobItemStatus.ok) {
      await _augment(result!, options);
    }
    _db.execute(
      'UPDATE job_items SET status = ?, result_json = ?, error_json = ?, '
      'updated_at = ? WHERE job_id = ? AND item_id = ?',
      [
        status.name,
        result == null ? null : jsonEncode(result),
        failure == null ? null : jsonEncode(failure),
        DateTime.now().millisecondsSinceEpoch,
        jobId,
        itemId,
      ],
    );
    _db.execute(
      'UPDATE jobs SET done = done + 1, succeeded = succeeded + ?, '
      'empty = empty + ?, failed = failed + ? WHERE id = ?',
      [
        status == JobItemStatus.ok ? 1 : 0,
        status == JobItemStatus.empty ? 1 : 0,
        status == JobItemStatus.failed ? 1 : 0,
        jobId,
      ],
    );
  }

  Map<String, Object?> _encodeOutcome(
    SearchOutcome outcome,
    Map<String, Object?> options,
  ) {
    final groups = <String, Object?>{};
    for (final entry in outcome.groups.entries) {
      groups[entry.key] = [
        for (final candidate in entry.value)
          {'raw': candidate.raw.toJson(), 'score': candidate.score},
      ];
    }
    final best = outcome.best;
    return {
      'groups': groups,
      if (best != null) 'best': best.key,
    };
  }

  Future<void> _augment(
    Map<String, Object?> result,
    Map<String, Object?> options,
  ) async {
    final bestKey = result['best'];
    if (bestKey is! String) {
      return;
    }
    final parts = bestKey.split(':');
    if (parts.length < 2) {
      return;
    }
    final source = parts.first;
    final sourceId = parts.sublist(1).join(':');
    final provider = search.providers[source];
    if (provider == null) {
      return;
    }
    if (options['includeCover'] == true) {
      try {
        final detail = await provider.detail(sourceId, interactive: false);
        final url = detail?.coverUrl;
        if (url != null && url.isNotEmpty) {
          final meta = await images.resolve(
            source: source,
            url: url,
            client: provider.client,
            runtime: provider.runtime,
            interactive: false,
            timeout: provider.timeout,
          );
          final bytes = images.read(meta.imageId, '300');
          result['cover'] = {
            'imageId': meta.imageId,
            'url': '/api/v1/images/${meta.imageId}?size=300',
            'size': '300',
            'mime': meta.mime,
            'cached': meta.cached,
            if (bytes != null) 'bytesBase64': base64Encode(bytes),
          };
        }
      } on ApiFailure catch (error) {
        result['cover'] = {'error': error.toSourceJson()};
      }
    }
    if (options['includeLyrics'] == true) {
      try {
        final payload = await lyrics.lyrics(
          source,
          sourceId,
          interactive: false,
        );
        result['lyrics'] = payload?.toJson();
        result['hasLyrics'] = payload != null;
      } on ApiFailure catch (error) {
        result['lyrics'] = {'error': error.toSourceJson()};
      }
    }
  }

  Future<bool> _isCancelled(String id) async {
    final rows = _db.select(
      'SELECT cancel_requested FROM jobs WHERE id = ?',
      [id],
    );
    return rows.isNotEmpty && rows.first['cancel_requested'] == 1;
  }

  void _markRateLimited(String id, String? source) {
    if (source == null) {
      return;
    }
    final record = _lookup(id);
    if (record == null) {
      return;
    }
    if (record.rateLimitedSources.contains(source)) {
      return;
    }
    _db.execute(
      'UPDATE jobs SET rate_limited = ? WHERE id = ?',
      [
        jsonEncode([...record.rateLimitedSources, source]),
        id,
      ],
    );
  }

  void _mergeErrors(String id, Map<String, ApiFailure> errors) {
    if (errors.isEmpty) {
      return;
    }
    final record = _lookup(id);
    if (record == null) {
      return;
    }
    final merged = {...record.errors};
    for (final entry in errors.entries) {
      merged[entry.key] = entry.value.toSourceJson();
    }
    _db.execute(
      'UPDATE jobs SET errors = ? WHERE id = ?',
      [jsonEncode(merged), id],
    );
  }

  void _finalize(String id, JobStatus status) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'UPDATE jobs SET status = ?, finished_at = ? WHERE id = ?',
      [status.name, now, id],
    );
  }

  Future<JobRecord?> get(String id) async => _lookup(id);

  Future<JobRecord?> cancel(String id) async {
    final record = _lookup(id);
    if (record == null) {
      return null;
    }
    if (record.status.terminal) {
      return record;
    }
    _db.execute(
      'UPDATE jobs SET cancel_requested = 1 WHERE id = ?',
      [id],
    );
    if (record.status == JobStatus.queued) {
      _finalize(id, JobStatus.cancelled);
    }
    return _lookup(id);
  }

  JobRecord? _lookup(String id) {
    final rows = _db.select('SELECT * FROM jobs WHERE id = ?', [id]);
    if (rows.isEmpty) {
      return null;
    }
    return _record(rows.first);
  }

  JobRecord _record(Row row) => JobRecord(
    id: row['id'] as String,
    status: JobStatus.parse(row['status'] as String),
    total: row['total'] as int,
    done: row['done'] as int,
    succeeded: row['succeeded'] as int,
    empty: row['empty'] as int,
    failed: row['failed'] as int,
    createdAt: row['created_at'] as int,
    startedAt: row['started_at'] as int?,
    finishedAt: row['finished_at'] as int?,
    options: _map(jsonDecode(row['options'] as String)),
    rateLimitedSources: _strings(jsonDecode(row['rate_limited'] as String)),
    errors: _map(jsonDecode(row['errors'] as String)),
    cancelRequested: (row['cancel_requested'] as int) == 1,
  );

  Map<String, Object?> statusJson(JobRecord record) {
    // The protocol reports per-item problems as an array; the per-source
    // failure map is still useful for diagnostics, so it stays alongside.
    final errors = <Map<String, Object?>>[];
    final rows = _db.select(
      "SELECT item_id, status, error_json FROM job_items "
      "WHERE job_id = ? AND status IN ('failed', 'empty') "
      "ORDER BY position LIMIT 20",
      [record.id],
    );
    for (final row in rows) {
      final itemError = <String, Object?>{'itemId': row['item_id']};
      if ('${row['status']}' == 'empty') {
        itemError['code'] = ErrorCode.emptyResults;
        itemError['message'] = 'no candidates';
      } else {
        final raw = row['error_json'] as String?;
        if (raw != null) {
          itemError.addAll(_map(jsonDecode(raw)));
        } else {
          itemError['code'] = ErrorCode.upstreamError;
          itemError['message'] = 'item failed';
        }
      }
      errors.add(itemError);
    }
    return {
      'id': record.id,
      'jobId': record.id,
      'status': record.status.name,
      'total': record.total,
      'done': record.done,
      'succeeded': record.succeeded,
      'empty': record.empty,
      'failed': record.failed,
      'createdAt': record.createdAt,
      'startedAt': record.startedAt,
      'finishedAt': record.finishedAt,
      'nextPollAfterMs': record.status.terminal ? 0 : pollAfterMs,
      'rateLimitedSources': record.rateLimitedSources,
      'options': record.options,
      'errors': errors,
      'sourceErrors': record.errors,
    };
  }

  Future<Map<String, Object?>?> results(
    String id, {
    required String baseUrl,
    int offset = 0,
    int limit = 50,
  }) async {
    final record = _lookup(id);
    if (record == null) {
      return null;
    }
    final rows = _db.select(
      'SELECT * FROM job_items WHERE job_id = ? ORDER BY position '
      'LIMIT ? OFFSET ?',
      [id, limit, offset],
    );
    return {
      'jobId': id,
      'status': record.status.name,
      'total': record.total,
      'done': record.done,
      'offset': offset,
      'limit': limit,
      'items': [
        for (final row in rows) _itemJson(row, baseUrl, record.options),
      ],
    };
  }

  Map<String, Object?> _itemJson(
    Row row,
    String baseUrl,
    Map<String, Object?> options,
  ) {
    final status = JobItemStatus.parse(row['status'] as String);
    final resultRaw = row['result_json'] as String?;
    final errorRaw = row['error_json'] as String?;
    final item = <String, Object?>{
      'itemId': row['item_id'],
      'status': status.name,
    };
    if (errorRaw != null) {
      item['error'] = jsonDecode(errorRaw);
    }
    if (resultRaw != null) {
      final result = _map(jsonDecode(resultRaw));
      item['groups'] = _renderGroups(result, baseUrl);
      final bestKey = result['best'];
      if (bestKey is String) {
        final candidates = _allCandidates(result);
        for (final candidate in candidates) {
          if (candidate.key == bestKey) {
            item['best'] = candidate.toJson(
              baseUrl: baseUrl,
              includeUpstreamUrl: true,
            );
            break;
          }
        }
      }
      final cover = result['cover'];
      if (cover is Map && options['includeCover'] == true) {
        item['cover'] = cover;
      }
      final lyrics = result['lyrics'];
      if (lyrics is Map && options['includeLyrics'] == true) {
        item['lyrics'] = lyrics;
      }
    }
    return item;
  }

  Map<String, Object?> _renderGroups(
    Map<String, Object?> result,
    String baseUrl,
  ) {
    final groups = result['groups'];
    if (groups is! Map) {
      return {};
    }
    final rendered = <String, Object?>{};
    for (final entry in groups.entries) {
      final list = entry.value;
      if (list is! List) {
        continue;
      }
      rendered['${entry.key}'] = [
        for (final item in list)
          if (item is Map)
            _candidate(_map(item)).toJson(
              baseUrl: baseUrl,
              includeUpstreamUrl: true,
            ),
      ];
    }
    return rendered;
  }

  List<ScrapeCandidate> _allCandidates(Map<String, Object?> result) {
    final groups = result['groups'];
    final candidates = <ScrapeCandidate>[];
    if (groups is! Map) {
      return candidates;
    }
    for (final list in groups.values) {
      if (list is! List) {
        continue;
      }
      for (final item in list) {
        if (item is Map) {
          candidates.add(_candidate(_map(item)));
        }
      }
    }
    return candidates;
  }

  ScrapeCandidate _candidate(Map<String, Object?> item) {
    final raw = RawCandidate.fromJson(_map(item['raw']));
    return ScrapeCandidate(
      raw: raw,
      score: (item['score'] as num?)?.toDouble() ?? 0,
      image: raw.coverUrl == null
          ? null
          : images.lookupForUrl(raw.source, raw.coverUrl!),
    );
  }

  List<Map<String, Object?>> list({
    int limit = 20,
    int offset = 0,
    String? status,
  }) {
    final rows = status == null
        ? _db.select(
            'SELECT * FROM jobs ORDER BY created_at DESC LIMIT ? OFFSET ?',
            [limit, offset],
          )
        : _db.select(
            'SELECT * FROM jobs WHERE status = ? ORDER BY created_at DESC '
            'LIMIT ? OFFSET ?',
            [status, limit, offset],
          );
    return [for (final row in rows) statusJson(_record(row))];
  }

  Map<String, Object?> stats() {
    int count(String status) => _db.select(
      'SELECT COUNT(*) AS count FROM jobs WHERE status = ?',
      [status],
    ).first['count'] as int;
    final since = DateTime.now()
        .subtract(const Duration(hours: 24))
        .millisecondsSinceEpoch;
    final doneLast24h = _db.select(
      'SELECT COUNT(*) AS count FROM jobs WHERE status = ? AND finished_at >= ?',
      [JobStatus.done.name, since],
    ).first['count'] as int;
    return {
      'running': count(JobStatus.running.name),
      'queued': count(JobStatus.queued.name),
      'doneLast24h': doneLast24h,
    };
  }

  void resumeUnfinished() {
    final rows = _db.select(
      "SELECT id, status FROM jobs WHERE status IN ('queued', 'running')",
    );
    for (final row in rows) {
      final id = row['id'] as String;
      if (row['status'] == JobStatus.running.name) {
        _db.execute(
          'UPDATE jobs SET status = ? WHERE id = ?',
          [JobStatus.queued.name, id],
        );
      }
      final pending = _db.select(
        "SELECT COUNT(*) AS count FROM job_items "
        "WHERE job_id = ? AND status = 'pending'",
        [id],
      ).first['count'] as int;
      if (pending == 0) {
        _finalize(id, JobStatus.done);
      } else {
        launch(id);
      }
    }
  }

  Future<void> awaitIdle({String? id}) async {
    final futures = id == null
        ? _running.values.toList()
        : [_running[id]].whereType<Future<void>>().toList();
    await Future.wait(futures);
  }

  void close() {
    _db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  String _newId() {
    final random = _random.nextInt(0x7fffffff).toRadixString(16).padLeft(7, '0');
    final time = DateTime.now().millisecondsSinceEpoch.toRadixString(16);
    return 'job_$time$random';
  }

  ScrapeKey asKey(String json) =>
      ScrapeKey.fromJson(_map(jsonDecode(json)));

  static Map<String, Object?> _map(Object? value) =>
      value is Map ? value.cast<String, Object?>() : {};

  static List<String> _strings(Object? value) =>
      value is List ? value.map((item) => '$item').toList() : const [];

  static int _int(Object? value, int fallback) =>
      value is num ? value.toInt() : fallback;
}
