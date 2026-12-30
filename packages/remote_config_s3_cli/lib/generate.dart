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

      final literal = jsonEncode(key).replaceAll(r'$', r'\$');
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

  return result.toString();
}

final _reserved =
    ('abstract as assert async await base break case catch class const '
            'continue covariant default deferred do dynamic else enum export extends '
            'extension external factory false final finally for Function get hide if '
            'implements import in interface is late library mixin new null of on operator '
            'part required rethrow return sealed set show static super switch sync this '
            'throw true try type typedef var void when while with yield String Object List Map Stream RemoteConfig hashCode runtimeType toString noSuchMethod ConfigValues')
        .split(' ');
