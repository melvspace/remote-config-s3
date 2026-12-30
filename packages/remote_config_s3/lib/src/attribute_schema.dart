part of 'conditions.dart';

final class AttributeSchema {
  factory AttributeSchema(Object? source) =>
      AttributeSchema._object(source, 'attributes');

  AttributeSchema._(
    this.type, {
    this.items,
    this.properties = const {},
  });

  final String type;
  final AttributeSchema? items;
  final Map<String, AttributeSchema> properties;

  static AttributeSchema _object(Object? source, String path) {
    final fields = <String, AttributeSchema>{};
    final nested = <String, Map<String, Object?>>{};

    for (final entry in mapping(source, path).entries) {
      final parts = entry.key.split('.');
      final key = parts.first;

      if (key.trim().isEmpty) {
        throw FormatException('Invalid attribute path "$path.${entry.key}"');
      }

      if (parts.length == 1) {
        fields[key] = _parse(entry.value, '$path.$key');
      } else {
        (nested[key] ??= {})[parts.skip(1).join('.')] = entry.value;
      }
    }

    for (final entry in nested.entries) {
      final key = entry.key;

      if (fields.containsKey(key)) {
        throw FormatException('Conflicting declarations for $path.$key');
      }

      fields[key] = _object(entry.value, '$path.$key');
    }

    return AttributeSchema._('object', properties: Map.unmodifiable(fields));
  }

  static AttributeSchema _parse(Object? source, String path) {
    final declaration = mapping(source, path);
    final type = declaration['type'];
    checkFields(declaration, {
      'type',
      'description',
      'metadata',
      if (type == 'object') 'properties',
      if (type == 'array') 'items',
    });

    if (declaration.containsKey('description') &&
        declaration['description'] is! String) {
      throw FormatException('$path.description expects a string');
    }

    if (declaration.containsKey('metadata')) {
      mapping(declaration['metadata'], '$path.metadata');
    }

    switch (type) {
      case 'object':
        return _object(declaration['properties'], '$path.properties');
      case 'array':
        return AttributeSchema._(
          'array',
          items: _parse(declaration['items'], '$path.items'),
        );
      case 'string' || 'bool' || 'int' || 'double':
        return AttributeSchema._(type);
      default:
        throw FormatException('Invalid attribute type for $path: $type');
    }
  }

  AttributeSchema? _resolve(String field) {
    AttributeSchema? node = this;

    for (final part in field.split('.')) {
      if (node == null) return null;

      if (node.type == 'array') {
        final index = int.tryParse(part, radix: 10);

        if (index == null || index < 0) return null;

        node = node.items;
      } else {
        node = node.properties[part];
      }
    }

    return node;
  }

  bool _accepts(Object? value) => switch (type) {
    'string' => value is String,
    'bool' => value is bool,
    'int' => value is int,
    'double' => value is num,
    'array' => value is List && value.every(items!._accepts),
    'object' =>
      value is Map &&
          value.entries.every(
            (entry) => properties[entry.key]?._accepts(entry.value) ?? false,
          ),
    _ => false,
  };

  AttributeSchema _validate(
    String name,
    String field,
    String operator,
    Object? target,
  ) {
    final node = _resolve(field);

    if (node == null) {
      throw FormatException('$name references undeclared attribute "$field"');
    }

    final type = node.type;
    final valid = switch (operator) {
      'exists' => true,
      'eq' || 'neq' => node._accepts(target),
      'in' || 'notIn' => target is List && target.every(node._accepts),
      'gt' ||
      'gte' ||
      'lt' ||
      'lte' ||
      'between' => type == 'int' || type == 'double',
      'length' ||
      'isEmpty' => const {'array', 'object', 'string'}.contains(type),
      'hasKey' => type == 'object' && node.properties.containsKey(target),
      'some' || 'every' || 'none' => type == 'array',
      'containsAny' || 'containsAll' || 'containsNone' =>
        type == 'array' && target is List && target.every(node.items!._accepts),
      _ => type == 'string',
    };

    if (!valid) {
      throw FormatException(
        '$name: incompatible $operator for attribute "$field" ($type)',
      );
    }

    return node;
  }
}
