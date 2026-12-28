import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:remote_config_s3/remote_config_s3.dart';

const demoAsset = 'config/demo.bin';

enum SourceKind { asset, url, file }

typedef Selection = ({String name, ConfigSource source});

Future<Selection?> selectSource(SourceKind kind, String address) async {
  switch (kind) {
    case SourceKind.asset:
      return (
        name: 'demo.bin',
        source: ConfigSource.loader(() => rootBundle.load(demoAsset)),
      );
    case SourceKind.file:
      final file = await FilePicker.pickFile();

      if (file == null) return null;

      return (name: file.name, source: ConfigSource.loader(file.readAsBytes));
    case SourceKind.url:
      final uri = Uri.tryParse(address.trim());

      if (uri == null ||
          !['https', 'http'].contains(uri.scheme) ||
          uri.host.isEmpty) {
        throw const FormatException('Enter an HTTP or HTTPS URL.');
      }

      return (name: '${uri.origin}${uri.path}', source: ConfigSource.url(uri));
  }
}
