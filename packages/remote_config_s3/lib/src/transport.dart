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
  String? etag,
) async {
  final response = await client.get(
    url,
    headers: {
      'Accept': 'application/octet-stream',
      if (etag != null) 'If-None-Match': etag,
    },
  );

  if (response.statusCode == 304 && etag != null) {
    return null;
  }

  if (response.statusCode != 200) {
    throw FetchException(response.statusCode);
  }

  return (body: response.bodyBytes, etag: response.headers['etag']);
}
