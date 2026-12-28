import 'dart:io';
import 'dart:typed_data';

import 'src/cache.dart';

final class FileConfigCache implements ConfigCache {
  const FileConfigCache(this.file);

  final File file;

  @override
  Future<Uint8List?> read() async {
    if (!await file.exists()) return null;

    return file.readAsBytes();
  }

  @override
  Future<void> write(Uint8List bytes) async {
    await file.parent.create(recursive: true);
    final directory = await file.parent.createTemp('.config-');

    try {
      final temp = File('${directory.path}/data');
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(file.path);
    } finally {
      await directory.delete(recursive: true);
    }
  }
}
