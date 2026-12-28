import 'dart:io';

import 'package:remote_config_s3_cli/remote_config_s3_cli.dart' as rc;

void main() {
  Directory.current = File.fromUri(Platform.script).parent.parent;

  const app = 'apps/example';
  const config = '$app/config';
  const wrapper = '$app/lib/demo/config_values.dart';
  const schema = ['--schema', '$config/showcase.yaml'];

  // This public test fixture lets anyone sign the demo. Never use it in production.
  const key = ['--sign-key', 'tool/demo-only.seed'];

  rc.run([
    'compile',
    '--schema',
    '$config/schema.yaml',
    '--env',
    '$config/values.yaml',
    '--out',
    '$config/demo.bin',
  ]);

  rc.run([
    'compile',
    ...schema,
    '--env',
    '$config/showcase_values.yaml',
    ...key,
    '--out',
    '$config/showcase.bin',
  ]);

  rc.run(
    ['public-key', ...key],
    write: (value) =>
        File('$config/showcase.pub').writeAsStringSync('$value\n'),
  );

  rc.run(['generate', ...schema, '--out', wrapper]);

  final result = Process.runSync(Platform.resolvedExecutable, [
    'format',
    wrapper,
  ]);

  if (result.exitCode != 0) {
    throw StateError(result.stderr.toString());
  }
}
