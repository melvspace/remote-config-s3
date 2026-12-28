import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:remote_config_s3/remote_config_s3.dart';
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

  test('evaluate traverses nested YAML before literal dotted keys', () {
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
