import 'dart:typed_data';

import 'package:http/http.dart' as http;

final class FetchException implements Exception {
  const FetchException(this.statusCode);

  final int statusCode;

  @override
  String toString() => 'Config request failed with HTTP $statusCode';
}

typedef Download = ({Uint8List body, String? etag});

Future<Download?> download(
  http.Client client,
  Uri url,
  String? etag, {
  required int maxBytes,
}) async {
  final request = http.Request('GET', url);
  request.headers['Accept'] = 'application/octet-stream';

  if (etag != null) request.headers['If-None-Match'] = etag;

  final response = await client.send(request);

  if (response.statusCode != 200) {
    await response.stream.listen(null).cancel();

    if (response.statusCode == 304 && etag != null) return null;

    throw FetchException(response.statusCode);
  }

  final tooLarge = FormatException('Config exceeds $maxBytes bytes');

  if ((response.contentLength ?? 0) > maxBytes) {
    await response.stream.listen(null).cancel();

    throw tooLarge;
  }

  final body = BytesBuilder(copy: false);

  await for (final chunk in response.stream) {
    if (body.length + chunk.length > maxBytes) throw tooLarge;

    body.add(chunk);
  }

  return (body: body.takeBytes(), etag: response.headers['etag']);
}
