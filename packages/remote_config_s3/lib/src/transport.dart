import 'dart:async';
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
  Duration timeout = const Duration(seconds: 15),
}) {
  final abort = Completer<void>();
  final request = http.AbortableRequest(
    'GET',
    url,
    abortTrigger: abort.future,
  );
  request.headers['Accept'] = 'application/octet-stream';

  if (etag != null) request.headers['If-None-Match'] = etag;

  StreamIterator<List<int>>? reader;

  Future<Download?> receive() async {
    final response = await client.send(request);

    if (abort.isCompleted || response.statusCode != 200) {
      await response.stream.listen(null).cancel();

      if (abort.isCompleted || response.statusCode == 304 && etag != null) {
        return null;
      }

      throw FetchException(response.statusCode);
    }

    final tooLarge = FormatException('Config exceeds $maxBytes bytes');

    if ((response.contentLength ?? 0) > maxBytes) {
      await response.stream.listen(null).cancel();

      throw tooLarge;
    }

    final body = BytesBuilder(copy: false);
    final chunks = StreamIterator(response.stream);
    reader = chunks;

    while (await chunks.moveNext()) {
      if (body.length + chunks.current.length > maxBytes) {
        await chunks.cancel();

        throw tooLarge;
      }

      body.add(chunks.current);
    }

    return (body: body.takeBytes(), etag: response.headers['etag']);
  }

  return receive().timeout(
    timeout,
    onTimeout: () {
      abort.complete();
      unawaited(reader?.cancel());

      throw TimeoutException('Config download timed out', timeout);
    },
  );
}
