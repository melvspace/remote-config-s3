import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config_source.dart';
import '../controller.dart';
import 'panel.dart';

extension on SourceKind {
  String get label => switch (this) {
    SourceKind.asset => 'Asset',
    SourceKind.url => 'URL',
    SourceKind.file => 'File',
  };

  IconData get icon => switch (this) {
    SourceKind.asset => Icons.inventory_2_outlined,
    SourceKind.url => Icons.link,
    SourceKind.file => Icons.folder_open,
  };
}

class SourcePanel extends ConsumerStatefulWidget {
  const SourcePanel({super.key});

  @override
  ConsumerState<SourcePanel> createState() => _SourcePanelState();
}

class _SourcePanelState extends ConsumerState<SourcePanel> {
  final _url = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playgroundProvider);
    final controller = ref.read(playgroundProvider.notifier);

    Future<void> fetch() => controller.fetch(_url.text);

    return Panel('Source', [
      SegmentedButton<SourceKind>(
        segments: [
          for (final source in SourceKind.values)
            ButtonSegment(
              value: source,
              icon: Icon(source.icon, size: 18),
              label: Text(source.label),
            ),
        ],
        showSelectedIcon: false,
        selected: {state.source},
        onSelectionChanged: state.busy
            ? null
            : (selection) => controller.select(selection.single),
      ),
      const SizedBox(height: 16),
      if (state.source == SourceKind.url)
        TextField(
          controller: _url,
          enabled: !state.busy,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'https://…/config.bin',
          ),
          onSubmitted: (_) => fetch(),
        )
      else
        Text(
          state.source == SourceKind.asset
              ? demoAsset
              : 'Choose a compiled .bin file',
        ),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: state.busy ? null : fetch,
        icon: const Icon(Icons.download_outlined, size: 19),
        label: Text(
          state.busy
              ? 'Fetching…'
              : state.source == SourceKind.file
              ? 'Choose file'
              : 'Fetch',
        ),
      ),
      if (state.error != null) ...[
        const SizedBox(height: 10),
        Text(
          state.error!,
          style: TextStyle(
            color: Colors.red.shade800,
          ),
        ),
      ],
    ]);
  }
}
