import 'dart:typed_data';

import 'package:remote_config_s3/src/binary.dart';
import 'package:test/test.dart';

void main() {
  test('round trips scalar types and Unicode through a byte view', () {
    final values = {
      'data': [true, -1, 0.125, 'こんにちは', 10000000000],
    };
    final encoded = encodeBinary(values);
    final buffer = Uint8List.fromList([0, ...encoded]);

    expect(decodeBinary(Uint8List.sublistView(buffer, 1)), values);
    expect(encodeBinary(values), encoded);
  });

  test('rejects unknown versions, corruption and incomplete files', () {
    final bytes = encodeBinary({'enabled': true});

    for (final index in [0, 3, 10, bytes.length - 1]) {
      final damaged = Uint8List.fromList(bytes);
      damaged[index] ^= 1;

      expect(() => decodeBinary(damaged), throwsFormatException);
    }

    expect(() => decodeBinary(Uint8List(0)), throwsFormatException);
  });
}
