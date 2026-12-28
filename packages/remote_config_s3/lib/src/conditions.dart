import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:pub_semver/pub_semver.dart';

typedef Attributes = Map<String, Object>;
typedef Predicate = bool Function(Attributes);

Map<String, dynamic> mapping(Object? value, String path) {
  if (value is! Map ||
      value.keys.any((key) => key is! String || key.trim().isEmpty)) {
    throw FormatException('$path must be a mapping with nonempty string keys');
  }

  return Map<String, dynamic>.from(value);
}

void checkFields(Map<String, dynamic> fields, Set<String> allowed) {
  for (final key in fields.keys) {
    if (!allowed.contains(key)) {
      throw FormatException(
        'Unexpected field "$key", expected ${allowed.join(", ")}',
      );
    }
  }
}

bool scalar(Object? value) =>
    value is String || value is bool || (value is num && value.isFinite);

Predicate condition(String name, Object? source) {
  final node = mapping(source, 'Condition $name');

  for (final group in ['all', 'any']) {
    if (!node.containsKey(group)) continue;

    final children = node[group];

    if (node.length != 1 || children is! List || children.isEmpty) {
      throw FormatException('$name.$group requires a nonempty list');
    }

    final tests = children.map((item) => condition(name, item)).toList();

    return group == 'all'
        ? (attrs) => tests.every((test) => test(attrs))
        : (attrs) => tests.any((test) => test(attrs));
  }

  final field = node['field'];

  if (field is! String || field.trim().isEmpty || node.length != 2) {
    throw FormatException('$name requires a field and one operator');
  }

  final path = field.split('.');

  Object? read(Attributes attributes) {
    if (!attributes.containsKey(path.first)) return attributes[field];

    Object? value = attributes;

    for (final segment in path) {
      if (value is Map) {
        value = value[segment];
      } else if (value is List) {
        final index = int.tryParse(segment, radix: 10);

        if (index == null || index < 0 || index >= value.length) return null;

        value = value[index];
      } else {
        return null;
      }
    }

    return value;
  }

  final op = node.keys.firstWhere((key) => key != 'field');
  final target = node[op];

  switch (op) {
    case 'eq' when scalar(target):
      return (attrs) => read(attrs) == target;
    case 'in' when target is List && target.isNotEmpty && target.every(scalar):
      return (attrs) => target.contains(read(attrs));
    case 'rollout' when target is num && target >= 0 && target <= 100:
      return (attrs) {
        final id = read(attrs);

        if (id is! String || id.isEmpty) return false;

        final hash = sha256.convert(utf8.encode(jsonEncode([name, id]))).bytes;
        final bucket = (hash[0] * 65536 + hash[1] * 256 + hash[2]) / 16777216;

        return bucket * 100 < target;
      };
    case 'gt' || 'gte' || 'lt' || 'lte' when target is num && target.isFinite:
      return (attrs) {
        final value = read(attrs);

        return value is num &&
            value.isFinite &&
            compare(op, value.compareTo(target));
      };
    case 'versionGt' ||
            'versionGte' ||
            'versionLt' ||
            'versionLte' ||
            'versionEq'
        when target is String:
      final version = Version.parse(target);
      final comparison = op.substring(7).toLowerCase();

      return (attrs) {
        final value = read(attrs);

        if (value is! String) return false;

        try {
          return compare(comparison, Version.parse(value).compareTo(version));
        } on FormatException {
          return false;
        }
      };
    default:
      throw FormatException('Invalid operator or operand for $name.$op');
  }
}

bool compare(String op, int order) => switch (op) {
  'gt' => order > 0,
  'gte' => order >= 0,
  'lt' => order < 0,
  'lte' => order <= 0,
  'eq' => order == 0,
  _ => throw ArgumentError.value(op),
};
