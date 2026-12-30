import 'package:remote_config_s3/remote_config_s3.dart';
import 'package:test/test.dart';

void main() {
  const attributes = {
    'custom.level': {'type': 'int', 'description': 'Current level'},
    'custom.score': {'type': 'double'},
    'items.0.id': {'type': 'string'},
    'user.active': {'type': 'bool'},
  };

  const schema = {
    'parameters': {
      'visible': {'type': 'bool', 'default': false},
    },
  };

  test('nested field declarations validate without changing the binary', () {
    const environment = {
      'conditions': {
        'eligible': {
          'all': [
            {'field': 'custom.level', 'gte': 5},
            {'field': 'custom.score', 'gt': 1.5},
            {
              'any': [
                {'field': 'user.active', 'eq': true},
                {
                  'field': 'items.0.id',
                  'in': ['a', 'b'],
                },
              ],
            },
          ],
        },
      },
      'values': {
        'visible': {
          'overrides': [
            {'when': 'eligible', 'value': true},
          ],
        },
      },
    };

    final bytes = compileConfig(
      schema: {...schema, 'attributes': attributes},
      environment: environment,
    );

    expect(bytes, compileConfig(schema: schema, environment: environment));

    final snapshot = ConfigSnapshot.decode(bytes);
    expect(snapshot.evaluate()['visible'], isFalse);
    expect(
      snapshot.evaluate({
        'custom': {'level': 6, 'score': 2.5},
        'items': [
          {'id': 'a'},
        ],
      })['visible'],
      isTrue,
    );
  });

  test('invalid declarations fail even without conditions', () {
    for (final invalid in [
      null,
      {'x': 'string'},
      {
        'x': {'type': 'object'},
      },
      {
        'x..y': {'type': 'int'},
      },
      {
        'x': {'type': 'string', 'description': 42},
      },
      {
        'x': {'type': 'bool', 'default': false},
      },
    ]) {
      expect(
        () => compileConfig(
          schema: {...schema, 'attributes': invalid},
          environment: {'values': {}},
        ),
        throwsFormatException,
      );
    }
  });

  test('nested conditions reject unknown fields and mismatched types', () {
    for (final rule in [
      {'field': 'custom.typo', 'eq': 2},
      {'field': 'custom.level', 'eq': 2.5},
      {'field': 'custom.score', 'contains': '2'},
      {'field': 'user.active', 'versionGt': '1.0.0'},
      {'field': 'items.0.id', 'gte': 1},
      {'field': 'custom.level', 'rollout': 25},
      {
        'field': 'user.active',
        'in': [true, 'false'],
      },
    ]) {
      expect(
        () => compileConfig(
          schema: {...schema, 'attributes': attributes},
          environment: {
            'conditions': {
              'target': {
                'all': [
                  {
                    'any': [rule],
                  },
                ],
              },
            },
            'values': {},
          },
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains(rule['field']),
          ),
        ),
      );
    }
  });

  test('experiment IDs must be declared strings', () {
    for (final fields in [attributes, {}]) {
      expect(
        () => compileConfig(
          schema: {...schema, 'attributes': fields},
          environment: {
            'experiments': {
              'test': {
                'field': 'custom.level',
                'variants': {'a': 1, 'b': 1},
              },
            },
            'values': {},
          },
        ),
        throwsFormatException,
      );
    }
  });
}
