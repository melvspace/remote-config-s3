import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:remote_config_s3/remote_config_s3.dart';
import 'package:test/test.dart';

final url = Uri.parse('https://example.org/config.bin');

Uint8List build({num percent = 100}) => compileConfig(
  schema: {
    'parameters': {
      'count': {'type': 'int', 'default': 2},
      'title': {'type': 'string', 'default': 'Welcome'},
      'ratio': {'type': 'double', 'default': 1},
      'local': {'type': 'bool'},
    },
  },
  environment: {
    'conditions': {
      'beta': {
        'all': [
          {
            'any': [
              {'field': 'paid', 'eq': true},
              {'field': 'score', 'gt': 8},
            ],
          },
          {'field': 'version', 'versionGte': '1.2.0'},
          {
            'field': 'country',
            'in': ['FR', 'IT'],
          },
          {'field': 'id', 'rollout': percent},
        ],
      },
      'staff': {'field': 'staff', 'eq': true},
    },
    'values': {
      'count': {
        'base': 4,
        'overrides': [
          {'when': 'beta', 'value': 8},
          {'when': 'staff', 'value': 6},
        ],
      },
    },
  },
);

const attrs = {
  'score': 9,
  'version': '1.10.0',
  'country': 'FR',
  'id': '123',
  'staff': true,
};

