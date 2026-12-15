import 'dart:async';
import 'dart:io';

import 'package:lain_scrape_api/app.dart';
import 'package:lain_scrape_api/app_config.dart';
import 'package:lain_scrape_api/shared/service_info.dart';

Future<void> main(List<String> arguments) async {
  final config = AppConfig.load();
  final app = await App.boot(config);
  final server = await app.serve(port: config.port);
  stdout.writeln(
    '[lain-scrape-api] v$serviceVersion listening on '
    'http://${server.address.host}:${server.port} '
    '(data ${config.dataDir}, key ${config.apiKey == defaultApiKey ? 'default' : 'custom'})',
  );

  var stopping = false;
  Future<void> stop(ProcessSignal signal) async {
    if (stopping) {
      return;
    }
    stopping = true;
    stdout.writeln('[lain-scrape-api] ${signal.name}, shutting down');
    await server.close(force: false).timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        server.close(force: true);
      },
    );
    await app.close();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(stop);
  ProcessSignal.sigterm.watch().listen(stop);
}
