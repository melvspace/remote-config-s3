import 'dart:io';

import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

class Module {
  Module(this.file, this.prefix);

  final File file;
  final String prefix;
  late final editor = YamlEditor(file.readAsStringSync());

  Map get data {
    final yaml = loadYaml(editor.toString(), sourceUrl: file.uri);

    if (yaml is! Map) {
      throw FormatException('Expected a mapping in ${file.path}');
    }

    return yaml;
  }
}

class Modules {
  Modules(File file, {required this.schema}) {
    _load(file, '');
  }

  final bool schema;
  final namespaces = <String, String>{};
  final files = <String, Module>{};
  final _stack = <String>{};
  final _owners = <(String, String), Module>{};

  void _load(File file, String prefix) {
    final path = file.resolveSymbolicLinksSync();

    if (!_stack.add(path)) {
      throw FormatException(
        'Circular import: ${[..._stack, path].join(" -> ")}',
      );
    }

    if (files.containsKey(path)) {
      throw FormatException('Repeated import of $path');
    }

    final module = Module(File(path), prefix);
    files[path] = module;
    final data = module.data;
    final imports = data.containsKey('imports') ? data['imports'] : [];

    if (files.length == 1 && !data.containsKey('imports')) {
      final required = schema ? 'parameters' : 'values';

      if (!data.containsKey(required)) {
        throw FormatException('Missing $required in $path');
      }
    }

    if (imports is! List) {
      throw FormatException('Expected a list of imports in $path');
    }

    for (final item in imports) {
      final spec = item is String ? {'path': item} : item;

      if (spec is! Map ||
          spec.keys.any((key) => key != 'path' && key != 'namespace')) {
        throw FormatException('Invalid import in $path');
      }

      final pattern = spec['path'];
      var childPrefix = prefix;

      if (spec.containsKey('namespace')) {
        final namespace = spec['namespace'];

        if (namespace is! String ||
            !RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(namespace)) {
          throw FormatException('Invalid namespace in $path');
        }

        childPrefix = '$prefix$namespace.';
      }

      if (pattern is! String || pattern.trim().isEmpty) {
        throw FormatException('Missing import path in $path');
      }

      final root = module.file.parent.path;
      final direct = File(p.join(root, pattern));
      final matches = direct.existsSync()
          ? [direct]
          : Glob(pattern)
                .listSync(root: root, followLinks: false)
                .whereType<File>()
                .toList();

      if (matches.isEmpty) {
        throw FormatException('No files match "$pattern" in $path');
      }

      matches.sort((a, b) => a.path.compareTo(b.path));

      for (final match in matches) {
        _load(match, childPrefix);
      }
    }

    _stack.remove(path);
  }

  Map<String, Map<String, dynamic>> merge() {
    final sections = schema
        ? ['parameters', 'attributes']
        : ['conditions', 'experiments', 'values'];
    final result = <String, Map<String, dynamic>>{
      if (schema) 'parameters': {} else 'values': {},
    };
    _owners.clear();
    namespaces.clear();

    for (final module in files.values) {
      final data = module.data;

      for (final section in data.keys) {
        if (section == 'imports') continue;

        final entries = data[section];

        if (!sections.contains(section) || entries is! Map) {
          throw FormatException(
            'Invalid section "$section" in ${module.file.path}',
          );
        }

        final merged = result.putIfAbsent(section, () => {});

        for (final entry in entries.entries) {
          final key = entry.key;

          if (key is! String || key.trim().isEmpty) {
            throw FormatException('Invalid key in ${module.file.path}');
          }

          // Attribute paths refer to the app's global input map.
          final name = section == 'attributes' ? key : '${module.prefix}$key';
          final previous = _owners[(section, name)];

          if (previous != null) {
            throw FormatException(
              'Duplicate $section.$name in ${previous.file.path} and ${module.file.path}',
            );
          }

          _owners[(section, name)] = module;

          if (section == 'parameters') namespaces[name] = module.prefix;

          merged[name] = entry.value;
        }
      }
    }

    if (!schema) {
      // Resolve references after collecting declarations, regardless of import order.
      for (final section in ['conditions', 'values']) {
        result[section]?.updateAll((name, value) {
          final module = _owners[(section, name)]!;

          return module.prefix.isEmpty ? value : _resolve(module, value);
        });
      }
    }

    return result;
  }

  String conditionName(Module module, String name) {
    final local = '${module.prefix}$name';

    return _owners.containsKey(('conditions', local)) ? local : name;
  }

  (Module, String) edit(
    String section,
    String key,
    String? target,
  ) {
    merge();
    var module = _owners[(section, key)] ?? files.values.first;

    if (target != null) {
      final local = File(p.join(files.values.first.file.parent.path, target));
      final file = local.existsSync() ? local : File(target);
      final selected = file.existsSync()
          ? files[file.resolveSymbolicLinksSync()]
          : null;

      if (selected == null) {
        throw FormatException('Module "$target" is not imported');
      }

      module = selected;
    }

    final localKey = section != 'attributes' && key.startsWith(module.prefix)
        ? key.substring(module.prefix.length)
        : key;

    if (!module.data.containsKey(section)) {
      module.editor.update([section], {});
    }

    return (module, localKey);
  }

  Object? _resolve(Module module, Object? node) {
    if (node is List) {
      return node.map((item) => _resolve(module, item)).toList();
    }

    if (node is! Map) return node;

    return node.map((key, value) {
      if (const {'all', 'any', 'not', 'overrides'}.contains(key)) {
        return MapEntry(key, _resolve(module, value));
      }

      if (key == 'when' && value is String) {
        return MapEntry(key, conditionName(module, value));
      }

      if (key == 'experiment' && value is String) {
        final local = '${module.prefix}$value';

        if (_owners.containsKey(('experiments', local))) {
          return MapEntry(key, local);
        }
      }

      return MapEntry(key, value);
    });
  }
}
