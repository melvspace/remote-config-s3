import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'conditions.dart';
import 'config.dart';
import 'source.dart';
import 'transport.dart';

final class RemoteConfig {
  RemoteConfig({
    this.url,
    Attributes defaults = const {},
    Attributes attributes = const {},
    this.maxDownloadBytes = 8 * 1024 * 1024,
    this.timeout = const Duration(seconds: 15),
    http.Client? client,
  }) : _client = client,
       _defaults = Map.unmodifiable(defaults),
       _attributes = _copyAttributes(attributes);

  final Uri? url;
  final Duration timeout;
  final int maxDownloadBytes;
  final http.Client? _client;
  final Attributes _defaults;
  Attributes _attributes;
  Attributes _values = const {};
  ConfigSnapshot? _active;
  ConfigSnapshot? _pending;
  ({ConfigSource source, Future<bool> result})? _inFlight;
  int _pendingActivations = 0;
  Uri? _etagUrl;
  String? _etag;

  bool get hasPendingChanges => _pending != null;

  Attributes get values => Map.unmodifiable({..._defaults, ..._values});

  Attributes? get pendingValues {
    final snapshot = _pending;

    if (snapshot == null) return null;

    return Map.unmodifiable({..._defaults, ...snapshot.evaluate(_attributes)});
  }

  void setAttributes(Attributes attributes) {
    _attributes = _copyAttributes(attributes);
    _values = _active?.evaluate(_attributes) ?? const {};
  }

  T? get<T extends Object>(String key) {
    final value = _values[key];

    if (value is T) {
      final type = _active?.typeOf(key);
      final wrongNumberType =
          type == 'int' && T == double || type == 'double' && T == int;

      if (!wrongNumberType) return value;
    }

    final fallback = _defaults[key];

    return fallback is T ? fallback : null;
  }

  bool getBool(String key) => get<bool>(key) ?? false;
  int getInt(String key) => get<int>(key) ?? 0;
  double getDouble(String key) => get<double>(key) ?? 0.0;
  String getString(String key) => get<String>(key) ?? '';

  Future<bool> fetch({ConfigSource? source}) {
    final target = source ?? (url == null ? null : ConfigSource.url(url!));

    if (target == null) {
      return Future.error(ArgumentError('Provide a source or a default URL'));
    }

    final current = _inFlight;

    if (current != null) {
      final previous = current.source;

      if (previous == target ||
          previous is UrlSource &&
              target is UrlSource &&
              previous.uri == target.uri) {
        return current.result;
      }

      return Future.error(StateError('Another source is being fetched'));
    }

    final result = Future.microtask(
      () => _fetch(target),
    ).whenComplete(() => _inFlight = null);
    _inFlight = (source: target, result: result);

    return result;
  }

  Future<bool> _fetch(ConfigSource source) async {
    switch (source) {
      case LoaderSource(:final read):
        final data = await Future.sync(read).timeout(timeout);
        _stage(Uint8List.sublistView(data));

        return true;
      case UrlSource(:final uri):
        return _fetchUrl(uri);
    }
  }

  Future<bool> _fetchUrl(Uri uri) async {
    final client = _client ?? http.Client();

    try {
      final result = await download(
        client,
        uri,
        uri == _etagUrl ? _etag : null,
        maxBytes: maxDownloadBytes,
        timeout: timeout,
      );

      if (result == null) return false;

      _stage(
        result.body,
        uri: uri,
        etag: result.etag,
      );

      return true;
    } finally {
      if (_client == null) client.close();
    }
  }

  bool activate() {
    final snapshot = _pending;

    if (snapshot == null) return false;

    _values = snapshot.evaluate(_attributes);
    _active = snapshot;
    _pending = null;

    return true;
  }

  Future<bool> fetchAndActivate({ConfigSource? source}) async {
    _pendingActivations++;

    try {
      await fetch(source: source);

      return activate();
    } finally {
      _pendingActivations--;
    }
  }

  void stageBytes(Uint8List bytes) {
    if (_inFlight != null || _pendingActivations > 0) {
      throw StateError('Cannot stage bytes during a fetch');
    }

    _stage(bytes);
  }

  void _stage(Uint8List bytes, {Uri? uri, String? etag}) {
    _pending = ConfigSnapshot.decode(bytes);
    _etagUrl = uri;
    _etag = etag;
  }

  void loadBytes(Uint8List bytes) {
    stageBytes(bytes);
    activate();
  }
}

Attributes _copyAttributes(Attributes attributes) {
  Object? copy(Object? value) => switch (value) {
    Map map => map.map((key, child) => MapEntry(key, copy(child))),
    List list => list.map(copy).toList(growable: false),
    _ => value,
  };

  return attributes.map((key, value) => MapEntry(key, copy(value)!));
}