void main() {
  test('active and staged values share a stable nested attribute snapshot', () {
    final bytes = compileConfig(
      schema: {
        'parameters': {
          'enabled': {'type': 'bool', 'default': false},
        },
      },
      environment: {
        'conditions': {
          'paid': {'field': 'users.0.plan', 'eq': 'pro'},
        },
        'values': {
          'enabled': {
            'overrides': [
              {'when': 'paid', 'value': true},
            ],
          },
        },
      },
    );
    final user = {'plan': 'free'};
    final users = [user];
    final attributes = {'users': users};
    final config = RemoteConfig(attributes: attributes)
      ..loadBytes(bytes)
      ..stageBytes(bytes);

    user['plan'] = 'pro';
    expect(config.getBool('enabled'), isFalse);
    expect(config.pendingValues?['enabled'], isFalse);
    config.setAttributes(attributes);
    users.clear();
    expect(config.getBool('enabled'), isTrue);
    expect(config.pendingValues?['enabled'], isTrue);
    config.activate();
    expect(config.getBool('enabled'), isTrue);
  });

  test('timeout aborts only the stalled request and permits retry', () async {
    final canceled = Completer<void>();
    final stalled = StreamController<List<int>>(onCancel: canceled.complete);
    addTearDown(stalled.close);
    var requests = 0;
    late Future<void> aborted;
    final client = MockClient.streaming((request, stream) async {
      if (requests++ == 0) {
        aborted = (request as http.AbortableRequest).abortTrigger!;

        return http.StreamedResponse(stalled.stream, 200);
      }

      return http.StreamedResponse(Stream.value(build()), 200);
    });
    final config =
        RemoteConfig(
            url: url,
            attributes: attrs,
            client: client,
            timeout: const Duration(milliseconds: 100),
          )
          ..loadBytes(build(percent: 0))
          ..stageBytes(build());

    await expectLater(
      config.fetchAndActivate(),
      throwsA(isA<TimeoutException>()),
    );
    await aborted;
    await canceled.future;
    expect(config.getInt('count'), 6);
    expect(config.pendingValues?['count'], 8);
    expect(await config.fetchAndActivate(), isTrue);
    expect(config.getInt('count'), 8);
  });

  test(
    'all operators use map paths and list indexes with literal fallback',
    () {
      final bytes = compileConfig(
        schema: {
          'parameters': {
            'enabled': {'type': 'bool'},
          },
        },
        environment: {
          'conditions': {
            'access': {
              'all': [
                {'field': 'user.plan', 'eq': 'pro'},
                {
                  'field': 'items.0.id',
                  'in': ['a'],
                },
                {'field': 'user.age', 'gte': 18},
                {'field': 'user.version', 'versionGt': '1.0.0'},
                {'field': 'user.id', 'rollout': 100},
              ],
            },
          },
          'values': {
            'enabled': {
              'overrides': [
                {'when': 'access', 'value': true},
              ],
            },
          },
        },
      );
      final config = RemoteConfig()..loadBytes(bytes);
      const user = {'plan': 'pro', 'age': 18, 'version': '2.0.0', 'id': '123'};
      const literal = {'user': user, 'items.0.id': 'a'};
      config.setAttributes(literal);
      expect(config.getBool('enabled'), isTrue);
      config.setAttributes({
        ...literal,
        'items': [
          {'id': 'a'},
        ],
      });
      expect(config.getBool('enabled'), isTrue);

      for (final invalid in [
        [],
        [null],
        ['a'],
        [
          {'id': 'b'},
        ],
        1,
        {},
      ]) {
        config.setAttributes({...literal, 'items': invalid});
        expect(config.getBool('enabled'), isFalse);
      }
    },
  );

  test('oversized streams retain active and pending configs', () async {
    final client = MockClient.streaming((request, stream) async {
      return http.StreamedResponse(
        Stream.fromIterable([
          [1, 2],
          [3, 4],
        ]),
        200,
      );
    });
    final config =
        RemoteConfig(
            url: url,
            attributes: attrs,
            maxDownloadBytes: 3,
            client: client,
          )
          ..loadBytes(build(percent: 0))
          ..stageBytes(build());

    await expectLater(
      config.fetchAndActivate(),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('exceeds'),
        ),
      ),
    );
    expect(config.getInt('count'), 6);
    expect(config.pendingValues?['count'], 8);
  });

  test('numeric getters respect declared types even for whole doubles', () {
    final config = RemoteConfig()..loadBytes(build());
    expect(config.get<int>('ratio'), isNull);
    expect(config.get<double>('count'), isNull);
    expect(config.get<num>('ratio'), 1);
    expect(config.get<num>('count'), 4);

    final fallback = RemoteConfig(defaults: {'ratio': 9, 'count': 2.5})
      ..loadBytes(build());
    expect(fallback.getInt('ratio'), 9);
    expect(fallback.getDouble('count'), 2.5);
    expect(fallback.getDouble('ratio'), 1.0);
    expect(fallback.getInt('count'), 4);
  });

  test('a delayed 304 cannot activate another source', () async {
    final started = Completer<void>();
    final response = Completer<http.Response>();
    final client = MockClient((request) async {
      if (!request.headers.containsKey('If-None-Match')) {
        return http.Response.bytes(
          build(),
          200,
          headers: {'etag': 'v1'},
        );
      }

      started.complete();

      return response.future;
    });
    final config = RemoteConfig(
      url: url,
      client: client,
      attributes: attrs,
    );
    await config.fetch();
    final activation = config.fetchAndActivate();
    await started.future;
    final other = build(percent: 0);
    expect(() => config.stageBytes(other), throwsStateError);
    expect(() => config.loadBytes(other), throwsStateError);
    response.complete(http.Response('', 304));
    expect(await activation, isTrue);
    expect(config.getInt('count'), 8);
    config.loadBytes(other);
    expect(config.getInt('count'), 6);
  });

  test(
    'local loaders accept byte views without a URL and preserve good data',
    () async {
      final config = RemoteConfig(attributes: attrs);
      final bytes = Uint8List.fromList([0, ...build()]);
      final asset = ConfigSource.loader(() => ByteData.sublistView(bytes, 1));
      await config.fetch(source: asset);
      expect(config.pendingValues?['count'], 8);
      expect(config.get<int>('count'), isNull);
      config.activate();

      final invalid = ConfigSource.loader(() => Uint8List(1));
      await expectLater(config.fetch(source: invalid), throwsFormatException);
      expect(config.getInt('count'), 8);

      final file = ConfigSource.loader(() async => build(percent: 0));
      await config.fetchAndActivate(source: file);
      expect(config.getInt('count'), 6);
    },
  );

  test('validators stay scoped to the most recent successful source', () async {
    final client = MockClient((request) async {
      expect(request.headers.containsKey('If-None-Match'), isFalse);

      return http.Response.bytes(
        build(),
        200,
        headers: {'etag': 'same'},
      );
    });
    final config = RemoteConfig(url: url, client: client);
    final other = ConfigSource.url(url.resolve('other.bin'));
    await config.fetch();
    await config.fetch(source: other);
    await config.fetch(source: ConfigSource.loader(() => build()));
    await config.fetch(source: other);
  });

  test(
    'concurrent fetches cannot silently substitute another source',
    () async {
      final config = RemoteConfig();
      final source = ConfigSource.loader(() => build());
      final first = config.fetch(source: source);
      expect(config.fetch(source: source), same(first));
      await expectLater(
        config.fetch(source: ConfigSource.url(url)),
        throwsStateError,
      );
      await first;
      expect(config.activate(), isTrue);
    },
  );

  test('applies defaults, first match and attribute changes locally', () {
    final config = RemoteConfig(
      url: url,
      defaults: {'count': 1, 'local': true, 'title': 'Hi'},
      attributes: attrs,
    );

    expect(config.getInt('count'), 1);
    config.loadBytes(build());
    expect(config.getInt('count'), 8);
    expect(config.getBool('local'), isTrue);
    expect(config.getString('title'), 'Welcome');
    expect(config.getDouble('ratio'), 1.0);
    expect(config.get<String>('count'), isNull);
    expect(config.get<bool>('unknown'), isNull);

    for (final version in ['bad', '1.2.0-beta.1']) {
      config.setAttributes({...attrs, 'version': version});
      expect(config.getInt('count'), 6);
    }

    config.setAttributes({});
    expect(config.getInt('count'), 4);
  });

  test('rollout is stable, monotonic and requires a nonempty ID', () {
    Set<int> audience(num percent) {
      final config = ConfigSnapshot.decode(build(percent: percent));

      return {
        for (var i = 0; i < 100; i++)
          if (config.evaluate({...attrs, 'id': '$i'})['count'] == 8) i,
      };
    }

    expect(audience(0), isEmpty);
    expect(audience(100), hasLength(100));
    expect(audience(25), isNotEmpty);
    expect(audience(25), audience(25));
    expect(audience(75), containsAll(audience(25)));

    final config = ConfigSnapshot.decode(build());
    expect(config.evaluate({...attrs, 'id': ''})['count'], 6);
    expect(() => build(percent: 101), throwsFormatException);
  });

  test(
    'coalesces requests and activates a pending snapshot after 304',
    () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;

        if (requests == 1) {
          return http.Response.bytes(build(), 200, headers: {'etag': 'v1'});
        }

        expect(request.headers['If-None-Match'], 'v1');

        return http.Response('', 304);
      });
      final config = RemoteConfig(url: url, client: client);

      await Future.wait([config.fetch(), config.fetch()]);
      expect(requests, 1);
      expect(config.hasPendingChanges, isTrue);
      expect(config.getInt('count'), 0);
      expect(await config.fetchAndActivate(), isTrue);
      expect(config.getInt('count'), 4);
      expect(config.activate(), isFalse);
      expect(await config.fetchAndActivate(), isFalse);
    },
  );

  test('invalid downloads retain active and staged data and ETag', () async {
    var count = 0;
    final client = MockClient((request) async {
      if (count++ == 0) {
        return http.Response.bytes(build(), 200, headers: {'etag': 'ok'});
      }

      expect(request.headers['If-None-Match'], 'ok');

      return count == 2
          ? http.Response(
              'broken',
              200,
              headers: {'etag': 'bad'},
            )
          : http.Response('', 503);
    });
    final config = RemoteConfig(
      url: url,
      client: client,
      attributes: attrs,
    )..loadBytes(build(percent: 0));

    await config.fetch();
    await expectLater(config.fetchAndActivate(), throwsFormatException);
    await expectLater(config.fetch(), throwsA(isA<FetchException>()));
    expect(config.getInt('count'), 6);
    expect(config.activate(), isTrue);
    expect(config.getInt('count'), 8);
  });
}
