import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:remote_config_example/demo/model.dart';
import 'package:remote_config_example/main.dart';
import 'package:remote_config_s3/remote_config_s3.dart';

class _Cache implements ConfigCache {
  Uint8List? bytes;

  @override
  Future<Uint8List?> read() async => bytes;

  @override
  Future<void> write(Uint8List value) async => bytes = value;
}

void main() {
  testWidgets('signed variants, tamper rejection and verified cache restore', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final cache = _Cache();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [cacheProvider.overrideWithValue(cache)],
        child: const Playground(),
      ),
    );

    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Live demo');
    await tap('Load signed sample');
    expect(find.text('Your workspace'), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);
    await tap('user-1');
    expect(find.text('Focus mode'), findsOneWidget);
    expect(find.text('Calendar'), findsOneWidget);
    await tap('Try modified copy');
    expect(find.textContaining('Invalid config signature'), findsOneWidget);
    expect(find.text('Focus mode'), findsOneWidget);
    await tap('Save');
    expect(cache.bytes, isNotNull);
    await tap('Reset preview');
    expect(find.text('Focus mode'), findsNothing);
    await tap('Restore');
    expect(find.text('Restored and verified.'), findsOneWidget);
    expect(find.text('Your workspace'), findsOneWidget);
  });

  testWidgets('the generated offer stream updates at expiry', (tester) async {
    await tester.binding.setSurfaceSize(const Size(340, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await withClock(tester.binding.clock, () async {
      await tester.pumpWidget(const ProviderScope(child: Playground()));
      await tester.tap(find.text('Live demo'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Start offer'));
      await tester.tap(find.text('Start offer'));
      await tester.pumpAndSettle();
      expect(find.text('25% off'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Offer expired'), findsOneWidget);
    });
  });
}
