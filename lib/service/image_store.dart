import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../model/api_error.dart';
import '../model/scrape_candidate.dart';
import 'source_runtime.dart';
import 'upstream_client.dart';

/// Where an image id came from, recorded without downloading the image yet.
class ImageSourceRef {
  const ImageSourceRef({required this.source, required this.url});

  final String source;
  final String url;
}

/// Persistent image cache: original bytes plus generated 300/512 variants.
///
/// Validation happens before anything touches the disk: JPEG or PNG magic,
/// at most [maxBytes], and a decodable header. Any failure is reported as
/// `invalid_image` for this image and leaves no partial file behind.
class ImageStore {
  ImageStore({
    required Database db,
    required this.directory,
    this.limitBytes = 2 * 1024 * 1024 * 1024,
    this.maxBytes = 5 * 1024 * 1024,
  }) : _db = db {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS images (
        image_id TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        upstream_url TEXT NOT NULL,
        mime TEXT NOT NULL,
        width INTEGER NOT NULL,
        height INTEGER NOT NULL,
        orig_bytes INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        last_access INTEGER NOT NULL
      )
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS image_sources (
        image_id TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        upstream_url TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
    Directory(directory).createSync(recursive: true);
  }

  final Database _db;
  final String directory;
  final int limitBytes;
  final int maxBytes;
  final Map<String, String> _etags = {};
  final Map<String, Future<StoredImageMeta>> _inFlight = {};

  static const List<int> _pngMagic = [0x89, 0x50, 0x4E, 0x47];

  StoredImageMeta? lookup(String imageId) {
    final rows = _db.select(
      'SELECT * FROM images WHERE image_id = ?',
      [imageId],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _metaFromRow(rows.first);
  }

  StoredImageMeta? lookupByUrl(String source, String url) =>
      lookupForUrl(source, url);

  StoredImageMeta? lookupForUrl(String source, String url) =>
      lookup(imageIdFor(url, source));

  /// Download and store an image, or return the existing entry.
  Future<StoredImageMeta> resolve({
    required String source,
    required String url,
    required UpstreamClient client,
    SourceRuntime? runtime,
    bool interactive = true,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final imageId = imageIdFor(url, source);
    final existing = lookup(imageId);
    if (existing != null) {
      _touch(imageId);
      if (fileExists(imageId)) {
        return existing;
      }
    }
    Future<StoredImageMeta> download() async {
      final response = await client.get(Uri.parse(url), timeout: timeout);
      if (!response.ok) {
        throw ApiFailure.invalidImage(
          source,
          'upstream returned ${response.statusCode}',
        );
      }
      if (response.bodyBytes.length > maxBytes) {
        throw ApiFailure(
          ErrorCode.tooLarge,
          'image exceeds $maxBytes bytes',
          source: source,
        );
      }
      return ingest(source: source, url: url, bytes: response.bodyBytes);
    }

    if (runtime == null) {
      return download();
    }
    return runtime.run(SourceLane.cover, interactive: interactive, body: download);
  }

  /// Records which upstream URL an image id came from without downloading it.
  ///
  /// Search results call this once per candidate. The mapping outlives cache
  /// eviction, so [resolveById] can fetch the image again later.
  void recordSource({required String source, required String url}) {
    if (url.isEmpty) {
      return;
    }
    _db.execute(
      'INSERT INTO image_sources(image_id, source, upstream_url, created_at) '
      'VALUES(?, ?, ?, ?) ON CONFLICT(image_id) DO NOTHING',
      [
        imageIdFor(url, source),
        source,
        url,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
  }

  /// The recorded upstream coordinates for [imageId], or null when unknown.
  ImageSourceRef? lookupSource(String imageId) {
    final rows = _db.select(
      'SELECT source, upstream_url FROM image_sources WHERE image_id = ?',
      [imageId],
    );
    if (rows.isEmpty) {
      return null;
    }
    return ImageSourceRef(
      source: rows.first['source'] as String,
      url: rows.first['upstream_url'] as String,
    );
  }

  /// Resolve [imageId] from its recorded upstream coordinates.
  ///
  /// Concurrent requests for the same id share one download; a failure clears
  /// the slot so a later request may try again.
  Future<StoredImageMeta> resolveById({
    required String imageId,
    required String source,
    required String url,
    required UpstreamClient client,
    SourceRuntime? runtime,
    bool interactive = true,
    Duration timeout = const Duration(seconds: 10),
  }) {
    final existing = lookup(imageId);
    if (existing != null && fileExists(imageId)) {
      _touch(imageId);
      return Future.value(existing);
    }
    final pending = _inFlight[imageId];
    if (pending != null) {
      return pending;
    }
    final future =
        resolve(
          source: source,
          url: url,
          client: client,
          runtime: runtime,
          interactive: interactive,
          timeout: timeout,
        ).whenComplete(() {
          _inFlight.remove(imageId);
        });
    _inFlight[imageId] = future;
    return future;
  }

  StoredImageMeta ingest({
    required String source,
    required String url,
    required Uint8List bytes,
  }) {
    validate(source, bytes);
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw ApiFailure.invalidImage(source, 'image data could not be decoded');
    }
    final mime = _mime(bytes);
    final imageId = imageIdFor(url, source);
    final now = DateTime.now().millisecondsSinceEpoch;
    final relative = p.join(imageId.substring(4, 6), '${imageId}_orig.${_ext(mime)}');
    final target = File(p.join(directory, relative));
    target.parent.createSync(recursive: true);
    target.writeAsBytesSync(bytes, flush: true);
    _db.execute(
      'INSERT OR REPLACE INTO images(image_id, source, upstream_url, mime, width, '
      'height, orig_bytes, created_at, last_access) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [imageId, source, url, mime, decoded.width, decoded.height, bytes.length, now, now],
    );
    recordSource(source: source, url: url);
    _etags.remove(imageId);
    _evictIfNeeded();
    return StoredImageMeta(
      imageId: imageId,
      source: source,
      upstreamUrl: url,
      mime: mime,
      width: decoded.width,
      height: decoded.height,
      bytes: bytes.length,
      cached: true,
    );
  }

  void validate(String source, Uint8List bytes) {
    if (bytes.length > maxBytes) {
      throw ApiFailure(
        ErrorCode.tooLarge,
        'image exceeds $maxBytes bytes',
        source: source,
      );
    }
    final jpeg =
        bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF;
    final png =
        bytes.length >= 8 &&
        _pngMagic.asMap().entries.every(
          (entry) => bytes[entry.key] == entry.value,
        );
    if (!jpeg && !png) {
      throw ApiFailure.invalidImage(source, 'not a JPEG or PNG image');
    }
  }

  /// Returns the bytes for [size], generating the variant on first use.
  Uint8List? read(String imageId, String size) {
    final meta = lookup(imageId);
    if (meta == null) {
      return null;
    }
    final target = _variantFile(imageId, size, meta.mime);
    if (target.existsSync()) {
      _touch(imageId);
      return target.readAsBytesSync();
    }
    if (size == 'orig') {
      final orig = _origFile(imageId, meta.mime);
      if (orig.existsSync()) {
        return orig.readAsBytesSync();
      }
      return null;
    }
    final orig = _origFile(imageId, meta.mime);
    if (!orig.existsSync()) {
      return null;
    }
    final decoded = img.decodeImage(orig.readAsBytesSync());
    if (decoded == null) {
      return null;
    }
    final dimension = int.tryParse(size) ?? 300;
    final resized = img.copyResize(decoded, width: dimension);
    final bytes = meta.mime == 'image/png'
        ? img.encodePng(resized)
        : img.encodeJpg(resized, quality: 88);
    target.parent.createSync(recursive: true);
    target.writeAsBytesSync(bytes, flush: true);
    _touch(imageId);
    return bytes;
  }

  String etag(String imageId, Uint8List bytes) =>
      _etags.putIfAbsent(imageId, () => sha256.convert(bytes).toString());

  bool fileExists(String imageId) {
    final meta = lookup(imageId);
    if (meta == null) {
      return false;
    }
    return _origFile(imageId, meta.mime).existsSync();
  }

  bool sizeSupported(String size) =>
      size == 'orig' || size == '300' || size == '512';

  File _origFile(String imageId, String mime) =>
      File(p.join(directory, imageId.substring(4, 6), '${imageId}_orig.${_ext(mime)}'));

  File _variantFile(String imageId, String size, String mime) => File(
    p.join(directory, imageId.substring(4, 6), '${imageId}_$size.${_ext(mime)}'),
  );

  void _touch(String imageId) {
    _db.execute(
      'UPDATE images SET last_access = ? WHERE image_id = ?',
      [DateTime.now().millisecondsSinceEpoch, imageId],
    );
  }

  void _evictIfNeeded() {
    var total = _db
        .select('SELECT COALESCE(SUM(orig_bytes), 0) AS bytes FROM images')
        .first['bytes'] as int;
    if (total <= limitBytes) {
      return;
    }
    final rows = _db.select(
      'SELECT image_id, mime, orig_bytes FROM images ORDER BY last_access ASC',
    );
    for (final row in rows) {
      if (total <= limitBytes) {
        break;
      }
      final id = row['image_id'] as String;
      final mime = row['mime'] as String;
      for (final size in ['orig', '300', '512']) {
        final file = size == 'orig'
            ? _origFile(id, mime)
            : _variantFile(id, size, mime);
        if (file.existsSync()) {
          file.deleteSync();
        }
      }
      total -= row['orig_bytes'] as int;
      _db.execute('DELETE FROM images WHERE image_id = ?', [id]);
    }
  }

  StoredImageMeta _metaFromRow(Row row) => StoredImageMeta(
    imageId: row['image_id'] as String,
    source: row['source'] as String,
    upstreamUrl: row['upstream_url'] as String,
    mime: row['mime'] as String,
    width: row['width'] as int,
    height: row['height'] as int,
    bytes: row['orig_bytes'] as int,
    cached: true,
  );

  static String _mime(Uint8List bytes) =>
      bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8
      ? 'image/jpeg'
      : 'image/png';

  static String _ext(String mime) => mime == 'image/png' ? 'png' : 'jpg';
}
