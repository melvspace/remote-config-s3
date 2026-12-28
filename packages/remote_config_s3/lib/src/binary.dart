import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pinenacl/ed25519.dart'
    show SigningKey, SignedMessage, VerifyKey, Signature;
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

const _signedHeader = [0x52, 0x43, 0x53, 1];

Uint8List signConfig(Uint8List bytes, Uint8List seed) {
  final key = SigningKey.fromSeed(seed);
  final signed = key.sign(bytes);

  return Uint8List.fromList([..._signedHeader, ...signed]);
}

Uint8List verifyConfig(Uint8List bytes, Uint8List? publicKey) {
  if (publicKey == null) return bytes;

  if (bytes.length <= _signedHeader.length + Signature.signatureLength ||
      !_matches(bytes, _signedHeader)) {
    throw const FormatException('Expected an Ed25519 signed config');
  }

  final signed = SignedMessage.fromList(
    signedMessage: Uint8List.sublistView(bytes, _signedHeader.length),
  );

  try {
    VerifyKey(publicKey).verifySignedMessage(signedMessage: signed);
  } on Exception {
    throw const FormatException('Invalid config signature');
  }

  return Uint8List.fromList(signed.message);
}
