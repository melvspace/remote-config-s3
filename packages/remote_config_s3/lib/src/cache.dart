import 'dart:typed_data';

abstract interface class ConfigCache {
  Future<Uint8List?> read();
  Future<void> write(Uint8List bytes);
}
