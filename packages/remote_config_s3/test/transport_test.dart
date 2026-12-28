import 'dart:async';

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
      maxBytes: 3,
    );

    expect(result?.body, [0, 255, 128]);
    expect(result?.etag, '"v1"');
  });

  test(
    'cancels oversized and error responses without waiting for the body',
    () async {
      for (final status in [200, 500]) {
        var canceled = false;
        final body = StreamController<List<int>>(
          onCancel: () => canceled = true,
        );
        addTearDown(body.close);

        final client = MockClient.streaming((request, stream) async {
          return http.StreamedResponse(
            body.stream,
            status,
            contentLength: 100,
          );
        });

        await expectLater(
          download(
            client,
            url,
            null,
            maxBytes: 3,
          ),
          status == 200
              ? throwsFormatException
              : throwsA(isA<FetchException>()),
        );
        expect(canceled, isTrue);
      }
    },
  );

  test('accepts 304 only when a validator was supplied', () async {
    final client = MockClient((request) async {
      expect(request.headers['If-None-Match'], '"v1"');

      return http.Response('', 304);
    });

    final result = await download(
      client,
      url,
      '"v1"',
      maxBytes: 3,
    );

    expect(result, isNull);

    final invalid = MockClient((_) async => http.Response('', 304));

    await expectLater(
      download(
        invalid,
        url,
        null,
        maxBytes: 3,
      ),
      throwsA(isA<FetchException>()),
    );
  });
}
