import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_config_example/playground/config_source.dart';
import 'package:remote_config_example/playground/controller.dart';
import 'package:remote_config_s3/remote_config_s3.dart';

void main() {
  test(
    'fetches a binary over HTTP and keeps active values on failure',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (request.uri.path == '/demo.bin') {
          request.response.add(File(demoAsset).readAsBytesSync());
        } else {
          request.response.statusCode = 404;
        }

        await request.response.close();
      });

      final container = ProviderContainer.test();
      final controller = container.read(playgroundProvider.notifier);
      final base = 'http://127.0.0.1:${server.port}';
      controller.select(SourceKind.url);
      await controller.fetch('$base/demo.bin');
      expect(container.read(playgroundProvider).active, isNull);
      expect(
        container.read(playgroundProvider).staged?.values['export_limit'],
        10,
      );
      controller.activate();
      await controller.fetch('$base/missing');
      final state = container.read(playgroundProvider);
      expect(state.error, contains('404'));
      expect(state.active?.values['export_limit'], 10);
      expect(state.staged, isNull);
    },
  );

  test('stages with latest attributes and retains preview on cancel', () async {
    final picked = Completer<Selection?>();
    var calls = 0;
    final container = ProviderContainer.test(
      overrides: [
        selectionProvider.overrideWithValue((source, address) async {
          expect(source, SourceKind.file);

          return calls++ == 0 ? picked.future : null;
        }),
      ],
    );
    final controller = container.read(playgroundProvider.notifier);
    controller.select(SourceKind.file);
    final loading = controller.fetch('');
    controller.edit('{"user":{"plan":"pro"}}');
    expect(container.read(playgroundProvider).busy, isTrue);
    picked.complete((
      name: 'demo.bin',
      source: ConfigSource.loader(File(demoAsset).readAsBytes),
    ));
    await loading;
    await controller.fetch('');
    expect(
      container.read(playgroundProvider).staged?.values['export_limit'],
      100,
    );

    controller.edit('{');
    controller.activate();
    expect(container.read(playgroundProvider).active, isNull);
    controller.edit('{}');
    controller.activate();
    expect(
      container.read(playgroundProvider).active?.values['export_limit'],
      10,
    );
  });
}
