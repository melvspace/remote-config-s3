import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:pub_semver/pub_semver.dart';

part 'attribute_schema.dart';

typedef Attributes = Map<String, Object>;
typedef Evaluation = ({Attributes attributes, DateTime now});
typedef Experiment = String? Function(Attributes);
typedef Predicate = bool Function(Evaluation);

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

Object? Function(Attributes) _lookup(String field) {
  final path = field.split('.');

  return (attributes) {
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
  };
}

bool _operand(Object? value) {
  if (value is List) return value.every(_operand);

  if (value is Map) {
    return value.keys.every((key) => key is String) &&
        value.values.every(_operand);
  }

  return scalar(value);
}

bool _sameKind(Object? a, Object? b) =>
    (a is num && b is num) ||
    (a is String && b is String) ||
    (a is bool && b is bool) ||
    (a is List && b is List) ||
    (a is Map && b is Map);

int? _length(Object? value) => switch (value) {
  String text => text.length,
  List list => list.length,
  Map map => map.length,
  _ => null,
};

double _bucket(String name, String id) {
  final hash = sha256.convert(utf8.encode(jsonEncode([name, id]))).bytes;

  return (hash[0] * 65536 + hash[1] * 256 + hash[2]) / 16777216;
}

class WeightedExperiment {
  WeightedExperiment(this.assign, this.variants);

  final Experiment assign;
  final Set<String> variants;
}

WeightedExperiment experiment(
  String name,
  Object? source,
  AttributeSchema? schema,
) {
  final node = mapping(source, name);
  checkFields(node, {'field', 'variants'});

  final field = node['field'];
  final weights = mapping(node['variants'], '$name.variants');

  if (field is! String || field.trim().isEmpty || weights.length < 2) {
    throw FormatException(
      '$name requires an ID field and at least two variants',
    );
  }

  schema?._validate(
    name,
    field,
    'experiment',
    null,
  );

  final lookup = _lookup(field);
  final thresholds = <String, double>{};
  var total = 0.0;

  // Reordering a YAML mapping must not change user assignments.
  final variants = weights.keys.toList()..sort();

  for (final variant in variants) {
    final weight = weights[variant];

    if (weight is! num || weight < 0 || !weight.isFinite) {
      throw FormatException('Invalid weight for $name.$variant');
    }

    total += weight;
    thresholds[variant] = total;
  }

  if (!total.isFinite || total <= 0) {
    throw FormatException('$name requires a positive total weight');
  }

  String? assign(Attributes attributes) {
    final id = lookup(attributes);

    if (id is! String || id.isEmpty) return null;

    final point = _bucket(name, id) * total;

    return thresholds.entries.firstWhere((e) => point < e.value).key;
  }

  return WeightedExperiment(assign, thresholds.keys.toSet());
}

