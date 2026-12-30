import 'dart:convert';

import 'package:remote_config_s3/remote_config_s3.dart';

const _types = {
  'bool': 'bool',
  'int': 'int',
  'double': 'double',
  'string': 'String',
  'object': 'Map<String, Object?>',
  'array': 'List<Object?>',
  'json': 'Object',
};

String _capitalize(String word) => word[0].toUpperCase() + word.substring(1);

String _getter(String key) {
  final words = RegExp(
    '[A-Za-z0-9]+',
  ).allMatches(key).map((m) => m[0]!).toList();

  if (words.isEmpty) {
    throw FormatException('Cannot generate a getter for $key');
  }

  final name = words.first + words.skip(1).map(_capitalize).join();

  if (RegExp('^[0-9]').hasMatch(name) || _reserved.contains(name)) {
    return 'value${_capitalize(name)}';
  }

  return name;
}

String generate(Object? schema, {Map<String, String> namespaces = const {}}) {
  compileConfig(schema: schema, environment: {'values': {}});
  final parameters = (schema as Map)['parameters'] as Map;
  final groups = <String, List<String>>{'': []};
  final children = <String, Set<String>>{};

  for (final key in parameters.keys.cast<String>()) {
    if (parameters[key]['deprecated'] == true) {
      continue;
    }

    final prefix = namespaces[key] ?? '';
    var parent = '';

    for (final part in prefix.split('.').where((part) => part.isNotEmpty)) {
      (children[parent] ??= {}).add(part);
      parent += '$part.';
      groups.putIfAbsent(parent, () => []);
    }

    groups[prefix]!.add(key);
  }

  final result = StringBuffer(
    "import 'package:remote_config_s3/remote_config_s3.dart';\n",
  );
  final classes = <String>{};

  String className(String prefix) => prefix.isEmpty
      ? 'ConfigValues'
      : 'ConfigValues${_capitalize(_getter(prefix))}';

  for (final MapEntry(key: prefix, value: keys) in groups.entries) {
    final typeName = className(prefix);
    final names = <String>{typeName};

    if (!classes.add(typeName)) {
      throw FormatException('Conflicting generated class for $prefix');
    }

    if (keys.isEmpty && !children.containsKey(prefix)) {
      result.writeln('''

final class $typeName {
  const $typeName(RemoteConfig config);
}''');

      continue;
    }

    result.writeln('''

final class $typeName {
  const $typeName(this._config);

  final RemoteConfig _config;''');

    for (final child in children[prefix] ?? const <String>{}) {
      final name = _getter(child);
      final type = className('$prefix$child.');

      if (!names.add(name)) {
        throw FormatException('Conflicting generated namespace $prefix$child');
      }

      result
        ..writeln()
        ..writeln('  $type get $name => $type(_config);');
    }

    for (final key in keys) {
      final name = _getter(key.substring(prefix.length));
      final stream = 'watch${_capitalize(name)}';

      if (!names.add(name) || !names.add(stream)) {
        throw FormatException('Conflicting generated name for $key');
      }

      final literal = _literal(key);
      final type = _types[parameters[key]['type']]!;

      result
        ..writeln()
        ..writeln('  $type? get $name => _config.get<$type>($literal);')
        ..writeln()
        ..writeln(
          '  Stream<$type?> get $stream => _config.watch<$type>($literal);',
        );
    }

    result.writeln('}');
  }

  if (schema.containsKey('attributes')) {
    result.write(_generateAttributes(AttributeSchema(schema['attributes'])));
  }

  return result.toString();
}

String _literal(String key) => jsonEncode(key).replaceAll(r'$', r'\$');

String _generateAttributes(AttributeSchema root) {
  final output = StringBuffer();
  final classes = <String>{};

  String encode(
    AttributeSchema node,
    String value, {
    bool optional = false,
  }) {
    final access = optional ? '$value?' : value;

    if (node.type == 'object') return '$access.toMap()';

    if (node.type == 'array') {
      final item = encode(node.items!, 'item');

      if (item == 'item') return '$access.toList()';

      return '$access.map((item) => $item).toList()';
    }

    return value;
  }

  String emit(AttributeSchema node, String name) {
    if (node.type == 'array') {
      return 'List<${emit(node.items!, '${name}Item')}>';
    }

    if (node.type != 'object') return _types[node.type]!;

    if (!classes.add(name)) {
      throw FormatException('Conflicting generated attribute class $name');
    }

    final fields = <String, String>{};
    final entries = StringBuffer();

    for (final entry in node.properties.entries) {
      final getter = _getter(entry.key);
      final field = _attributeReserved.contains(getter)
          ? 'value${_capitalize(getter)}'
          : getter;

      if (fields.containsKey(field) || field == name) {
        throw FormatException('Conflicting generated field $name.$field');
      }

      fields[field] = emit(entry.value, '$name${_capitalize(field)}');
      final value = encode(
        entry.value,
        field,
        optional: true,
      );
      entries.writeln('    ${_literal(entry.key)}: ?$value,');
    }

    output
      ..writeln()
      ..writeln('final class $name {');

    if (fields.isEmpty) {
      output.writeln('  const $name();');
    } else {
      output.writeln('  const $name({');

      for (final field in fields.keys) {
        output.writeln('    this.$field,');
      }

      output
        ..writeln('  });')
        ..writeln();

      for (final field in fields.entries) {
        output.writeln('  final ${field.value}? ${field.key};');
      }
    }

    output
      ..writeln()
      ..writeln('  Attributes toMap() => {')
      ..write(entries)
      ..writeln('  };')
      ..writeln('}');

    return name;
  }

  emit(root, 'ConfigAttributes');

  return output.toString();
}

const _attributeReserved = {'int', 'double', 'bool', 'Attributes', 'toMap'};

final _reserved =
    ('abstract as assert async await base break case catch class const '
            'continue covariant default deferred do dynamic else enum export extends '
            'extension external factory false final finally for Function get hide if '
            'implements import in interface is late library mixin new null of on operator '
            'part required rethrow return sealed set show static super switch sync this '
            'throw true try type typedef var void when while with yield String Object List Map Stream RemoteConfig hashCode runtimeType toString noSuchMethod ConfigValues')
        .split(' ');
