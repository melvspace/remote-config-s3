import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_config_example/main.dart';

void main() {
  testWidgets('stages the bundled config and resolves edited attributes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ProviderScope(child: Playground()));
    await tester.tap(find.text('Fetch'));
    await tester.pumpAndSettle();
    expect(find.text('"Welcome back"'), findsOneWidget);
    expect(find.text('None'), findsOneWidget);

    await tester.tap(find.text('Pro profile'));
    await tester.pumpAndSettle();
    expect(find.text('"Welcome to Pro"'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      '{"user":{"plan":"pro"},"items":[{"id":"a"}]}',
    );
    await tester.pumpAndSettle();
    expect(find.text('100'), findsOneWidget);
    await tester.tap(find.text('Activate'));
    await tester.pumpAndSettle();
    expect(find.text('demo.bin'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '{"country":"FR"}');
    await tester.pumpAndSettle();
    expect(find.text('"Try Pro today"'), findsOneWidget);

    await tester.binding.setSurfaceSize(const Size(390, 800));
    await tester.pumpAndSettle();
    expect(find.text('{"country":"FR"}'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(1100, 850));
    await tester.pumpAndSettle();
    await tester.tap(find.text('URL'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'invalid');
    await tester.tap(find.text('Fetch'));
    await tester.pumpAndSettle();
    expect(find.textContaining('HTTP or HTTPS'), findsOneWidget);
    expect(find.text('"Try Pro today"'), findsOneWidget);
  });

  testWidgets('fits narrow screens and validates attributes', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ProviderScope(child: Playground()));
    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    expect(find.text('Choose file'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '{');
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter a JSON object'), findsOneWidget);
  });
}
