import 'package:remote_config_s3/remote_config_s3.dart';
import 'package:test/test.dart';

const _fields = {
  'user': {
    'type': 'object',
    'properties': {
      'id': {'type': 'string'},
      'score': {'type': 'int'},
    },
  },
  'version': {'type': 'string'},
  'tags': {
    'type': 'array',
    'items': {'type': 'string'},
  },
  'orders': {
    'type': 'array',
    'items': {
      'type': 'object',
      'properties': {
        'paid': {'type': 'bool'},
        'total': {'type': 'double'},
      },
    },
  },
};

const _input = {
  'user': {'id': 'joe', 'score': 5},
  'version': '2.0.0',
  'tags': ['a', 'b'],
  'orders': [
    {'paid': false, 'total': 10.5},
    {'paid': true, 'total': 2.5},
  ],
};

ConfigSnapshot _snapshot(Object rule) => ConfigSnapshot.decode(
  compileConfig(
    schema: {
      'attributes': _fields,
      'parameters': {
        'match': {'type': 'bool', 'default': false},
      },
    },
    environment: {
      'conditions': {'eligible': rule},
      'values': {
        'match': {
          'overrides': [
            {'when': 'eligible', 'value': true},
          ],
        },
      },
    },
  ),
);

void main() {
  test('operators match declared inputs and skip missing fields', () {
    for (final rule in [
      {'field': 'user', 'exists': true},
      {'field': 'user', 'hasKey': 'id'},
      {
        'field': 'user',
        'eq': {'score': 5, 'id': 'joe'},
      },
      {'field': 'user.id', 'neq': 'bob'},
      {
        'field': 'user.id',
        'notIn': ['bob', 'ann'],
      },
      {
        'field': 'user.score',
        'between': [5, 10],
      },
      {'field': 'version', 'versionNeq': '1.0.0'},
      {'field': 'tags', 'isEmpty': false},
      {
        'field': 'tags',
        'length': {'gte': 2},
      },
      {
        'field': 'tags',
        'eq': ['a', 'b'],
      },
      {
        'field': 'tags',
        'containsAll': ['b', 'a'],
      },
      {
        'field': 'tags',
        'containsAny': ['c', 'a'],
      },
      {
        'field': 'tags',
        'containsNone': ['c'],
      },
      {
        'field': 'tags',
        'every': {
          'field': 'item',
          'length': {'eq': 1},
        },
      },
      {
        'field': 'orders',
        'some': {'field': 'item.paid', 'eq': true},
      },
      {
        'field': 'orders',
        'none': {'field': 'item.total', 'lt': 0},
      },
      {'field': 'orders.1.total', 'eq': 2.5},
    ]) {
      final snapshot = _snapshot(rule);

      expect(snapshot.evaluate(_input)['match'], isTrue, reason: '$rule');
      expect(snapshot.evaluate()['match'], isFalse, reason: '$rule');
    }
  });

  test('compound item tests must match the same object', () {
    const rule = {
      'field': 'orders',
      'some': {
        'all': [
          {'field': 'item.paid', 'eq': true},
          {'field': 'item.total', 'gte': 10},
        ],
      },
    };

    expect(_snapshot(rule).evaluate(_input)['match'], isFalse);
    expect(_snapshot({'not': rule}).evaluate(_input)['match'], isTrue);
  });

  test('empty collections differ from missing attributes', () {
    final missing = _snapshot({'field': 'tags', 'exists': false});
    const empty = {'tags': <String>[]};

    expect(missing.evaluate()['match'], isTrue);
    expect(missing.evaluate(empty)['match'], isFalse);

    for (final op in ['some', 'every', 'none']) {
      final snapshot = _snapshot({
        'field': 'tags',
        op: {'field': 'item', 'eq': 'a'},
      });

      expect(snapshot.evaluate(empty)['match'], op != 'some');
    }
  });

  test('invalid paths, types, and operands fail at compile time', () {
    for (final rule in [
      {'field': 'user', 'hasKey': 'typo'},
      {
        'field': 'user',
        'eq': {'score': '5'},
      },
      {
        'field': 'tags',
        'containsAny': [1],
      },
      {'field': 'tags', 'containsNone': []},
      {
        'field': 'tags',
        'length': {'lt': -1},
      },
      {
        'field': 'tags',
        'length': {'lt': 1.5},
      },
      {'field': 'orders.-1.total', 'gt': 0},
      {'field': 'orders.any.total', 'gt': 0},
      {
        'field': 'orders',
        'some': {'field': 'item.cost', 'gt': 0},
      },
      {
        'field': 'orders',
        'every': {'field': 'item.paid', 'eq': 1},
      },
      {
        'field': 'user.score',
        'between': [10, 5],
      },
      {'field': 'user.id', 'exists': 1},
      {
        'field': 'version',
        'none': {'field': 'item', 'eq': 'a'},
      },
    ]) {
      expect(() => _snapshot(rule), throwsFormatException, reason: '$rule');
    }
  });
}
