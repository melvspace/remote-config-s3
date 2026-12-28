import 'dart:typed_data';

import 'binary.dart';
import 'conditions.dart';

const _types = {'bool', 'int', 'double', 'string'};

Object _typed(
  String key,
  String type,
  Object? value,
) {
  switch (type) {
    case 'bool' when value is bool:
    case 'int'
        when value is int &&
            value >= -9007199254740991 &&
            value <= 9007199254740991:
    case 'string' when value is String:
      return value!;
    case 'double' when value is num && value.isFinite:
      return value.toDouble();
    default:
      throw FormatException('$key expects $type, got $value');
  }
}

Uint8List compileConfig({
  required Object? schema,
  required Object? environment,
}) {
  final spec = mapping(schema, 'schema');
  final env = mapping(environment, 'environment');
  checkFields(spec, {'parameters'});
  checkFields(env, {'conditions', 'values'});

  final parameters = mapping(spec['parameters'], 'parameters');
  final values = mapping(env['values'], 'values');
  checkFields(values, parameters.keys.toSet());

  final compiled = <String, Object>{};

  for (final entry in parameters.entries) {
    final key = entry.key;
    final declaration = mapping(entry.value, key);
    checkFields(declaration, {'type', 'default'});

    final type = declaration['type'];

    if (type is! String || !_types.contains(type)) {
      throw FormatException(
        'Invalid type for $key, expected ${_types.join(", ")}',
      );
    }

    if (declaration.containsKey('default')) {
      _typed(
        key,
        type,
        declaration['default'],
      );
    }

    final item = values.containsKey(key)
        ? mapping(values[key], key)
        : <String, dynamic>{};
    checkFields(item, {'base', 'overrides'});

    compiled[key] = {
      'type': type,
      if (declaration.containsKey('default')) 'base': declaration['default'],
      ...item,
    };
  }

  final data = {
    'conditions': env.containsKey('conditions') ? env['conditions'] : {},
    'values': compiled,
  };
  ConfigSnapshot._parse(data);

  return encodeBinary(data);
}

typedef _Rule = ({String name, Object value});
typedef _Parameter = ({String type, Object? base, List<_Rule> rules});

final class ConfigSnapshot {
  ConfigSnapshot._(this._conditions, this._parameters);

  final Map<String, Predicate> _conditions;
  final Map<String, _Parameter> _parameters;

  factory ConfigSnapshot.decode(Uint8List bytes) =>
      ConfigSnapshot._parse(decodeBinary(bytes));

  factory ConfigSnapshot._parse(Object? source) {
    final data = mapping(source, 'config');
    checkFields(data, {'conditions', 'values'});

    final conditions = mapping(
      data['conditions'],
      'conditions',
    ).map((name, node) => MapEntry(name, condition(name, node)));
    final parameters = <String, _Parameter>{};

    for (final entry in mapping(data['values'], 'values').entries) {
      final key = entry.key;
      final item = mapping(entry.value, key);
      checkFields(item, {'type', 'base', 'overrides'});

      final type = item['type'];

      if (type is! String || !_types.contains(type)) {
        throw FormatException('Invalid type for $key');
      }

      Object typed(Object? value) => _typed(
        key,
        type,
        value,
      );

      final overrides = item.containsKey('overrides') ? item['overrides'] : [];

      if (overrides is! List) {
        throw FormatException('$key.overrides must be a list');
      }

      final rules = <_Rule>[];
      final seen = <String>{};

      for (final raw in overrides) {
        final rule = mapping(raw, '$key override');
        checkFields(rule, {'when', 'value'});

        final name = rule['when'];

        if (name is! String ||
            !conditions.containsKey(name) ||
            !seen.add(name)) {
          throw FormatException(
            'Unknown or repeated condition "$name" for $key',
          );
        }

        rules.add((name: name, value: typed(rule['value'])));
      }

      parameters[key] = (
        type: type,
        base: item.containsKey('base') ? typed(item['base']) : null,
        rules: rules,
      );
    }

    return ConfigSnapshot._(conditions, parameters);
  }

  String? typeOf(String key) => _parameters[key]?.type;

  Attributes evaluate([Attributes attributes = const {}]) {
    final matches = <String, bool>{};
    final result = <String, Object>{};

    for (final entry in _parameters.entries) {
      var value = entry.value.base;

      for (final rule in entry.value.rules) {
        final matchesRule = matches.putIfAbsent(
          rule.name,
          () => _conditions[rule.name]!(attributes),
        );

        if (matchesRule) {
          value = rule.value;
          break;
        }
      }

      if (value != null) result[entry.key] = value;
    }

    return Map.unmodifiable(result);
  }
}
