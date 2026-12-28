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

String generate(Object? schema) {
  compileConfig(schema: schema, environment: {'values': {}});
  final parameters = (schema as Map)['parameters'] as Map;
  final names = <String>{};
  final result = StringBuffer('''
import 'package:remote_config_s3/remote_config_s3.dart';

final class ConfigValues {
  const ConfigValues(this._config);

  final RemoteConfig _config;
''');

  for (final entry in parameters.entries) {
    final key = entry.key as String;
    final words = RegExp(
      '[A-Za-z0-9]+',
    ).allMatches(key).map((m) => m[0]!).toList();

    if (words.isEmpty)
      throw FormatException('Cannot generate a getter for $key');

    String capitalize(String word) => word[0].toUpperCase() + word.substring(1);

    var name = words.first + words.skip(1).map(capitalize).join();

    if (RegExp('^[0-9]').hasMatch(name) || _reserved.contains(name)) {
      name = 'value${capitalize(name)}';
    }

    final stream = 'watch${capitalize(name)}';

    if (!names.add(name) || !names.add(stream)) {
      throw FormatException('Conflicting generated name for $key');
    }

    final literal = jsonEncode(key).replaceAll(r'$', r'\$');
    final type = _types[entry.value['type']]!;

    result
      ..writeln()
      ..writeln('  $type? get $name => _config.get<$type>($literal);')
      ..writeln()
      ..writeln(
        '  Stream<$type?> get $stream => _config.watch<$type>($literal);',
      );
  }

  return (result..writeln('}')).toString();
}

final _reserved =
    ('abstract as assert async await base break case catch class const '
            'continue covariant default deferred do dynamic else enum export extends '
            'extension external factory false final finally for Function get hide if '
            'implements import in interface is late library mixin new null of on operator '
            'part required rethrow return sealed set show static super switch sync this '
            'throw true try type typedef var void when while with yield String Object List Map Stream RemoteConfig hashCode runtimeType toString noSuchMethod ConfigValues')
        .split(' ');
