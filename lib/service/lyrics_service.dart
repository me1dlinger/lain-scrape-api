import 'dart:convert';
import 'dart:math';

import '../model/api_error.dart';
import '../model/lyrics.dart';
import '../model/scrape_candidate.dart';
import '../providers/provider_base.dart';
import 'image_store.dart';
import 'metrics.dart';

/// Resolve and lyrics lookups share the provider set and the image store.
class LyricsService {
  LyricsService({
    required this.providers,
    required this.images,
    required this.metrics,
    this.concurrency = 4,
  });

  final Map<String, ScrapeProvider> providers;
  final ImageStore images;
  final Metrics metrics;
  final int concurrency;

  Future<LyricsPayload?> lyrics(
    String source,
    String sourceId, {
    bool inline = true,
    bool refresh = false,
    bool interactive = true,
  }) async {
    final provider = providers[source];
    if (provider == null || !provider.config.enabled) {
      throw ApiFailure.notFound('unknown or disabled source: $source');
    }
    metrics.lyricRequests++;
    final payload = await provider.lyrics(
      sourceId,
      interactive: interactive,
      refresh: refresh,
    );
    if (payload == null || payload.isEmpty) {
      // Empty lyrics are a normal outcome, not a lookup error.
      return null;
    }
    return payload;
  }

  Future<List<Map<String, Object?>>> batchLyrics(
    List<({String source, String sourceId})> items, {
    bool inline = true,
    bool refresh = false,
  }) async {
    final results = List<Map<String, Object?>?>.filled(items.length, null);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= items.length) {
          return;
        }
        final item = items[index];
        try {
          final payload = await lyrics(
            item.source,
            item.sourceId,
            inline: inline,
            refresh: refresh,
            interactive: false,
          );
          results[index] = {
            'source': item.source,
            'sourceId': item.sourceId,
            'lyrics': payload?.toJson(inline: inline),
            'hasLyrics': payload != null,
          };
        } on ApiFailure catch (failure) {
          results[index] = {
            'source': item.source,
            'sourceId': item.sourceId,
            'error': failure.toSourceJson(),
          };
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < min(concurrency, items.length); i++) worker(),
    ]);
    return results.whereType<Map<String, Object?>>().toList();
  }

  Future<Map<String, Object?>> resolve(
    Map<String, Object?> item, {
    bool refresh = false,
  }) async {
    final source = '${item['source'] ?? ''}';
    final sourceId = '${item['sourceId'] ?? ''}';
    final provider = providers[source];
    if (provider == null || !provider.config.enabled) {
      return {
        'source': source,
        'sourceId': sourceId,
        'error': ApiFailure.notFound(
          'unknown or disabled source: $source',
        ).toSourceJson(),
      };
    }
    final want = item['want'];
    final wants = want is List
        ? want.map((value) => '$value').toSet()
        : {'cover', 'lyrics'};
    final result = <String, Object?>{'source': source, 'sourceId': sourceId};
    if (sourceId.isEmpty) {
      result['error'] = ApiFailure.notFound(
        'sourceId is required',
      ).toSourceJson();
      return result;
    }
    RawCandidate? detail;
    if (wants.contains('cover') || wants.contains('lyrics')) {
      try {
        detail = await provider.detail(
          sourceId,
          interactive: true,
          refresh: refresh,
        );
      } on ApiFailure catch (failure) {
        if (wants.contains('cover')) {
          result['cover'] = {'error': failure.toSourceJson()};
        }
        if (wants.contains('lyrics')) {
          result['lyrics'] = {'error': failure.toSourceJson()};
        }
        return result;
      }
    }
    if (wants.contains('cover')) {
      result['cover'] = await _cover(provider, detail, item, refresh);
    }
    if (wants.contains('lyrics')) {
      final lyricsPart = await _lyricsPart(provider, sourceId);
      result['lyrics'] = lyricsPart;
      result['hasLyrics'] =
          lyricsPart != null && !lyricsPart.containsKey('error');
    }
    return result;
  }

  Future<Map<String, Object?>> _cover(
    ScrapeProvider provider,
    RawCandidate? detail,
    Map<String, Object?> item,
    bool refresh,
  ) async {
    final cover = item['cover'];
    final size = cover is Map ? '${cover['size'] ?? '300'}' : '300';
    final inline = cover is Map && cover['inline'] == true;
    final url = detail?.coverUrl;
    if (url == null || url.isEmpty) {
      return {
        'error': ApiFailure.invalidImage(
          provider.id,
          'candidate has no cover',
        ).toSourceJson(),
      };
    }
    try {
      metrics.imageRequests++;
      final meta = await images.resolve(
        source: provider.id,
        url: url,
        client: provider.client,
        runtime: provider.runtime,
        timeout: provider.timeout,
      );
      final bytes = images.read(meta.imageId, size);
      final payload = <String, Object?>{
        'imageId': meta.imageId,
        'url': '/api/v1/images/${meta.imageId}?size=$size',
        'size': size,
        'mime': meta.mime,
        'cached': meta.cached,
        'width': meta.width,
        'height': meta.height,
      };
      if (inline && bytes != null) {
        payload['bytesBase64'] = base64Encode(bytes);
      }
      return payload;
    } on ApiFailure catch (failure) {
      return {'error': failure.toSourceJson()};
    }
  }

  Future<Map<String, Object?>?> _lyricsPart(
    ScrapeProvider provider,
    String sourceId,
  ) async {
    try {
      final payload = await lyrics(
        provider.id,
        sourceId,
        interactive: true,
      );
      if (payload == null) {
        return null;
      }
      return {'format': payload.format, 'text': payload.text, 'cached': false};
    } on ApiFailure catch (failure) {
      return {'error': failure.toSourceJson()};
    }
  }
}
