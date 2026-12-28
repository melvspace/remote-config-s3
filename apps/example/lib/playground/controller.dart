import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:remote_config_s3/remote_config_s3.dart';

import 'config_source.dart';

const profiles = {
  'Free': {
    'user': {'plan': 'free'},
    'version': '1.8.0',
    'country': 'US',
    'userId': 'user-42',
  },
  'Pro': {
    'user': {'plan': 'pro'},
    'version': '2.1.0',
    'country': 'DE',
    'userId': 'user-42',
  },
};

typedef Preview = ({String name, Attributes values});
typedef PlaygroundState = ({
  SourceKind source,
  Preview? active,
  Preview? staged,
  bool busy,
  String? error,
  String? attributeError,
});

final selectionProvider = Provider((ref) => selectSource);
final playgroundProvider =
    NotifierProvider<PlaygroundController, PlaygroundState>(
      PlaygroundController.new,
    );

class PlaygroundController extends Notifier<PlaygroundState> {
  final _config = RemoteConfig(attributes: profiles['Free']!);
  String? _activeName;
  String? _stagedName;

  @override
  PlaygroundState build() {
    final subscription = _config.changes.listen((_) {
      if (!ref.mounted) return;

      _publish(
        busy: state.busy,
        error: state.error,
        attributeError: state.attributeError,
      );
    });
    ref.onDispose(subscription.cancel);
    ref.onDispose(_config.dispose);

    return (
      source: SourceKind.asset,
      active: null,
      staged: null,
      busy: false,
      error: null,
      attributeError: null,
    );
  }

  void select(SourceKind source) {
    if (state.busy) return;

    state = (
      source: source,
      active: state.active,
      staged: state.staged,
      busy: false,
      error: null,
      attributeError: state.attributeError,
    );
  }

  void edit(String text) {
    String? error;

    try {
      final data = jsonDecode(text);

      if (data is! Map<String, dynamic> || data.containsValue(null)) {
        throw const FormatException();
      }

      _config.setAttributes(Attributes.from(data));
    } on FormatException {
      error = 'Enter a JSON object without top-level null values.';
    }

    _publish(
      busy: state.busy,
      error: state.error,
      attributeError: error,
    );
  }

  Future<void> fetch(String address) async {
    if (state.busy) return;

    _publish(busy: true, attributeError: state.attributeError);

    try {
      final selection = await ref.read(selectionProvider)(
        state.source,
        address,
      );

      if (!ref.mounted) return;

      if (selection != null) {
        await _config.fetch(source: selection.source);

        if (!ref.mounted) return;

        if (_config.hasPendingChanges) _stagedName = selection.name;
      }

      _publish(attributeError: state.attributeError);
    } catch (error) {
      if (!ref.mounted) return;

      _publish(error: error.toString(), attributeError: state.attributeError);
    }
  }

  void activate() {
    if (state.busy || state.attributeError != null) return;

    if (!_config.activate()) return;

    _activeName = _stagedName;
    _stagedName = null;
    _publish();
  }

  void _publish({bool busy = false, String? error, String? attributeError}) {
    final active = _activeName;
    final staged = _stagedName;

    state = (
      source: state.source,
      active: active == null ? null : (name: active, values: _config.values),
      staged: staged == null
          ? null
          : (name: staged, values: _config.pendingValues!),
      busy: busy,
      error: error,
      attributeError: attributeError,
    );
  }
}
