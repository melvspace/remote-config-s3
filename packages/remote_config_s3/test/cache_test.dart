@TestOn('vm')
library;

import 'dart:io';

import 'package:remote_config_s3/file_cache.dart';
import 'package:remote_config_s3/remote_config_s3.dart';
import 'package:test/test.dart';

import 'features_test.dart' show sample;

void main() {
  test('persists active bytes and reevaluates for the current user', () async {
    final dir = await Directory.systemTemp.createTemp('config-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = FileConfigCache(File('${dir.path}/active.bin'));
    final config = RemoteConfig();
    expect(await config.restoreFrom(cache), isFalse);
    config.loadBytes(sample());
    config.stageBytes(sample(title: 'Pending'));
    expect(await config.saveTo(cache), isTrue);
    final restored = RemoteConfig(attributes: {'pro': true});
    expect(await restored.restoreFrom(cache), isTrue);
    expect(restored.getString('title'), 'Live');
    restored.setAttributes({});
    expect(restored.getString('title'), 'Hello');
    await cache.file.writeAsString('corrupted');
    await expectLater(restored.restoreFrom(cache), throwsFormatException);
    expect(restored.getString('title'), 'Hello');
  });
}
