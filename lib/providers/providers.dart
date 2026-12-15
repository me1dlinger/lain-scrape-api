import '../app_config.dart';
import '../model/lyrics.dart';
import '../model/scrape_candidate.dart';
import '../service/cache_store.dart';
import '../service/metrics.dart';
import '../service/source_runtime.dart';
import '../service/upstream_client.dart';
import 'netease_provider.dart';
import 'provider_base.dart';
import 'qq_provider.dart';

/// Builds one provider per configured source. Construction performs no I/O;
/// disabled sources are still registered so the admin surface can report
/// them, and their requests fail with `upstream_error` when called.
Map<String, ScrapeProvider> buildProviders(
  AppConfig config, {
  required CacheStore cache,
  required Metrics metrics,
  UpstreamClient Function(String source)? clientFor,
}) {
  final runtimes = <String, SourceRuntime>{
    for (final source in config.sources.values)
      source.id: SourceRuntime(config: source, metrics: metrics),
  };
  final providers = <String, ScrapeProvider>{};
  for (final id in config.sources.keys) {
    final source = config.sources[id]!;
    final runtime = runtimes[id]!;
    final client =
        clientFor?.call(id) ??
        HttpUpstreamClient(proxy: source.proxy);
    providers[id] = switch (id) {
      'netease' => NetEaseProvider(
        client: client,
        cache: cache,
        runtime: runtime,
        cacheConfig: config.cache,
      ),
      'qq' => QqProvider(
        client: client,
        cache: cache,
        runtime: runtime,
        cacheConfig: config.cache,
      ),
      _ => _UnknownProvider(
        client: client,
        cache: cache,
        runtime: runtime,
        cacheConfig: config.cache,
      ),
    };
  }
  return providers;
}

/// Placeholder for a source named in config that this build does not ship.
/// It reports itself as an upstream error instead of pretending to work.
class _UnknownProvider extends ScrapeProvider {
  _UnknownProvider({
    required super.client,
    required super.cache,
    required super.runtime,
    required super.cacheConfig,
  });

  @override
  Future<List<RawCandidate>> fetchSearch(
    String keyword, {
    required bool interactive,
  }) async => throw StateError('source ${runtime.id} is not implemented');

  @override
  Future<RawCandidate?> fetchDetail(
    String sourceId, {
    required bool interactive,
  }) async => throw StateError('source ${runtime.id} is not implemented');

  @override
  Future<LyricsPayload?> fetchLyrics(
    String sourceId, {
    required bool interactive,
  }) async => throw StateError('source ${runtime.id} is not implemented');
}
