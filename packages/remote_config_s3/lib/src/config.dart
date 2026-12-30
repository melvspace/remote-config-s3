import 'dart:typed_data';

import 'package:clock/clock.dart';

import 'binary.dart';
import 'conditions.dart';

const _types = {'bool', 'int', 'double', 'string', 'object', 'array', 'json'};

Object? freezeJson(Object? value) {
  if (value == null || scalar(value)) return value;

  if (value is List) {
    return List<Object?>.unmodifiable(value.map(freezeJson));
  }

  if (value is Map && value.keys.every((key) => key is String)) {
    return Map<String, Object?>.unmodifiable(
      value.map((key, child) => MapEntry(key as String, freezeJson(child))),
    );
  }

  throw const FormatException('Expected a JSON-compatible value');
}

Object _typed(
  String key,
  String type,
  Object? value,
) {
  switch (type) {
    case 'object' when value is Map:
    case 'array' when value is List:
    case 'json' when value is Map || value is List:
      return freezeJson(value)!;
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
  checkFields(spec, {'parameters', 'attributes'});
  checkFields(env, {'experiments', 'conditions', 'values'});

  final parameters = mapping(spec['parameters'], 'parameters');
  final values = mapping(env['values'], 'values');
  checkFields(values, parameters.keys.toSet());

  final compiled = <String, Object>{};

  for (final entry in parameters.entries) {
    final key = entry.key;
    final declaration = mapping(entry.value, key);
    checkFields(declaration, {'type', 'default', 'metadata', 'deprecated'});

    if (declaration.containsKey('deprecated') &&
        declaration['deprecated'] is! bool) {
      throw FormatException('Expected a boolean for $key.deprecated');
    }

    if (declaration.containsKey('metadata')) {
      mapping(declaration['metadata'], '$key.metadata');
    }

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
    if (env.containsKey('experiments')) 'experiments': env['experiments'],
    'conditions': env.containsKey('conditions') ? env['conditions'] : {},
    'values': compiled,
  };
  ConfigSnapshot._parse(
    data,
    attributes: spec.containsKey('attributes')
        ? AttributeSchema(spec['attributes'])
        : null,
  );

  return encodeBinary(data);
}

typedef _Rule = ({String name, Object value});
typedef _Parameter = ({String type, Object? base, List<_Rule> rules});

final class ConfigSnapshot {
  ConfigSnapshot._(
    this._conditions,
    this._parameters,
    this._experiments,
    this._boundaries,
  );

  final Map<String, WeightedExperiment> _experiments;
  final List<DateTime> _boundaries;

  DateTime? nextBoundary(DateTime now) {
    for (final boundary in _boundaries) {
      if (boundary.isAfter(now)) return boundary;
    }

    return null;
  }

  String? variant(String name, Attributes attributes) =>
      _experiments[name]?.assign(attributes);

  final Map<String, Predicate> _conditions;
  final Map<String, _Parameter> _parameters;

  factory ConfigSnapshot.decode(Uint8List bytes, {Uint8List? publicKey}) =>
      ConfigSnapshot._parse(decodeBinary(verifyConfig(bytes, publicKey)));

  factory ConfigSnapshot._parse(
    Object? source, {
    AttributeSchema? attributes,
  }) {
    final data = mapping(source, 'config');
    checkFields(data, {'experiments', 'conditions', 'values'});

    final experiments =
        mapping(
          data.containsKey('experiments') ? data['experiments'] : {},
          'experiments',
        ).map(
          (name, node) => MapEntry(
            name,
            experiment(
              name,
              node,
              attributes,
            ),
          ),
        );

    final boundaries = <DateTime>{};
    final conditions =
        mapping(
          data['conditions'],
          'conditions',
        ).map(
          (name, node) => MapEntry(
            name,
            condition(
              name,
              node,
              experiments,
              boundaries,
              attributes,
            ),
          ),
        );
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

    return ConfigSnapshot._(
      conditions,
      parameters,
      experiments,
      boundaries.toList()..sort(),
    );
  }

  String? typeOf(String key) => _parameters[key]?.type;

  Attributes evaluate([Attributes attributes = const {}, DateTime? now]) {
    final context = (attributes: attributes, now: now ?? clock.now());
    final matches = <String, bool>{};
    final result = <String, Object>{};

    for (final entry in _parameters.entries) {
      var value = entry.value.base;

      for (final rule in entry.value.rules) {
        final matchesRule = matches.putIfAbsent(
          rule.name,
          () => _conditions[rule.name]!(context),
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