Predicate condition(
  String name,
  Object? source,
  Map<String, WeightedExperiment> experiments,
  Set<DateTime> boundaries,
  AttributeSchema? schema,
) {
  final node = mapping(source, 'Condition $name');

  Predicate child(Object? rule) => condition(
    name,
    rule,
    experiments,
    boundaries,
    schema,
  );

  if (node.length == 1 && node.containsKey('not')) {
    final test = child(node['not']);

    return (context) => !test(context);
  }

  if (node.containsKey('experiment')) {
    checkFields(node, {'experiment', 'variant'});
    final test = experiments[node['experiment']];
    final variant = node['variant'];

    if (test == null || !test.variants.contains(variant)) {
      throw FormatException('Unknown experiment or variant for $name');
    }

    return (context) => test.assign(context.attributes) == variant;
  }

  for (final group in ['all', 'any']) {
    if (!node.containsKey(group)) continue;

    final children = node[group];

    if (node.length != 1 || children is! List || children.isEmpty) {
      throw FormatException('$name.$group requires a nonempty list');
    }

    final tests = children.map(child).toList();

    return group == 'all'
        ? (attrs) => tests.every((test) => test(attrs))
        : (attrs) => tests.any((test) => test(attrs));
  }

  if (node.length == 1 &&
      {'before', 'after', 'atOrAfter'}.contains(node.keys.single)) {
    final op = node.keys.single;
    final value = node[op];
    final boundary = value is String ? DateTime.tryParse(value) : null;

    if (boundary == null || !boundary.isUtc) {
      throw FormatException(
        '$name.$op requires an ISO timestamp with a time zone',
      );
    }

    boundaries.add(
      op == 'after' ? boundary.add(const Duration(milliseconds: 1)) : boundary,
    );

    return switch (op) {
      'before' => (context) => context.now.isBefore(boundary),
      'after' => (context) => context.now.isAfter(boundary),
      _ => (context) => !context.now.isBefore(boundary),
    };
  }

  final field = node['field'];

  if (field is! String || field.trim().isEmpty || node.length != 2) {
    throw FormatException('$name requires a field and one operator');
  }

  final lookup = _lookup(field);

  Object? read(Evaluation context) => lookup(context.attributes);

  Predicate stringTest(bool Function(String) matches) {
    return (context) {
      final value = read(context);

      return value is String && matches(value);
    };
  }

  final op = node.keys.firstWhere((key) => key != 'field');
  final target = node[op];

  final declaration = schema?._validate(
    name,
    field,
    op,
    target,
  );

  switch (op) {
    case 'exists' when target is bool:
      return (context) => (read(context) != null) == target;
    case 'eq' || 'neq' when _operand(target):
      return (context) {
        final value = read(context);

        return _sameKind(value, target) &&
            const DeepCollectionEquality().equals(value, target) ==
                (op == 'eq');
      };
    case 'in' || 'notIn'
        when target is List && target.isNotEmpty && target.every(_operand):
      return (context) {
        final value = read(context);

        if (!target.any((item) => _sameKind(value, item))) return false;

        final found = target.any(
          (item) => const DeepCollectionEquality().equals(value, item),
        );

        return found == (op == 'in');
      };
    case 'isEmpty' when target is bool:
      return (context) {
        final size = _length(read(context));

        return size != null && (size == 0) == target;
      };
    case 'hasKey' when target is String && target.isNotEmpty:
      return (context) {
        final value = read(context);

        return value is Map && value.containsKey(target);
      };
    case 'length':
      final rule = mapping(target, '$name.length');

      if (rule.length != 1 ||
          !const {
            'eq',
            'neq',
            'gt',
            'gte',
            'lt',
            'lte',
          }.contains(rule.keys.single) ||
          rule.values.single is! int ||
          rule.values.single < 0) {
        throw FormatException('Invalid length comparison for $name');
      }

      final comparison = rule.keys.single;
      final size = rule.values.single as int;

      return (context) {
        final length = _length(read(context));

        return length != null && compare(comparison, length.compareTo(size));
      };
    case 'containsAny' || 'containsAll' || 'containsNone'
        when target is List && target.isNotEmpty && target.every(_operand):
      return (context) {
        final value = read(context);

        if (value is! List) return false;

        bool contains(Object? item) => value.any(
          (entry) => const DeepCollectionEquality().equals(entry, item),
        );

        return switch (op) {
          'containsAll' => target.every(contains),
          'containsNone' => !target.any(contains),
          _ => target.any(contains),
        };
      };
    case 'some' || 'every' || 'none':
      final itemSchema = declaration == null
          ? null
          : AttributeSchema._(
              'object',
              properties: {'item': declaration.items!},
            );
      final test = condition(
        name,
        target,
        const {},
        boundaries,
        itemSchema,
      );

      return (context) {
        final value = read(context);

        if (value is! List) return false;

        bool matches(Object? item) =>
            item != null &&
            test((attributes: {'item': item}, now: context.now));

        return switch (op) {
          'every' => value.every(matches),
          'none' => !value.any(matches),
          _ => value.any(matches),
        };
      };
    case 'between'
        when target is List &&
            target.length == 2 &&
            target.every((n) => n is num && n.isFinite) &&
            target.first <= target.last:
      final low = target.first as num;
      final high = target.last as num;

      return (context) {
        final value = read(context);

        return value is num && value >= low && value <= high;
      };
    case 'contains' when target is String:
      return stringTest((value) => value.contains(target));
    case 'notContains' when target is String:
      return stringTest((value) => !value.contains(target));
    case 'startsWith' when target is String:
      return stringTest((value) => value.startsWith(target));
    case 'endsWith' when target is String:
      return stringTest((value) => value.endsWith(target));
    case 'matches' || 'notMatches' when target is String:
      final pattern = RegExp(target);

      return stringTest(
        op == 'matches'
            ? pattern.hasMatch
            : (value) => !pattern.hasMatch(value),
      );
    case 'rollout' when target is num && target >= 0 && target <= 100:
      return (attrs) {
        final id = read(attrs);

        if (id is! String || id.isEmpty) return false;

        return _bucket(name, id) * 100 < target;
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
            'versionEq' ||
            'versionNeq'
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
  'neq' => order != 0,
  _ => throw ArgumentError.value(op),
};
