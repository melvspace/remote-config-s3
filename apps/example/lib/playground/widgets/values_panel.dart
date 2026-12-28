import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controller.dart';
import 'panel.dart';

class ValuesPanel extends ConsumerWidget {
  const ValuesPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playgroundProvider);
    final active = state.active;
    final staged = state.staged;
    final current = active?.values ?? const {};
    final pending = staged?.values ?? const {};
    final onActivate =
        staged == null || state.busy || state.attributeError != null
        ? null
        : ref.read(playgroundProvider.notifier).activate;
    final keys = {...current.keys, ...pending.keys}.toList()..sort();

    return Panel('Resolved values', [
      _source('Active', active),
      _source('Staged', staged),
      const SizedBox(height: 16),
      if (keys.isEmpty)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 12),
          color: const Color(0xfff5f6f8),
          child: Column(
            children: [
              const Icon(
                Icons.data_object,
                size: 36,
                color: Color(0xff677080),
              ),
              const SizedBox(height: 12),
              Text(
                active == null && staged == null
                    ? 'Fetch the sample asset to get started.'
                    : 'No values match these attributes.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        )
      else
        Table(
          columnWidths: const {
            0: FlexColumnWidth(1.3),
            1: FlexColumnWidth(),
            2: FlexColumnWidth(),
          },
          border: const TableBorder(
            horizontalInside: BorderSide(color: Color(0xffe6e7ea)),
          ),
          children: [
            TableRow(
              decoration: const BoxDecoration(color: Color(0xfff5f6f8)),
              children: [
                for (final title in ['Key', 'Active', 'Staged'])
                  _cell(title, bold: true),
              ],
            ),
            for (final key in keys)
              TableRow(
                children: [
                  _cell(key, bold: true),
                  _cell(_format(current[key])),
                  _cell(
                    _format(pending[key]),
                    highlight: staged != null && pending[key] != current[key],
                  ),
                ],
              ),
          ],
        ),
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: onActivate,
        icon: const Icon(Icons.check_circle_outline, size: 19),
        label: const Text('Activate'),
      ),
    ]);
  }

  String _format(Object? value) => value == null ? '–' : jsonEncode(value);

  Widget _source(String label, Preview? source) {
    final name = source?.name ?? 'None';

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(width: 70, child: Text(label)),
          Expanded(
            child: Text(name, style: const TextStyle(color: Color(0xff616673))),
          ),
        ],
      ),
    );
  }

  Widget _cell(String text, {bool bold = false, bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
      child: Text(
        text,
        style: TextStyle(
          fontWeight: bold || highlight ? FontWeight.w600 : FontWeight.normal,
          color: highlight ? const Color(0xff2856de) : null,
        ),
      ),
    );
  }
}
