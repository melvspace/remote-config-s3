import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:http/http.dart' as http;

import 'cache.dart';
import 'conditions.dart';
import 'config.dart';
import 'source.dart';
import 'transport.dart';

typedef _Update = ({ConfigSnapshot? config, Attributes values});

final class RemoteConfig {
  RemoteConfig({
    this.url,
    Uint8List? publicKey,
    Attributes defaults = const {},
    Attributes attributes = const {},
    this.maxDownloadBytes = 8 * 1024 * 1024,
    this.timeout = const Duration(seconds: 15),
    http.Client? client,
  }) : _client = client,
       _publicKey = publicKey == null ? null : Uint8List.fromList(publicKey),
       _defaults = Map.unmodifiable(defaults),
       _attributes = _copyAttributes(attributes);

  final Uint8List? _publicKey;
  final _updates = StreamController<_Update>.broadcast();
  Timer? _timer;
  Uint8List? _activeBytes;
  Uint8List? _pendingBytes;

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
    _resolve();
  }

  String? variant(String experiment) =>
      _active?.variant(experiment, _attributes);

  void _resolve() {
    _timer?.cancel();
    final now = clock.now();
    _values = _active?.evaluate(_attributes, now) ?? const {};

    if (_updates.isClosed) return;

    _updates.add((config: _active, values: _values));
    final next = _active?.nextBoundary(now);

    if (next != null) {
      final delay = next.difference(now).inMilliseconds.clamp(1, 2147483647);
      _timer = Timer(Duration(milliseconds: delay), _resolve);
    }
  }

  Stream<Attributes> get changes => _updates.stream
      .map(
        (event) =>
            Map<String, Object>.unmodifiable({..._defaults, ...event.values}),
      )
      .distinct(const DeepCollectionEquality().equals);

  Stream<T?> watch<T extends Object>(String key) => Stream<T?>.multi((sink) {
    sink.add(get<T>(key));
    final subscription = _updates.stream.listen(
      (event) => sink.add(
        _read<T>(
          key,
          event.values,
          event.config,
        ),
      ),
      onDone: sink.close,
    );
    sink.onCancel = subscription.cancel;
  }).distinct(const DeepCollectionEquality().equals);

  void dispose() {
    _timer?.cancel();
    _updates.close();
  }

  T? get<T extends Object>(String key) => _read<T>(
    key,
    _values,
    _active,
  );

  T? _read<T extends Object>(
    String key,
    Attributes values,
    ConfigSnapshot? config,
  ) {
    final value = values[key];

    if (value is T) {
      final type = config?.typeOf(key);
      final wrongNumberType =
          type == 'int' && T == double || type == 'double' && T == int;

      if (!wrongNumberType) return value;
    }

    final fallback = _defaults[key];

    return fallback is T ? fallback : null;
  }

  Map<String, Object?>? getObject(String key) => get<Map<String, Object?>>(key);
  List<Object?>? getArray(String key) => get<List<Object?>>(key);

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

    _active = snapshot;
    _activeBytes = _pendingBytes;
    _pending = null;
    _pendingBytes = null;
    _resolve();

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
    final copy = Uint8List.fromList(bytes);
    _pending = ConfigSnapshot.decode(copy, publicKey: _publicKey);
    _pendingBytes = copy;
    _etagUrl = uri;
    _etag = etag;
  }

  Future<bool> saveTo(ConfigCache cache) async {
    final bytes = _activeBytes;

    if (bytes == null) return false;

    await cache.write(Uint8List.fromList(bytes));

    return true;
  }

  Future<bool> restoreFrom(ConfigCache cache) async {
    final current = _active;
    final bytes = await cache.read();

    if (bytes == null || _active != current || hasPendingChanges) return false;

    loadBytes(bytes);

    return true;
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
