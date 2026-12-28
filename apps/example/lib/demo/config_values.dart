import 'package:remote_config_s3/remote_config_s3.dart';

final class ConfigValues {
  const ConfigValues(this._config);

  final RemoteConfig _config;

  Map<String, Object?>? get hero => _config.get<Map<String, Object?>>("hero");

  Stream<Map<String, Object?>?> get watchHero =>
      _config.watch<Map<String, Object?>>("hero");

  List<Object?>? get shortcuts => _config.get<List<Object?>>("shortcuts");

  Stream<List<Object?>?> get watchShortcuts =>
      _config.watch<List<Object?>>("shortcuts");

  bool? get offerLive => _config.get<bool>("offer_live");

  Stream<bool?> get watchOfferLive => _config.watch<bool>("offer_live");
}
