import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:remote_config_s3/remote_config_s3.dart';
import 'package:shared_preferences/shared_preferences.dart';

const signedAsset = 'config/showcase.bin';

final cacheProvider = Provider<ConfigCache>((ref) => _PreferencesCache());

class _PreferencesCache implements ConfigCache {
  static const _key = 'signed-workspace-demo-v2';
  late final _storage = SharedPreferencesAsync();

  @override
  Future<Uint8List?> read() async {
    final encoded = await _storage.getString(_key);

    return encoded == null ? null : base64Decode(encoded);
  }

  @override
  Future<void> write(Uint8List bytes) =>
      _storage.setString(_key, base64Encode(bytes));
}

final signedConfigProvider = FutureProvider((ref) async {
  final key = await rootBundle.loadString('config/showcase.pub', cache: false);
  final config = RemoteConfig(publicKey: base64Decode(key.trim()));
  ref.onDispose(config.dispose);

  return config;
});

Future<void> loadSample(RemoteConfig config, {bool tamper = false}) async {
  await config.fetchAndActivate(
    source: ConfigSource.loader(() async {
      final data = await rootBundle.load(signedAsset);

      if (!tamper) return data;

      final copy = Uint8List.fromList(Uint8List.sublistView(data));
      copy.last ^= 1;

      return copy;
    }),
  );
}

final offerProvider = Provider((ref) {
  final config = RemoteConfig();
  ref.onDispose(config.dispose);

  return config;
});

void startOffer(RemoteConfig config) {
  final end = clock.now().toUtc().add(const Duration(seconds: 10));
  final bytes = compileConfig(
    schema: {
      'parameters': {
        'offer_live': {'type': 'bool', 'default': false},
      },
    },
    environment: {
      'conditions': {
        'open': {'before': end.toIso8601String()},
      },
      'values': {
        'offer_live': {
          'overrides': [
            {'when': 'open', 'value': true},
          ],
        },
      },
    },
  );
  config.loadBytes(bytes);
}
