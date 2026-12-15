import 'dart:ffi';
import 'dart:io';

import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart';

/// SQLite-backed API request log.
///
/// Only `/api/*` requests are recorded, and the admin log endpoint itself is
/// excluded to avoid feedback loops. Writes are synchronous and serialized by
/// shelf's single event loop; the database uses WAL mode.
class RequestLogStore {
  RequestLogStore({required this.file, this.retentionDays = 30});

  final File file;
  final int retentionDays;

  Database? _db;
  bool _attempted = false;
  int _inserts = 0;
  String? error;

  bool get enabled => _db != null;

  Future<void> open() async {
    if (_attempted) {
      return;
    }
    _attempted = true;
    try {
      await file.parent.create(recursive: true);
      _configureLinuxLoader();
      final db = sqlite3.open(file.path);
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = NORMAL');
      db.execute('PRAGMA busy_timeout = 3000');
      db.execute('''
        CREATE TABLE IF NOT EXISTS request_logs (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          created_at TEXT NOT NULL,
          method TEXT NOT NULL,
          path TEXT NOT NULL,
          query TEXT NOT NULL DEFAULT '',
          ip TEXT NOT NULL,
          status INTEGER NOT NULL,
          ok INTEGER NOT NULL,
          duration_ms INTEGER NOT NULL,
          user_agent TEXT NOT NULL DEFAULT ''
        )
      ''');
      db.execute(
        'CREATE INDEX IF NOT EXISTS request_logs_created '
        'ON request_logs(created_at)',
      );
      db.execute(
        'CREATE INDEX IF NOT EXISTS request_logs_status '
        'ON request_logs(status)',
      );
      db.execute(
        'CREATE INDEX IF NOT EXISTS request_logs_ip ON request_logs(ip)',
      );
      _db = db;
      _prune();
    } catch (e) {
      error = '$e';
      _db = null;
      stderr.writeln('[lain-scrape-api] request log disabled: $e');
    }
  }

