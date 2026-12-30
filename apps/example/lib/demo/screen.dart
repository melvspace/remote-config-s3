import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:remote_config_s3/remote_config_s3.dart';

import '../playground/widgets/panel.dart';
import 'config_values.dart';
import 'model.dart';

class DemoScreen extends ConsumerWidget {
  const DemoScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signed = ref.watch(signedConfigProvider);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 850),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              signed.when(
                loading: () => const Text('Loading verification key…'),
                error: (error, _) => Text(error.toString()),
                data: (config) => _Workspace(config, key: ObjectKey(config)),
              ),
              const SizedBox(height: 16),
              const _Offer(),
            ],
          ),
        ),
      ),
    );
  }
}

class _Workspace extends ConsumerStatefulWidget {
  const _Workspace(this.config, {super.key});

  final RemoteConfig config;

  @override
  ConsumerState<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends ConsumerState<_Workspace> {
  late final _values = ConfigValues(widget.config).workspace;
  late final _hero = _values.watchHero;
  String _user = 'user-6';
  String? _message;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _assign(_user);
  }

  void _assign(String id) {
    _user = id;
    final attributes = ConfigAttributes(user: ConfigAttributesUser(id: id));
    widget.config.setAttributes(attributes.toMap());
  }

  Future<void> _run(Future<String> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
      _failed = false;
    });

    try {
      _message = await action();
    } catch (error) {
      _failed = true;
      _message = error.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    final loaded = _values.hero != null;
    final cache = ref.read(cacheProvider);

    return Panel('Signed workspace experiment', [
      const Text(
        'Verify the bundled config or restore a saved copy. Both use the same Ed25519 public key.',
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await loadSample(config);

                    return 'Signature verified. Sample activated.';
                  }),
            icon: const Icon(Icons.verified_outlined),
            label: const Text('Load signed sample'),
          ),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await loadSample(config, tamper: true);

                    return 'Sample activated.';
                  }),
            child: const Text('Try modified copy'),
          ),
        ],
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_message != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            _message!,
            style: TextStyle(
              color: _failed ? Theme.of(context).colorScheme.error : null,
            ),
          ),
        ),
      if (loaded) ...[
        const Divider(height: 32),
        const Text(
          'Switch user IDs to see how one 50/50 assignment changes both the header and shortcuts.',
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'user-6', label: Text('user-6')),
            ButtonSegment(value: 'user-1', label: Text('user-1')),
          ],
          selected: {_user},
          onSelectionChanged: (ids) => setState(() => _assign(ids.single)),
        ),
        const SizedBox(height: 16),
        StreamBuilder(
          stream: _hero,
          initialData: _values.hero,
          builder: (context, snapshot) {
            final hero = snapshot.data ?? _values.hero!;
            final variant = config.variant('workspace');
            final focus = variant == 'focus';

            return Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: focus
                    ? const Color(0xfffce9ee)
                    : const Color(0xffeaf0ff),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'workspace / $variant',
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '${hero['title']}',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  Text('${hero['subtitle']}'),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final item in _values.shortcuts ?? [])
                        Chip(label: Text('$item')),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        const Text(
          'workspace.watchHero streams the header. workspace.shortcuts reads the list.',
        ),
      ],
      const Divider(height: 32),
      const Text(
        'Save the active binary in this browser. Reset the preview, then restore it without fetching.',
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton(
            onPressed: !loaded || _busy
                ? null
                : () => _run(() async {
                    await config.saveTo(cache);

                    return 'Saved to this browser.';
                  }),
            child: const Text('Save'),
          ),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final restored = await config.restoreFrom(cache);

                    return restored
                        ? 'Restored and verified.'
                        : 'No saved sample yet.';
                  }),
            child: const Text('Restore'),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => ref.invalidate(signedConfigProvider),
            child: const Text('Reset preview'),
          ),
        ],
      ),
    ]);
  }
}

class _Offer extends ConsumerWidget {
  const _Offer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(offerProvider);
    final values = ConfigValues(config);

    return Panel('Time-based offer', [
      const Text(
        'Start a local 10-second offer. The generated watchOfferLive stream updates when the deadline passes.',
      ),
      const SizedBox(height: 12),
      StreamBuilder(
        stream: values.watchOfferLive,
        initialData: values.offerLive,
        builder: (context, snapshot) {
          final live = snapshot.data == true;

          return Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                onPressed: live ? null : () => startOffer(config),
                child: const Text('Start offer'),
              ),
              Text(
                live
                    ? '25% off'
                    : snapshot.data == null
                    ? 'Ready'
                    : 'Offer expired',
              ),
            ],
          );
        },
      ),
    ]);
  }
}
