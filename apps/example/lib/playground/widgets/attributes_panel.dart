import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controller.dart';
import 'panel.dart';

class AttributesPanel extends ConsumerStatefulWidget {
  const AttributesPanel({super.key});

  @override
  ConsumerState<AttributesPanel> createState() => _AttributesPanelState();
}

class _AttributesPanelState extends ConsumerState<AttributesPanel> {
  static const _json = JsonEncoder.withIndent('  ');
  final _editor = TextEditingController(text: _json.convert(profiles['Free']));

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  void _setProfile(String name) {
    _editor.text = _json.convert(profiles[name]);
    ref.read(playgroundProvider.notifier).edit(_editor.text);
  }

  @override
  Widget build(BuildContext context) {
    final error = ref.watch(playgroundProvider.select((s) => s.attributeError));

    return Panel('Attributes', [
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final name in profiles.keys)
            OutlinedButton(
              onPressed: () => _setProfile(name),
              child: Text('$name profile'),
            ),
        ],
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _editor,
        autocorrect: false,
        enableSuggestions: false,
        minLines: 6,
        maxLines: 14,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
        decoration: InputDecoration(
          errorText: error,
          errorMaxLines: 3,
        ),
        onChanged: ref.read(playgroundProvider.notifier).edit,
      ),
    ]);
  }
}
