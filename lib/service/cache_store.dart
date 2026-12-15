import 'dart:async';
import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

/// A decoded cache row.
class CacheEntry {
  const CacheEntry({
    required this.value,
    required this.createdAt,
    required this.expiresAt,
  });

  final String value;
  final int createdAt;
  final int expiresAt;

  int get ageMs => DateTime.now().millisecondsSinceEpoch - createdAt;

  bool get expired => DateTime.now().millisecondsSinceEpoch >= expiresAt;

  DateTime get expiresAtDate =>
      DateTime.fromMillisecondsSinceEpoch(expiresAt);
}

/// TTL cache backed by SQLite, so search/detail/lyrics entries survive restarts.
///
/// Values are JSON strings. Reads are single-flight: concurrent misses for the
/// same key share one loader call.
class CacheStore {
  CacheStore(this._db, {int Function()? now})
    : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS cache_entries (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        expires_at INTEGER NOT NULL
      )
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS cache_expiry ON cache_entries(expires_at)',
    );
    _startedAt = _now();
  }

  final Database _db;
  final int Function() _now;
  final Map<String, Future<Object?>> _inFlight = {};
  late final int _startedAt;

  CacheEntry? lookup(String key) {
    final rows = _db.select(
      'SELECT value, created_at, expires_at FROM cache_entries WHERE key = ?',
      [key],
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.first;
    final entry = CacheEntry(
      value: row['value'] as String,
      createdAt: row['created_at'] as int,
      expiresAt: row['expires_at'] as int,
    );
    if (_now() >= entry.expiresAt) {
      _db.execute('DELETE FROM cache_entries WHERE key = ?', [key]);
      return null;
    }
    return entry;
  }

  /// Decodes a raw value previously stored (or returned by [lookup]).
  Object? decode(String value) => jsonDecode(value);

  Object? lookupJson(String key) {
    final entry = lookup(key);
    if (entry == null) {
      return null;
    }
    return jsonDecode(entry.value);
  }

  CacheEntry putJson(
    String key,
    Object? value, {
    required Duration ttl,
  }) {
    final now = _now();
    final createdAt = now;
    final expiresAt = now + ttl.inMilliseconds;
    _db.execute(
      'INSERT OR REPLACE INTO cache_entries(key, value, created_at, expires_at) '
      'VALUES(?, ?, ?, ?)',
      [key, jsonEncode(value), createdAt, expiresAt],
    );
    return CacheEntry(
      value: jsonEncode(value),
      createdAt: createdAt,
      expiresAt: expiresAt,
    );
  }

  Future<T> singleFlight<T>(String key, Future<T> Function() task) {
    final existing = _inFlight[key];
    if (existing != null) {
      return existing.then((value) => value as T);
    }
    final future = task();
    _inFlight[key] = future;
    return future.whenComplete(() => _inFlight.remove(key));
  }

  void remove(String key) {
    _db.execute('DELETE FROM cache_entries WHERE key = ?', [key]);
  }

  void purgeExpired() {
    _db.execute('DELETE FROM cache_entries WHERE expires_at <= ?', [_now()]);
  }

  Map<String, Object?> stats() {
    final rows = _db.select(
      'SELECT '
      "(SELECT COUNT(*) FROM cache_entries WHERE key LIKE 'search:%') AS searches, "
      "(SELECT COUNT(*) FROM cache_entries WHERE key LIKE 'lyrics:%') AS lyrics, "
      '(SELECT COUNT(*) FROM cache_entries) AS total',
    );
    final row = rows.first;
    return {
      'searchEntries': row['searches'] as int,
      'imageEntries': _db.select(
        'SELECT COUNT(*) AS count FROM images',
      ).first['count'] as int,
      'lyricsEntries': row['lyrics'] as int,
      'cacheEntries': row['total'] as int,
      'bytes': imageBytes(),
      'startedAt': _startedAt,
    };
  }

  int imageBytes() {
    final rows = _db.select(
      'SELECT COALESCE(SUM(orig_bytes), 0) AS bytes FROM images',
    );
    return rows.first['bytes'] as int;
  }

  void close() => _db.dispose();
}
