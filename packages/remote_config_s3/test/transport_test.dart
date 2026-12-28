import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:remote_config_s3/src/transport.dart';
import 'package:test/test.dart';

void main() {
  final url = Uri.parse('https://example.com/flags.bin');

  test('preserves non-text bytes and preserves quoted ETags', () async {
    final client = MockClient((request) async {
      expect(request.headers.containsKey('If-None-Match'), isFalse);

      return http.Response.bytes(
        [0, 255, 128],
        200,
        headers: {'etag': '"v1"'},
      );
    });

    final result = await download(
      client,
      url,
      null,
    );

    expect(result?.body, [0, 255, 128]);
    expect(result?.etag, '"v1"');
  });

  test('accepts 304 only when a validator was supplied', () async {
    final client = MockClient((request) async {
      expect(request.headers['If-None-Match'], '"v1"');

      return http.Response('', 304);
    });

    final result = await download(
      client,
      url,
      '"v1"',
    );

    expect(result, isNull);

    final invalid = MockClient((_) async => http.Response('', 304));

    await expectLater(
      download(
        invalid,
        url,
        null,
      ),
      throwsA(isA<FetchException>()),
    );
  });
}
