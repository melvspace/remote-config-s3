import 'dart:async';
import 'dart:typed_data';

sealed class ConfigSource {
  const ConfigSource();

  const factory ConfigSource.url(Uri uri) = UrlSource;
  const factory ConfigSource.loader(FutureOr<TypedData> Function() read) =
      LoaderSource;
}

final class UrlSource extends ConfigSource {
  const UrlSource(this.uri);

  final Uri uri;
}

final class LoaderSource extends ConfigSource {
  const LoaderSource(this.read);

  final FutureOr<TypedData> Function() read;
}