  void record({
    required DateTime at,
    required String method,
    required String path,
    required String query,
    required String ip,
    required int status,
    required int durationMs,
    String userAgent = '',
  }) {
    final db = _db;
    if (db == null) {
      return;
    }
    try {
      db.execute(
        'INSERT INTO request_logs '
        '(created_at, method, path, query, ip, status, ok, duration_ms, user_agent) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          at.toUtc().toIso8601String(),
          _cut(method, 16),
          _cut(path, 500),
          _cut(query, 500),
          _cut(ip, 100),
          status,
          status >= 200 && status < 400 ? 1 : 0,
          durationMs,
          _cut(userAgent, 300),
        ],
      );
      _inserts++;
      if (_inserts % 200 == 0) {
        _prune();
      }
    } catch (e) {
      stderr.writeln('[lain-scrape-api] request log write failed: $e');
    }
  }

  Map<String, Object?> query({
    int limit = 50,
    int offset = 0,
    String? q,
    String? status,
    String? method,
    bool? ok,
    DateTime? since,
  }) {
    final db = _db;
    final effectiveLimit = limit.clamp(1, 200);
    final effectiveOffset = offset < 0 ? 0 : offset;
    if (db == null) {
      return {
        'enabled': false,
        'items': const [],
        'total': 0,
        'limit': effectiveLimit,
        'offset': effectiveOffset,
        'summary': {
          'total': 0,
          'success': 0,
          'failed': 0,
          'successRate': 0.0,
          'avgDurationMs': 0.0,
          'maxDurationMs': 0,
        },
      };
    }

    final where = <String>[];
    final args = <Object?>[];
    final needle = q?.trim();
    if (needle != null && needle.isNotEmpty) {
      where.add('(path LIKE ? OR ip LIKE ? OR query LIKE ?)');
      args.addAll(['%$needle%', '%$needle%', '%$needle%']);
    }
    final statusValue = status?.trim();
    if (statusValue != null && statusValue.isNotEmpty) {
      final range = RegExp(r'^([1-5])xx$').firstMatch(statusValue);
      if (range != null) {
        final base = int.parse(range.group(1)!) * 100;
        where.add('status >= ? AND status < ?');
        args.addAll([base, base + 100]);
      } else {
        final exact = int.tryParse(statusValue);
        if (exact != null) {
          where.add('status = ?');
          args.add(exact);
        }
      }
    }
    final methodValue = method?.trim().toUpperCase();
    if (methodValue != null && methodValue.isNotEmpty) {
      where.add('method = ?');
      args.add(methodValue);
    }
    if (ok != null) {
      where.add('ok = ?');
      args.add(ok ? 1 : 0);
    }
    if (since != null) {
      where.add('created_at >= ?');
      args.add(since.toUtc().toIso8601String());
    }
    final clause = where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}';
    final countRow = db
        .select('SELECT COUNT(*) AS total FROM request_logs$clause', args)
        .first;
    final total = (countRow['total'] as int?) ?? 0;
    final summaryRow = db
        .select(
          'SELECT COUNT(*) AS total, '
          'COALESCE(SUM(ok), 0) AS success, '
          'COALESCE(AVG(duration_ms), 0) AS avg, '
          'COALESCE(MAX(duration_ms), 0) AS max '
          'FROM request_logs$clause',
          args,
        )
        .first;
    final success = (summaryRow['success'] as int?) ?? 0;
    final avg = (summaryRow['avg'] as num?)?.toDouble() ?? 0;
    final max = (summaryRow['max'] as int?) ?? 0;
    final rows = db.select(
      'SELECT * FROM request_logs$clause ORDER BY id DESC LIMIT ? OFFSET ?',
      [...args, effectiveLimit, effectiveOffset],
    );
    return {
      'enabled': true,
      'items': [
        for (final row in rows)
          {
            'id': row['id'],
            'createdAt': row['created_at'],
            'method': row['method'],
            'path': row['path'],
            'query': row['query'],
            'ip': row['ip'],
            'status': row['status'],
            'ok': row['ok'] == 1,
            'durationMs': row['duration_ms'],
            'userAgent': row['user_agent'],
          },
      ],
      'total': total,
      'limit': effectiveLimit,
      'offset': effectiveOffset,
      'summary': {
        'total': total,
        'success': success,
        'failed': total - success,
        'successRate': total == 0
            ? 0.0
            : double.parse((success * 100 / total).toStringAsFixed(1)),
        'avgDurationMs': double.parse(avg.toStringAsFixed(1)),
        'maxDurationMs': max,
      },
    };
  }

  void close() {
    final db = _db;
    _db = null;
    db?.dispose();
  }

  void _prune() {
    final db = _db;
    if (db == null || retentionDays <= 0) {
      return;
    }
    final cutoff = DateTime.now()
        .toUtc()
        .subtract(Duration(days: retentionDays))
        .toIso8601String();
    try {
      db.execute('DELETE FROM request_logs WHERE created_at < ?', [cutoff]);
    } catch (e) {
      stderr.writeln('[lain-scrape-api] request log prune failed: $e');
    }
  }

  static String _cut(String value, int max) =>
      value.length <= max ? value : value.substring(0, max);

  static bool _loaderConfigured = false;

  /// The Debian runtime ships `libsqlite3.so.0`, while the package looks for
  /// `libsqlite3.so` by default. Try both so the container does not need the
  /// `-dev` package.
  static void _configureLinuxLoader() {
    if (_loaderConfigured || !Platform.isLinux) {
      return;
    }
    _loaderConfigured = true;
    sqlite_open.open.overrideFor(sqlite_open.OperatingSystem.linux, () {
      try {
        return DynamicLibrary.open('libsqlite3.so');
      } catch (_) {
        return DynamicLibrary.open('libsqlite3.so.0');
      }
    });
  }
}
