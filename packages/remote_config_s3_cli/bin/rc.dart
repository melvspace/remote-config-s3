import 'dart:io';

import 'package:remote_config_s3_cli/remote_config_s3_cli.dart';

void main(List<String> arguments) {
  try {
    run(arguments);
  } catch (error) {
    stderr.writeln('rc: $error');
    exitCode = 1;
  }
}
