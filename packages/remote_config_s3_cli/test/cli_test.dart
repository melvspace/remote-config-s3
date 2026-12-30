import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:remote_config_s3/remote_config_s3.dart';
import 'package:remote_config_s3_cli/modules.dart';
import 'package:remote_config_s3_cli/remote_config_s3_cli.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late File output;
  late File values;
  late File schema;

  List<String> arguments(List<String> args) => [
    '--schema',
    schema.path,
    '--env',
    values.path,
    '--out',
    output.path,
    ...args,
  ];

  void cli(List<String> args) => run(arguments(args));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('rc-test-');
    schema = File('${dir.path}/schema.yaml');
    values = File('${dir.path}/prod.yaml');
    output = File('${dir.path}/prod.bin');
    cli(['init']);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  File yaml(String path, String content) => File('${dir.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  test('imported attributes keep global paths and validate edits', () {
    schema.writeAsStringSync('imports: [{path: game.yaml, namespace: game}]');
    final module = yaml('game.yaml', '''
attributes:
  custom.level: {type: int, description: Player level}
parameters: {}
''');
    values.writeAsStringSync('values: {}');

    cli(['attribute', 'custom.level', 'double']);
    expect(module.readAsStringSync(), contains('Player level'));
    cli(['condition', 'high', '{field: custom.level, gt: 10}']);

    final original = module.readAsStringSync();

    expect(
      () => cli(['attribute', 'custom.level', 'string']),
      throwsFormatException,
    );
    expect(
      () => cli(['remove', 'attribute', 'custom.level']),
      throwsFormatException,
    );
    expect(module.readAsStringSync(), original);

    cli(['remove', 'condition', 'high']);
    cli(['remove', 'attribute', 'custom.level']);
    expect(module.readAsStringSync(), isNot(contains('custom.level')));
  });

  test(
    'attribute edits accept structured YAML and protect referenced items',
    () {
      cli(['attribute', 'tags', '{type: array, items: {type: string}}']);
      cli(['condition', 'betaTag', '{field: tags, containsAny: [beta]}']);
      final original = schema.readAsStringSync();

      expect(
        () => cli(['attribute', 'tags', '{type: array, items: {type: int}}']),
        throwsFormatException,
      );
      expect(schema.readAsStringSync(), original);
    },
  );

  test('generated nested attributes drive array conditions', () async {
    schema.writeAsStringSync('''
attributes:
  user.active: {type: bool}
  orders:
    type: array
    items:
      type: object
      properties:
        product_id: {type: string}
        price: {type: double}
        tags: {type: array, items: {type: string}}
  grid:
    type: array
    items: {type: array, items: {type: int}}
parameters:
  paid: {type: bool, default: false}
''');
    values.writeAsStringSync('''
conditions:
  eligible:
    all:
      - {field: user.active, eq: true}
      - {field: grid.0.1, eq: 2}
      - field: orders
        some:
          all:
            - {field: item.price, gte: 10}
            - {field: item.tags, containsAny: [featured]}
values:
  paid:
    overrides: [{when: eligible, value: true}]
''');

    cli(['compile']);
    final snapshot = ConfigSnapshot.decode(output.readAsBytesSync());
    output = File('${dir.path}/generated.dart');
    cli(['generate']);
    final script = yaml('check.dart', '''
import 'dart:convert';
import 'generated.dart';

void main() {
  const attributes = ConfigAttributes(
    user: ConfigAttributesUser(active: true),
    orders: [
      ConfigAttributesOrdersItem(
        productId: 'sku',
        price: 10.5,
        tags: ['featured'],
      ),
      ConfigAttributesOrdersItem(),
    ],
    grid: [[1, 2]],
  );

  print(jsonEncode(attributes.toMap()));
}
''');

    final result = await Process.run(
      Platform.resolvedExecutable,
      [
        '--packages=${await Isolate.packageConfig}',
        script.path,
      ],
    );
    expect(result.exitCode, 0, reason: result.stderr.toString());

    final attrs = Attributes.from(jsonDecode(result.stdout));

    expect(attrs['orders'], [
      {
        'product_id': 'sku',
        'price': 10.5,
        'tags': ['featured'],
      },
      {},
    ]);
    expect(snapshot.evaluate(attrs)['paid'], isTrue);
  });

  test('generation rejects ambiguous Dart names', () {
    schema.writeAsStringSync('''
attributes:
  user.first_name: {type: string}
  user.firstName: {type: string}
parameters: {}
''');

    expect(() => cli(['generate']), throwsFormatException);
  });

  test('define preserves metadata in imported parameters', () {
    schema.writeAsStringSync('imports: [{path: auth.yaml, namespace: auth}]');
    values.writeAsStringSync('values: {}');
    yaml('auth.yaml', '''
parameters:
  limit:
    type: int
    default: 1
    metadata:
      custom: {tags: [a, b]}
''');

    cli(['define', 'auth.limit', 'int']);
    final withoutDefault = Modules(schema, schema: true).merge();
    expect(
      withoutDefault['parameters']!['auth.limit'],
      isNot(contains('default')),
    );

    cli(['define', 'auth.limit', 'int', '2']);
    final merged = Modules(schema, schema: true).merge();

    expect(merged['parameters']!['auth.limit'], {
      'type': 'int',
      'default': 2,
      'metadata': {
        'custom': {
          'tags': ['a', 'b'],
        },
      },
    });

    cli(['generate']);
    expect(output.readAsStringSync(), isNot(contains('custom')));
  });

  test('nested namespaces and glob imports compile to standalone bytes', () {
    schema.writeAsStringSync('''
imports:
  - {path: auth/schema.yaml, namespace: auth}
  - 'shared/**/*.yaml'
''');
    yaml('auth/schema.yaml', '''
imports:
  - {path: login.yaml, namespace: login}
''');
    yaml('auth/login.yaml', 'parameters: {social_login: {type: bool}}');
    yaml('shared/other/foo.yaml', 'parameters: {foo: {type: int, default: 1}}');
    yaml('shared/bar.yaml', 'parameters: {bar: {type: int, default: 2}}');
    values.writeAsStringSync('''
imports:
  - {path: auth/env.yaml, namespace: auth}
conditions:
  staff: {field: staff, eq: true}
''');
    yaml('auth/env.yaml', '''
imports:
  - {path: prod.yaml, namespace: login}
''');
    yaml('auth/prod.yaml', '''
experiments:
  nav: {field: user.id, variants: {a: 0, b: 1}}
conditions:
  beta:
    all:
      - {experiment: nav, variant: b}
      - {field: user.plan, eq: pro}
values:
  social_login:
    base: false
    overrides:
      - {when: beta, value: true}
      - {when: staff, value: true}
''');
    cli(['compile']);
    final bytes = output.readAsBytesSync();
    values.deleteSync();
    cli(['generate']);
    final code = output.readAsStringSync();
    expect(code, contains('ConfigValuesAuth get auth'));
    expect(code, contains('ConfigValuesAuthLogin get login'));
    expect(code, contains('bool? get socialLogin'));
    expect(code, contains('Stream<bool?> get watchSocialLogin'));
    expect(code, contains('get<bool>("auth.login.social_login")'));

    Directory('${dir.path}/auth').deleteSync(recursive: true);
    final config = ConfigSnapshot.decode(bytes);
    expect(config.evaluate(), {
      'auth.login.social_login': false,
      'foo': 1,
      'bar': 2,
    });
    expect(config.evaluate({'staff': true})['auth.login.social_login'], isTrue);
    expect(
      config.evaluate({
        'user': {'id': '123', 'plan': 'pro'},
      })['auth.login.social_login'],
      isTrue,
    );
  });

  test('edits follow ownership and validate before replacing a module', () {
    schema.writeAsStringSync('imports: [{path: auth.yaml, namespace: auth}]');
    values.writeAsStringSync(
      'imports: [{path: prod-auth.yaml, namespace: auth}]',
    );
    final spec = yaml('auth.yaml', 'parameters: {}');
    final env = yaml('prod-auth.yaml', 'values: {}');
    cli(['define', 'limit', 'int', '2', '--module', 'auth.yaml']);
    cli(['define', 'auth.limit', 'int', '3']);
    cli(['set', 'auth.limit', '4', '--module', 'prod-auth.yaml']);
    cli(['set', 'auth.limit', '5']);
    cli([
      'condition',
      'vip',
      '{field: vip, eq: true}',
      '--module',
      'prod-auth.yaml',
    ]);
    cli(['override', 'auth.limit', 'vip', '9']);
    cli(['override', 'auth.limit', 'auth.vip', '10']);
    cli(['compile']);
    final snapshot = ConfigSnapshot.decode(output.readAsBytesSync());
    expect(snapshot.evaluate()['auth.limit'], 5);
    expect(snapshot.evaluate({'vip': true})['auth.limit'], 10);

    final original = spec.readAsStringSync();
    expect(() => cli(['define', 'auth.limit', 'bool']), throwsFormatException);
    expect(spec.readAsStringSync(), original);
    expect(
      () => cli(['define', 'x', 'int', '--module', 'absent.yaml']),
      throwsFormatException,
    );

    cli(['unset', 'auth.limit', 'vip']);
    cli(['unset', 'auth.limit']);
    cli(['remove', 'condition', 'auth.vip']);
    cli(['remove', 'parameter', 'auth.limit']);
    expect(spec.readAsStringSync(), isNot(contains('limit')));
    expect(env.readAsStringSync(), isNot(contains('vip')));
    expect(schema.readAsStringSync(), isNot(contains('parameters')));
    expect(values.readAsStringSync(), isNot(contains('values')));
  });

  test(
    'rejects duplicate keys, cycles, unmatched globs and output aliases',
    () {
      schema.writeAsStringSync('imports: [a.yaml, b.yaml]');
      final a = yaml('a.yaml', 'parameters: {x: {type: int}}');
      final b = yaml('b.yaml', a.readAsStringSync());
      expect(
        () => cli(['validate']),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            allOf(contains('a.yaml'), contains('b.yaml')),
          ),
        ),
      );

      b.writeAsStringSync('imports: [schema.yaml]');
      expect(() => cli(['generate']), throwsFormatException);
      b.writeAsStringSync("imports: ['missing/*.yaml']");
      expect(() => cli(['generate']), throwsFormatException);
      b.writeAsStringSync('parameters: {}');
      output = a;
      expect(() => cli(['generate']), throwsFormatException);
      expect(() => cli(['compile']), throwsFormatException);
      expect(a.readAsStringSync(), 'parameters: {x: {type: int}}');
    },
  );

  test('signs experiments and structured overrides for a pinned client', () {
    cli(['define', 'menu', 'object', '{tabs: [home]}']);
    cli(['attribute', 'user.id', 'string']);
    cli(['experiment', 'nav', '{field: user.id, variants: {a: 0, b: 1}}']);
    cli(['condition', 'betaNav', '{experiment: nav, variant: b}']);
    cli(['override', 'menu', 'betaNav', '{tabs: [home, news]}']);
    final key = File('${dir.path}/seed');
    key.writeAsStringSync(base64Encode(List.filled(32, 1)));
    late String publicKey;
    run(
      ['public-key', '--sign-key', key.path],
      write: (value) => publicKey = value,
    );
    cli(['compile', '--sign-key', key.path]);
    final config = RemoteConfig(
      publicKey: base64Decode(publicKey),
      attributes: {
        'user': {'id': '123'},
      },
    )..loadBytes(output.readAsBytesSync());
    expect(config.variant('nav'), 'b');
    expect(config.getObject('menu')?['tabs'], ['home', 'news']);
    expect(() => cli(['remove', 'experiment', 'nav']), throwsFormatException);
  });

  test('generates getters and per-key streams from the schema alone', () {
    cli(['define', 'my_items', 'array']);
    values.deleteSync();
    output = File('${dir.path}/config_values.dart');
    cli(['generate']);
    final code = output.readAsStringSync();
    expect(code, contains('bool? get newUi'));
    expect(code, contains('Stream<bool?> get watchNewUi'));
    expect(code, contains('List<Object?>? get myItems'));
  });

  test('deprecated keys remain in client payloads after schema edits', () {
    schema.writeAsStringSync('''
imports: [{path: legacy.yaml, namespace: legacy}]
parameters:
  old_flag: {type: bool, deprecated: true}
  current: {type: bool, deprecated: false}
''');
    yaml('legacy.yaml', '''
parameters:
  limit: {type: int, default: 1, deprecated: true}
''');
    values.writeAsStringSync('values: {old_flag: {base: true}}');

    cli(['define', 'legacy.limit', 'int', '2']);
    cli(['generate']);
    final code = output.readAsStringSync();
    expect(code, isNot(contains('oldFlag')));
    expect(code, isNot(contains('watchOldFlag')));
    expect(code, isNot(contains('ConfigValuesLegacy')));
    expect(code, contains('bool? get current'));
    expect(code, contains('Stream<bool?> get watchCurrent'));

    cli(['compile']);
    final snapshot = ConfigSnapshot.decode(output.readAsBytesSync());
    expect(snapshot.evaluate()['old_flag'], isTrue);
    expect(snapshot.evaluate()['legacy.limit'], 2);
  });

  test('deprecated requires a boolean when present', () {
    for (final flag in ['null', '"true"', '1']) {
      schema.writeAsStringSync(
        'parameters: {old: {type: bool, deprecated: $flag}}',
      );

      expect(() => cli(['generate']), throwsFormatException);
    }
  });

  test('concurrent commands retain both edits', () async {
    final library = await Isolate.resolvePackageUri(
      Uri.parse('package:remote_config_s3_cli/remote_config_s3_cli.dart'),
    );
    final entry = library!.resolve('../bin/rc.dart').toFilePath();

    Future<ProcessResult> set(String key, String value) => Process.run(
      Platform.resolvedExecutable,
      [
        entry,
        ...arguments(['set', key, value]),
      ],
    );

    final results = await Future.wait([
      set('welcome', 'Hi'),
      set('new_ui', 'true'),
    ]);

    for (final result in results) {
      expect(
        result.exitCode,
        0,
        reason: result.stderr.toString(),
      );
    }

    cli(['compile']);
    final snapshot = ConfigSnapshot.decode(output.readAsBytesSync());
    expect(snapshot.evaluate(), {'welcome': 'Hi', 'new_ui': true});
  });

  test('compiles combined string conditions on nested fields', () {
    cli(['attribute', 'user.tag', 'string']);
    cli([
      'condition',
      'preview',
      '{all: [{field: user.tag, contains: beta}, '
          '{field: user.tag, notContains: internal}]}',
    ]);
    cli(['override', 'welcome', 'preview', 'Preview']);
    cli(['compile']);

    final config = RemoteConfig()..loadBytes(output.readAsBytesSync());
    addTearDown(config.dispose);

    config.setAttributes({
      'user': {'tag': 'ios-beta'},
    });
    expect(config.getString('welcome'), 'Preview');

    config.setAttributes({
      'user': {'tag': 'ios-beta-internal'},
    });
    expect(config.getString('welcome'), 'Hello');
  });

  test('preserves regex escapes and anchors through YAML and binary', () {
    cli(['attribute', 'app.build', 'string']);
    cli([
      'condition',
      'release',
      r"{field: app.build, matches: '^release-\d+$'}",
    ]);
    cli(['override', 'welcome', 'release', 'Released']);
    cli(['compile']);

    final snapshot = ConfigSnapshot.decode(output.readAsBytesSync());

    String welcome(String build) =>
        snapshot.evaluate({
              'app': {'build': build},
            })['welcome']
            as String;

    expect(welcome('release-42'), 'Released');
    expect(welcome('release-42-beta'), 'Hello');
    expect(welcome('pre-release-42'), 'Hello');
  });

  test('evaluate traverses nested YAML before literal dotted keys', () {
    cli(['attribute', 'items.0.id', 'string']);
    cli([
      'condition',
      'paid',
      '{all: [{field: user.plan, eq: pro}, {field: items.0.id, eq: a}]}',
    ]);
    cli(['override', 'welcome', 'paid', 'Pro']);

    String evaluate(String attributes) {
      late String result;
      run(
        arguments(['evaluate', attributes]),
        write: (line) => result = line,
      );

      return jsonDecode(result)['welcome'];
    }

    expect(evaluate('{user: {plan: pro}, items: [{id: a}]}'), 'Pro');
    expect(evaluate('{user.plan: pro, items.0.id: a}'), 'Pro');
    expect(evaluate('{user: {}, user.plan: pro, items.0.id: a}'), 'Hello');
    expect(evaluate('{user.plan: pro, items: []}'), 'Hello');
  });

  test('rejects output aliases and keeps shared schema links intact', () {
    final alias = Link('${dir.path}/current')..createSync(dir.path);
    final originalSchema = schema.readAsStringSync();
    final originalValues = values.readAsStringSync();

    for (final name in ['schema.yaml', 'prod.yaml']) {
      output = File('${alias.path}/$name');
      expect(() => cli(['compile']), throwsFormatException);
      expect(schema.readAsStringSync(), originalSchema);
      expect(values.readAsStringSync(), originalValues);
    }

    output = File('${dir.path}/config.bin');
    final link = Link('${dir.path}/shared.yaml')..createSync(schema.path);
    schema = File(link.path);
    cli(['define', 'limit', 'int']);
    expect(link.existsSync(), isTrue);
    expect(File(link.targetSync()).readAsStringSync(), contains('limit'));
  }, skip: Platform.isWindows);

  test('compiles two environments and serves one to the Dart client', () async {
    cli(['define', 'limit', 'int', '-1']);
    cli(['set', 'limit', '10']);
    cli(['attribute', 'plan', 'string']);
    cli(['condition', 'vip', '{field: plan, eq: paid}']);
    cli(['override', 'limit', 'vip', '15']);
    cli(['override', 'limit', 'vip', '20']);
    cli(['compile']);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.add(output.readAsBytesSync());
      await request.response.close();
    });

    final config = RemoteConfig(
      url: Uri.parse('http://127.0.0.1:${server.port}/prod.bin'),
      attributes: {'plan': 'paid'},
    );

    await config.fetchAndActivate();
    expect(config.getInt('limit'), 20);
    config.setAttributes({});
    expect(config.getInt('limit'), 10);

    values = File('${dir.path}/stage.yaml');
    output = File('${dir.path}/stage.bin');
    cli(['init']);
    cli(['compile']);
    config.loadBytes(output.readAsBytesSync());
    expect(config.getInt('limit'), -1);
    expect(config.getString('welcome'), 'Hello');
    expect(config.get<bool>('new_ui'), isNull);
  });

  test(
    'validates edits before replacing files and protects referenced names',
    () {
      final original = values.readAsStringSync();

      expect(() => cli(['set', 'new_ui', '3']), throwsFormatException);
      expect(() => cli(['remove', 'condition', 'beta']), throwsFormatException);
      expect(() => cli(['set', 'typo', 'true']), throwsFormatException);
      expect(values.readAsStringSync(), original);

      cli(['unset', 'new_ui', 'beta']);
      cli(['remove', 'condition', 'beta']);
      cli(['unset', 'new_ui']);
      cli(['remove', 'parameter', 'new_ui']);
      cli(['validate']);
    },
  );

  test('removing a base preserves overrides above the schema default', () {
    cli(['define', 'limit', 'int', '2']);
    cli(['set', 'limit', '4']);
    cli(['attribute', 'plan', 'string']);
    cli(['condition', 'vip', '{field: plan, eq: paid}']);
    cli(['override', 'limit', 'vip', '8']);
    cli(['unset', 'limit']);
    cli(['compile']);

    final config = ConfigSnapshot.decode(output.readAsBytesSync());
    expect(config.evaluate()['limit'], 2);
    expect(config.evaluate({'plan': 'paid'})['limit'], 8);

    cli(['unset', 'limit', 'vip']);
    cli(['remove', 'parameter', 'limit']);
  });

  test('invalid schema default cannot be hidden by an environment', () {
    cli(['compile']);
    final original = output.readAsBytesSync();
    schema.writeAsStringSync('parameters: {new_ui: {type: bool, default: 42}}');

    expect(() => cli(['compile']), throwsFormatException);
    expect(output.readAsBytesSync(), original);
  });
}
