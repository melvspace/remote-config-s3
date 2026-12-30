import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:pinenacl/ed25519.dart' show SigningKey;
import 'package:remote_config_s3/remote_config_s3.dart';
import 'package:test/test.dart';

Uint8List sample({Object? condition, String title = 'Hello'}) => compileConfig(
  schema: {
    'parameters': {
      'title': {'type': 'string', 'default': title},
      'settings': {
        'type': 'object',
        'default': {
          'items': [1, true, null],
        },
      },
      'links': {
        'type': 'array',
        'default': ['a', 'b'],
      },
    },
  },
  environment: {
    'conditions': {
      'live': condition ?? {'field': 'pro', 'eq': true},
    },
    'values': {
      'title': {
        'overrides': [
          {'when': 'live', 'value': 'Live'},
        ],
      },
    },
  },
);

void main() {
  test('parameter metadata is schema-only and must be a mapping', () {
    final parameter = <String, Object?>{'type': 'int', 'default': 2};

    Uint8List compile() => compileConfig(
      schema: {
        'parameters': {'limit': parameter},
      },
      environment: {'values': {}},
    );

    final original = compile();
    parameter['metadata'] = {
      'custom': {
        'options': [true, null, 'other'],
      },
    };

    expect(compile(), orderedEquals(original));

    parameter['metadata'] = 'invalid';
    expect(compile, throwsFormatException);
  });

  for (final (op, operand, match, miss) in [
    ('contains', '.A', 'pre.Apost', 'preXApost'),
    ('notContains', '.A', 'pre.apost', 'pre.Apost'),
    ('startsWith', '.A', '.Apost', 'pre.A'),
    ('endsWith', '.A', 'pre.A', '.Apost'),
    ('matches', r'v\d+', 'app-v12-beta', 'app-V12-beta'),
    ('notMatches', r'v\d+', 'app-vx', 'app-v12-beta'),
  ]) {
    test(
      '$op checks strings and skips missing or non-string fields',
      () {
        final bytes = sample(condition: {'field': 'label', op: operand});
        final snapshot = ConfigSnapshot.decode(bytes);

        expect(snapshot.evaluate({'label': match})['title'], 'Live');
        expect(snapshot.evaluate({'label': miss})['title'], 'Hello');
        expect(snapshot.evaluate()['title'], 'Hello');
        expect(snapshot.evaluate({'label': 42})['title'], 'Hello');
        expect(
          snapshot.evaluate({
            'label': ['.A'],
          })['title'],
          'Hello',
        );
      },
    );

    test('$op rejects non-string operands at compile time', () {
      expect(
        () => sample(condition: {'field': 'label', op: 42}),
        throwsFormatException,
      );
    });
  }

  test('invalid regular expressions fail during compilation', () {
    expect(
      () => sample(condition: {'field': 'label', 'matches': '['}),
      throwsFormatException,
    );
  });

  test(
    'signed configs require a pinned public key and reject tampering',
    () async {
      final seed = Uint8List(32);
      final publicKey = Uint8List.fromList(SigningKey.fromSeed(seed).verifyKey);
      final config = RemoteConfig(publicKey: publicKey);
      final signed = signConfig(sample(), seed);

      await config.fetchAndActivate(source: ConfigSource.loader(() => signed));
      expect(config.getString('title'), 'Hello');
      expect(() => config.loadBytes(sample()), throwsFormatException);
      signed.last ^= 1;
      expect(() => config.stageBytes(signed), throwsFormatException);
      expect(config.hasPendingChanges, isFalse);
      expect(config.getString('title'), 'Hello');
    },
  );

  test('clock changes notify subscribers without fetching or reactivating', () {
    fakeAsync((time) {
      final config = RemoteConfig();
      final events = <String?>[];
      final now = clock.now().toUtc();
      final start = now.add(const Duration(seconds: 1));
      final end = now.add(const Duration(seconds: 2));
      config.watch<String>('title').listen(events.add);
      config.loadBytes(
        sample(
          condition: {
            'all': [
              {'atOrAfter': start.toIso8601String()},
              {'before': end.toIso8601String()},
            ],
          },
        ),
      );
      config.setAttributes({});
      time.elapse(const Duration(seconds: 2));
      expect(events, [null, 'Hello', 'Live', 'Hello']);
      config.dispose();
      expect(time.nonPeriodicTimerCount, 0);
    });
  });

  test('one experiment controls several parameters for a stable user', () {
    Uint8List experiment(Map<String, int> weights) => compileConfig(
      schema: {
        'parameters': {
          for (final key in ['banner', 'checkout'])
            key: {'type': 'bool', 'default': false},
        },
      },
      environment: {
        'experiments': {
          'launch': {
            'field': 'user.id',
            'variants': weights,
          },
        },
        'conditions': {
          'treatment': {'experiment': 'launch', 'variant': 'test'},
        },
        'values': {
          for (final key in ['banner', 'checkout'])
            key: {
              'overrides': [
                {'when': 'treatment', 'value': true},
              ],
            },
        },
      },
    );
    final bytes = experiment({'control': 70, 'test': 30});
    final reordered = ConfigSnapshot.decode(
      experiment({'test': 30, 'control': 70}),
    );
    final config = RemoteConfig()..loadBytes(bytes);
    expect(config.variant('launch'), isNull);
    final variants = <String?>{};

    for (var i = 0; i < 100; i++) {
      final attributes = {
        'user': {'id': 'user-$i'},
      };
      config.setAttributes(attributes);
      final variant = config.variant('launch');
      variants.add(variant);
      expect(config.getBool('checkout'), variant == 'test');
      expect(config.getBool('banner'), variant == 'test');
      expect(
        reordered.variant('launch', attributes),
        variant,
      );
    }

    expect(variants, {'control', 'test'});
  });

  test('structured values remain immutable through nested lists', () {
    final config = RemoteConfig()..loadBytes(sample());
    final settings = config.get<Map<String, Object?>>('settings')!;
    final items = settings['items'] as List;
    expect(items, [1, true, null]);
    expect(() => items.clear(), throwsUnsupportedError);
    expect(() => settings.clear(), throwsUnsupportedError);
    expect(config.get<List<Object?>>('links'), ['a', 'b']);
  });

  test('time windows respect offsets and exact boundaries', () {
    final snapshot = ConfigSnapshot.decode(
      sample(
        condition: {
          'all': [
            {'atOrAfter': '2030-01-01T04:00:00+04:00'},
            {'before': '2030-01-02T00:00:00Z'},
          ],
        },
      ),
    );
    expect(snapshot.evaluate({}, DateTime.utc(2030))['title'], 'Live');
    final end = DateTime.utc(
      2030,
      1,
      2,
    );
    expect(snapshot.evaluate({}, end)['title'], 'Hello');
    expect(
      () => sample(condition: {'after': '2030-01-01T00:00:00'}),
      throwsFormatException,
    );
  });
}
