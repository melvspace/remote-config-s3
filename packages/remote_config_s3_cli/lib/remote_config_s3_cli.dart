import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:args/args.dart';
import 'package:pinenacl/ed25519.dart' show SigningKey;
import 'package:remote_config_s3/remote_config_s3.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'generate.dart';
import 'modules.dart';

const _usage = '''
rc <command> [options]
  init                              Create starter files, keep existing files
  attribute PATH TYPE_OR_YAML       Declare a condition field
  define KEY TYPE [DEFAULT]         Create or replace a schema declaration
  set KEY VALUE                     Set the environment base
  experiment NAME YAML              Set the ID field and variant weights
  condition NAME YAML               Create or replace a condition
  override KEY NAME VALUE           Update in place or append (first match wins)
  unset KEY [NAME]                  Remove the base or one named override
  remove attribute|parameter|condition|experiment NAME
  validate                          Check schema and environment
  compile [--sign-key FILE]         Write an optionally signed binary
  public-key --sign-key FILE        Print the base64 verification key
  generate [--out FILE]             Generate typed values and attributes
  evaluate [ATTRIBUTES]             Print resolved values as JSON

Values and attributes use YAML syntax. Types are bool, int, double, string, object, array, json.
Signing keys are files containing a base64-encoded 32-byte Ed25519 seed.
Quote strings inside YAML if they look like numbers or booleans.
''';

void run(List<String> arguments, {void Function(String) write = print}) {
  final parser = ArgParser()
    ..addOption('schema', defaultsTo: 'schema.yaml')
    ..addOption('env', defaultsTo: 'values.yaml')
    ..addOption(
      'module',
      help:
          'Imported YAML file for edits, relative to the schema or environment root.',
    )
    ..addOption('out')
    ..addOption('sign-key')
    ..addFlag(
      'help',
      abbr: 'h',
      negatable: false,
    );
  final args = parser.parse(
    arguments.map((arg) => RegExp(r'^-\d').hasMatch(arg) ? ' $arg' : arg),
  );
  final words = args.rest;

  if (args.flag('help') || words.isEmpty) {
    write('$_usage\n${parser.usage}');

    return;
  }

  final schema = File(args.option('schema')!);
  final env = File(args.option('env')!);
  final generateCode = words.first == 'generate';
  final output = File(
    args.option('out') ?? (generateCode ? 'config_values.dart' : 'config.bin'),
  );
  final keyPath = args.option('sign-key');

  if (keyPath != null && !{'compile', 'public-key'}.contains(words.first)) {
    throw const FormatException('--sign-key requires compile or public-key');
  }

  Uint8List? seed;

  if (keyPath != null) {
    final key = File(keyPath);

    if (_canonicalPath(output) == _canonicalPath(key)) {
      throw const FormatException('Output would replace the signing key');
    }

    try {
      seed = base64Decode(key.readAsStringSync().trim());
    } on FormatException {
      throw const FormatException('Expected a base64 signing seed');
    }

    if (seed.length != 32) {
      throw const FormatException('Expected a 32-byte seed');
    }
  }

  if (words.first == 'public-key') {
    if (seed == null) throw const FormatException('Missing --sign-key');

    write(base64Encode(SigningKey.fromSeed(seed).verifyKey));

    return;
  }

  final paths = [schema, env, output].map(_canonicalPath).toSet();

  if (paths.length != 3) {
    throw const FormatException(
      'Use distinct schema, environment and output paths',
    );
  }

  final target = args.option('module');
  final editing = const {
    'define',
    'attribute',
    'condition',
    'experiment',
    'override',
    'set',
    'unset',
    'remove',
  }.contains(words.first);

  if (target != null && !editing) {
    throw const FormatException('--module requires an editing command');
  }

  if (generateCode && words.length == 1) {
    final spec = Modules(schema, schema: true);

    if (spec.files.containsKey(_canonicalPath(output))) {
      throw const FormatException('Output would replace a schema module');
    }

    final code = generate(
      spec.merge(),
      namespaces: spec.namespaces,
    );
    _write(output, utf8.encode(code));

    return;
  }

  if (words.first == 'init' && words.length == 1) {
    final existingSchema = schema.existsSync();
    _create(schema, '''
attributes:
  platform: {type: string}
  version: {type: string}
  userId: {type: string}
  user.plan: {type: string}

parameters:
  welcome:
    type: string
    default: Hello
  new_ui:
    type: bool
''');
    _create(
      env,
      existingSchema
          ? 'conditions: {}\nvalues: {}\n'
          : '''
conditions:
  beta:
    all:
      - {field: platform, in: [android, ios]}
      - {field: version, versionGte: "1.2.0"}
      - {field: userId, rollout: 10}
values:
  new_ui:
    base: false
    overrides:
      - {when: beta, value: true}
''',
    );

    return;
  }

  var spec = Modules(schema, schema: true);
  var values = Modules(env, schema: false);

  Set<String> inputs() => {...spec.files.keys, ...values.files.keys};

  final locks = <RandomAccessFile>[];

  try {
    if (editing) {
      // Lock shared modules in a stable order, then read the latest edits.
      final paths = inputs().toList()..sort();

      for (final path in paths) {
        final lock = File('$path.rc.lock').openSync(mode: FileMode.append);
        locks.add(lock);
        lock.lockSync(FileLock.blockingExclusive);
      }

      spec = Modules(schema, schema: true);
      values = Modules(env, schema: false);

      if (!paths.toSet().containsAll(inputs())) {
        throw const FormatException(
          'Imports changed during edit, retry the command',
        );
      }
    }

    if (inputs().contains(_canonicalPath(output)) ||
        spec.files.keys.any(values.files.containsKey)) {
      throw const FormatException(
        'Schema, environment and output files must be distinct',
      );
    }

    _execute(
      words,
      spec,
      values,
      target,
      output,
      write,
      seed,
    );
  } finally {
    for (final lock in locks.reversed) {
      lock.closeSync();
    }
  }
}

