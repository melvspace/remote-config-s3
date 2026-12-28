import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:msgpack_codec/msgpack_codec.dart';

const _header = [0x52, 0x43, 0x46, 1];
const _digestLength = 32;

Uint8List encodeBinary(Object data) {
  final payload = msgPack.encode(data);

  return (BytesBuilder(copy: false)
        ..add(_header)
        ..add(sha256.convert(payload).bytes)
        ..add(payload))
      .takeBytes();
}

Object? decodeBinary(Uint8List bytes) {
  final offset = _header.length + _digestLength;

  if (bytes.length <= offset || !_matches(bytes, _header)) {
    throw const FormatException('Invalid config header or unsupported version');
  }

  final payload = Uint8List.sublistView(bytes, offset);
  final digest = sha256.convert(payload).bytes;

  if (!_matches(Uint8List.sublistView(bytes, _header.length), digest)) {
    throw const FormatException('Config checksum mismatch');
  }

  try {
    return msgPack.decode(payload);
  } on MsgpackFormatException catch (error) {
    throw FormatException(error.message);
  }
}

bool _matches(Uint8List bytes, List<int> prefix) {
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) {
      return false;
    }
  }

  return true;
}
