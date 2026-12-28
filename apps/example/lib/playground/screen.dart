import 'package:flutter/material.dart';

import 'widgets/attributes_panel.dart';
import 'widgets/source_panel.dart';
import 'widgets/values_panel.dart';

class PlaygroundScreen extends StatelessWidget {
  const PlaygroundScreen({super.key});

  @override
  Widget build(BuildContext context) {
    const inputs = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SourcePanel(),
        SizedBox(height: 16),
        AttributesPanel(),
      ],
    );
    const output = ValuesPanel();

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1050),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.tune, color: Color(0xff2856de)),
                      SizedBox(width: 8),
                      Text(
                        'REMOTE CONFIG',
                        style: TextStyle(
                          color: Color(0xff2856de),
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Config playground',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Fetch a config, try different attributes, then activate the staged values.',
                  ),
                  const SizedBox(height: 24),
                  LayoutBuilder(
                    builder: (context, size) {
                      final wide = size.maxWidth >= 820;

                      return Wrap(
                        spacing: 20,
                        runSpacing: 16,
                        children: [
                          SizedBox(
                            width: wide ? 360 : size.maxWidth,
                            child: inputs,
                          ),
                          SizedBox(
                            width: wide ? size.maxWidth - 380 : size.maxWidth,
                            child: output,
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