void _execute(
  List<String> words,
  Modules schema,
  Modules env,
  String? target,
  File output,
  void Function(String) write,
  Uint8List? seed,
) {
  Uint8List compile() => compileConfig(
    schema: schema.merge(),
    environment: env.merge(),
  );

  void save(Module module) {
    compile();
    _write(module.file, utf8.encode(module.editor.toString()));
  }

  int ruleIndex(
    Module module,
    Map item,
    String name,
  ) {
    final rules = item['overrides'] as List? ?? [];
    final condition = env.conditionName(module, name);

    return rules.indexWhere(
      (rule) => env.conditionName(module, rule['when']) == condition,
    );
  }

  (Module, String) edit(String section, String name) {
    final modules = const {'parameters', 'attributes'}.contains(section)
        ? schema
        : env;

    return modules.edit(
      section,
      name,
      target,
    );
  }

  switch (words) {
    case ['validate']:
      compile();
      write('Valid');
    case ['compile']:
      final compiled = compile();
      final bytes = seed == null ? compiled : signConfig(compiled, seed);
      _write(output, bytes);
      write('${output.path} (${bytes.length} bytes)');
    case ['evaluate'] || ['evaluate', _]:
      final raw = words.length == 2 ? loadYaml(words.last) : {};

      if (raw is! Map ||
          raw.keys.any((key) => key is! String) ||
          raw.containsValue(null)) {
        throw const FormatException('Expected an attribute mapping');
      }

      final config = ConfigSnapshot.decode(compile());
      write(jsonEncode(config.evaluate(Attributes.from(raw))));
    case ['attribute', final path, final type]:
      final (spec, key) = edit('attributes', path);

      final declaration = _argument(type);
      final previous = spec.data['attributes'][key];

      if (declaration is Map) {
        spec.editor.update(['attributes', key], declaration);
      } else {
        spec.editor.update(
          ['attributes', key],
          {
            if (previous is Map && previous.containsKey('description'))
              'description': previous['description'],
            if (previous is Map && previous.containsKey('metadata'))
              'metadata': previous['metadata'],
            'type': type,
          },
        );
      }

      save(spec);
    case ['define', final name, final type, ...final rest]
        when rest.length <= 1:
      final (spec, key) = edit('parameters', name);
      final previous = spec.data['parameters'][key];

      if (previous is Map &&
          (previous.containsKey('metadata') ||
              previous.containsKey('deprecated'))) {
        spec.editor.update(['parameters', key, 'type'], type);

        if (rest.isNotEmpty) {
          spec.editor.update(
            ['parameters', key, 'default'],
            _argument(rest.single),
          );
        } else if (previous.containsKey('default')) {
          spec.editor.remove(['parameters', key, 'default']);
        }
      } else {
        spec.editor.update(
          ['parameters', key],
          {
            'type': type,
            if (rest.isNotEmpty) 'default': _argument(rest.single),
          },
        );
      }

      save(spec);
    case ['condition' || 'experiment', final name, final expression]:
      final section = '${words.first}s';

      final (module, local) = edit(section, name);
      module.editor.update([section, local], _argument(expression));
      save(module);
    case ['set', final parameter, final value]:
      final (module, key) = edit('values', parameter);
      final values = module.editor;
      _ensureValue(values, key);
      values.update(['values', key, 'base'], _argument(value));
      save(module);
    case ['override', final parameter, final name, final value]:
      final (module, key) = edit('values', parameter);
      final values = module.editor;
      _ensureValue(values, key);
      final path = ['values', key, 'overrides'];
      final item = values.parseAt(['values', key]).value as Map;
      final rule = {'when': name, 'value': _argument(value)};

      if (!item.containsKey('overrides')) {
        values.update(path, [rule]);
      } else {
        final index = ruleIndex(
          module,
          item,
          name,
        );

        if (index < 0) {
          values.appendToList(path, rule);
        } else {
          values.update([...path, index], rule);
        }
      }

      save(module);
    case ['unset', final parameter, final name]:
      final (module, key) = edit('values', parameter);
      final values = module.editor;
      final item = values.parseAt(['values', key]).value as Map;
      final index = ruleIndex(
        module,
        item,
        name,
      );

      if (index < 0) throw FormatException('Missing override $name on $key');

      final rules = item['overrides'] as List;

      if (rules.length == 1 && !item.containsKey('base')) {
        values.remove(['values', key]);
      } else {
        values.remove(['values', key, 'overrides', index]);
      }

      save(module);
    case ['unset', final parameter]:
      final (module, key) = edit('values', parameter);
      final values = module.editor;
      final item = values.parseAt(['values', key]).value as Map;
      final rules = item['overrides'] as List? ?? [];

      if (rules.isEmpty) {
        values.remove(['values', key]);
      } else {
        values.remove(['values', key, 'base']);
      }

      save(module);
    case ['remove', 'parameter' || 'attribute', final name]:
      final section = '${words[1]}s';
      final (spec, key) = edit(section, name);
      spec.editor.remove([section, key]);
      save(spec);
    case ['remove', 'condition' || 'experiment', final name]:
      final section = '${words[1]}s';
      final (module, local) = edit(section, name);
      module.editor.remove([section, local]);
      save(module);
    default:
      throw const FormatException(
        'Invalid arguments. Run rc --help for usage.',
      );
  }
}

// Strip YAML source spans before inserting a value into a different document.
Object? _argument(String source) => jsonDecode(jsonEncode(loadYaml(source)));

String _canonicalPath(File file) {
  if (file.existsSync()) return file.resolveSymbolicLinksSync();

  return file.absolute.uri.normalizePath().toFilePath();
}

void _ensureValue(YamlEditor editor, String key) {
  final values = editor.parseAt(['values']).value as Map;

  if (!values.containsKey(key)) {
    editor.update(['values', key], {});
  }
}

void _create(File file, String source) {
  if (file.existsSync()) return;

  file.createSync(recursive: true, exclusive: true);
  file.writeAsStringSync(source);
}

void _write(File file, List<int> bytes) {
  if (file.existsSync()) file = File(file.resolveSymbolicLinksSync());

  file.parent.createSync(recursive: true);
  final temp = file.parent.createTempSync('.rc-');

  try {
    File('${temp.path}/output')
      ..writeAsBytesSync(bytes, flush: true)
      ..renameSync(file.path);
  } finally {
    temp.deleteSync(recursive: true);
  }
}
