import 'package:remote_config_s3/remote_config_s3.dart';

final class ConfigValues {
  const ConfigValues(this._config);

  final RemoteConfig _config;

  ConfigValuesWorkspace get workspace => ConfigValuesWorkspace(_config);

  bool? get offerLive => _config.get<bool>("offer_live");

  Stream<bool?> get watchOfferLive => _config.watch<bool>("offer_live");
}

final class ConfigValuesWorkspace {
  const ConfigValuesWorkspace(this._config);

  final RemoteConfig _config;

  Map<String, Object?>? get hero =>
      _config.get<Map<String, Object?>>("workspace.hero");

  Stream<Map<String, Object?>?> get watchHero =>
      _config.watch<Map<String, Object?>>("workspace.hero");

  List<Object?>? get shortcuts =>
      _config.get<List<Object?>>("workspace.shortcuts");

  Stream<List<Object?>?> get watchShortcuts =>
      _config.watch<List<Object?>>("workspace.shortcuts");
}

final class ConfigAttributesUser {
  const ConfigAttributesUser({
    this.id,
  });

  final String? id;

  Attributes toMap() => {
    "id": ?id,
  };
}

final class ConfigAttributes {
  const ConfigAttributes({
    this.user,
  });

  final ConfigAttributesUser? user;

  Attributes toMap() => {
    "user": ?user?.toMap(),
  };
}
