<img src="assets/icon.svg" width="64" height="64" alt="">

# remote-config-s3

Ship feature flags, experiments, and typed settings as a single binary file.
The [Dart CLI](packages/remote_config_s3_cli) compiles YAML locally. The
[Dart and Flutter client](packages/remote_config_s3) fetches the binary and
evaluates conditions on the device. Host it on S3, a CDN, or any HTTP server,
or bundle it with your app. You control publishing, fetching, and activation.

## Try it locally

Use Dart 3.11 or newer (below 4.0) for the workspace. Run these commands from the repository root.
The shell function is shorthand for the workspace CLI.

```sh
dart pub get
config_cli() {
  dart run remote_config_s3_cli:rc "$@"
}

config_cli init
config_cli define export_limit int 10
config_cli condition pro '{field: user.plan, eq: pro}'
config_cli override export_limit pro 100
config_cli validate
config_cli evaluate '{user: {plan: pro}}'
config_cli compile
```

`init` creates `schema.yaml` and `values.yaml`
in the current directory and preserves existing files. In a fresh checkout,
`evaluate` prints `{"welcome":"Hello","new_ui":false,"export_limit":100}`.
The last command writes `config.bin` locally. Nothing is uploaded.

Save the following as `example.dart` in the repository root and run
`dart run example.dart`. The app sees its own default until activation.

```dart
import 'dart:io';

import 'package:remote_config_s3/remote_config_s3.dart';

Future<void> main() async {
  final config = RemoteConfig(
    defaults: {'export_limit': 5},
    attributes: {
      'user': {'plan': 'pro'},
    },
  );

  try {
    await config.fetch(
      source: ConfigSource.loader(File('config.bin').readAsBytes),
    );
    print(config.getInt('export_limit')); // 5
    print(config.pendingValues?['export_limit']); // 100

    config.activate();
    print(config.getInt('export_limit')); // 100

    config.setAttributes({
      'user': {'plan': 'free'},
    });
    print(config.getInt('export_limit')); // 10
  } finally {
    config.dispose();
  }
}
```

## Load a config in your app

For a sibling app, add a path dependency to its `pubspec.yaml`. Adjust the
path relative to that file and run `dart pub get` or `flutter pub get`.

```yaml
dependencies:
  remote_config_s3:
    path: ../remote-config-s3/packages/remote_config_s3
```

Import `package:remote_config_s3/remote_config_s3.dart`. For HTTP, replace
the example URL with the address of your compiled binary.

```dart
final config = RemoteConfig(
  url: Uri.parse('https://cdn.example.com/config.bin'),
  defaults: {'new_ui': false},
);

await config.fetchAndActivate();
final enabled = config.getBool('new_ui');
```

For a Flutter asset, declare `assets/config.bin` under `flutter.assets` in
your app and import `package:flutter/services.dart`. You can use this as a
startup fallback on the same client before fetching from the URL.

```dart
await config.fetchAndActivate(
  source: ConfigSource.loader(() => rootBundle.load('assets/config.bin')),
);
```

- `fetch()` validates and stages a snapshot. Inspect `pendingValues` and call
  `activate()` at a safe point, such as between screens.
- `fetchAndActivate()` does both immediately. Fetch errors propagate to the
  caller and leave the last valid active and staged snapshots intact.
- `setAttributes()` replaces the full attribute map and re-evaluates locally.
  Call `dispose()` when the client is no longer needed.
- HTTP requests reuse ETags when available. The defaults are a 15-second
  timeout and an 8 MiB download limit. The client never polls automatically.

## Author a config

The shared `schema.yaml` declares parameter types and optional defaults.
Each environment supplies its own conditions, experiments, and values.
Here is a complete pair of files for an export feature.

```yaml
# schema.yaml
parameters:
  export_limit:
    type: int
    default: 10
  toolbar:
    type: object
    default: {title: Files, actions: [search, share]}
  quick_export:
    type: bool
```

```yaml
# values.yaml
experiments:
  export_flow:
    field: user.id
    variants: {control: 70, treatment: 30}

conditions:
  pro:
    field: user.plan
    eq: pro
  eligible:
    all:
      - {field: app.version, versionGte: "2.0.0"}
      - {experiment: export_flow, variant: treatment}

values:
  export_limit:
    base: 20
    overrides:
      - {when: pro, value: 100}
  quick_export:
    base: false
    overrides:
      - {when: eligible, value: true}
  toolbar:
    overrides:
      - when: eligible
        value: {title: Files, actions: [search, share, export]}
```

**Resolution order** is the first matching override, environment base,
schema default, then Dart default. Omit a key from `values` to inherit its
default. Use `get<T>()` for nullable lookups. The scalar convenience getters
fall back to `false`, `0`, `0.0`, or an empty string when no matching value exists.

Supported types are `bool`, `int`, `double`, `string`, `object`, `array`, and
`json`. Use `json` for a parameter that can hold either an object or an array.
Read structured values with `getObject()` or `getArray()`.

### Targeting

| Condition | Example |
| --- | --- |
| Equality | `{field: user.plan, eq: pro}` |
| Membership | `{field: items.0.id, in: [a, b]}` |
| Contains a substring | `{field: channel, contains: beta}` |
| Excludes a substring | `{field: user.email, notContains: '+test'}` |
| Prefix | `{field: locale, startsWith: 'en-'}` |
| Suffix | `{field: user.email, endsWith: '@example.com'}` |
| Regex match | `{field: build, matches: '^release-\d+$'}` |
| Regex exclusion | `{field: build, notMatches: '-rc\d+$'}` |
| Numeric comparison | `{field: score, gte: 100}` |
| Version comparison | `{field: app.version, versionLt: "3.0.0"}` |
| Stable 10% rollout | `{field: user.id, rollout: 10}` |
| Experiment assignment | `{experiment: export_flow, variant: treatment}` |
| Time window start | `{atOrAfter: "2030-01-01T00:00:00Z"}` |
| Time window end | `{before: "2030-02-01T00:00:00Z"}` |

Combine rules with nested `all` and `any` lists. Dotted paths traverse maps
and zero-based list indexes. A missing path does not match. If the root is
absent, the client also checks for a literal dotted key.

All six string operators are case-sensitive. Missing or non-string fields
fail even the negative checks. The first four use literal text. `matches`
and `notMatches` use Dart's `RegExp.hasMatch`, which searches anywhere in the
string. Anchor a pattern with `^` and `$` for a whole-string match. Use YAML
single quotes to preserve backslashes. Invalid patterns fail compilation.

Use a stable, nonempty string ID for rollouts and experiments. Reuse an
experiment across parameters to keep their assignments consistent.
`config.variant('export_flow')` returns the assigned name or `null` if
there is no assignment.

Time conditions accept `before`, `after`, and inclusive `atOrAfter`. Include
a time zone in each timestamp. The client re-evaluates active values at
the boundary and notifies subscribers without fetching again.

### Maintain multiple environments

After saving both YAML examples above, create a staging environment, edit it, and compile
it independently. Use `--schema` to select a different schema file.

```sh
config_cli init --env staging.yaml
config_cli set export_limit 50 --env staging.yaml
config_cli evaluate --env staging.yaml
config_cli compile --env staging.yaml --out staging.bin
config_cli compile --env values.yaml --out production.bin
config_cli --help
```

## Generate getters and subscribe to changes

```sh
config_cli generate --schema schema.yaml --out config_values.dart
```

Import `config_values.dart` beside your app code. The generated wrapper
uses the same client as dynamic lookups. Regenerate it after schema changes.

```dart
final values = ConfigValues(config);
print(values.exportLimit);

final subscription = values.watchExportLimit.listen(print);
// The dynamic equivalent is config.watch<int>('export_limit').

// When the screen closes
await subscription.cancel();
```

A per-key stream emits the current value followed by distinct updates.
Use `config.changes` to listen for updates to the whole resolved map.

## Split configs into modules

Keep one schema and one environment entry point. In this example, the
schema imports a namespaced authentication module and a group of shared
parameters. Save each block at the path in its first line.

```yaml
# config/schema.yaml
imports:
  - {path: auth/schema.yaml, namespace: auth}
  - 'shared/**/*.yaml'
```

```yaml
# config/auth/schema.yaml
parameters:
  social_login: {type: bool, default: false}
```

```yaml
# config/shared/support.yaml
parameters:
  help_url: {type: string, default: 'https://example.com/help'}
```

```yaml
# config/prod.yaml
imports:
  - {path: auth/prod.yaml, namespace: auth}
```

```yaml
# config/auth/prod.yaml
conditions:
  staff:
    all:
      - {field: user.email, endsWith: '@example.com'}
      - {field: user.email, notContains: '+test'}
values:
  social_login:
    overrides:
      - {when: staff, value: true}
```

Run the CLI against the entry points. The first evaluation returns
`true` for `auth.social_login`. The second falls back to `false`.
The unnamespaced `help_url` keeps its original key.

```sh
prod_cli() {
  config_cli --schema config/schema.yaml --env config/prod.yaml "$@"
}

prod_cli validate
prod_cli evaluate '{user: {email: "alex@example.com"}}'
prod_cli evaluate '{user: {email: "alex+test@example.com"}}'
prod_cli compile --out prod.bin
prod_cli generate --out prod_values.dart
```

Import `prod_values.dart` and wrap the client that loaded `prod.bin`.

```dart
final values = ConfigValues(config);
print(values.auth.socialLogin);
print(config.getBool('auth.social_login'));
final updates = values.auth.watchSocialLogin;
```

### Import and edit rules

- Resolve each import relative to the file containing it. Modules can
  import other modules. Glob matches load in sorted order. Unmatched
  patterns, repeated files, cycles and duplicate keys in a section fail
  validation.
- Namespaces compose. A `login` module under `auth` produces keys like
  `auth.login.enabled`. Adding a namespace changes runtime keys. Omit it
  when moving existing parameters without renaming them.
- Environment modules can declare conditions, experiments and values.
  A short `when` or `experiment` name resolves in the current namespace
  first, then at the root. Use a qualified name for another namespace.
  Attribute paths such as `user.email` stay unchanged.
- The CLI edits existing entries in their declaring file. New entries
  go in the root by default. Use `--module` with an already imported
  file, relative to the schema or environment entry point.

```sh
prod_cli define max_attempts int 3 --module auth/schema.yaml
prod_cli set auth.max_attempts 5 --module auth/prod.yaml
prod_cli set auth.max_attempts 6
prod_cli validate
```

Regenerate bindings after schema edits and recompile each affected
environment. The app only needs one binary per environment.

## Persist the active config

On Dart VM or Flutter mobile and desktop, import `dart:io` and
`package:remote_config_s3/file_cache.dart`. Choose a writable app directory
and a separate cache file per environment.

```dart
final cache = FileConfigCache(File('cache/active.bin'));
await config.restoreFrom(cache);

if (await config.fetchAndActivate()) {
  await config.saveTo(cache);
}
```

Cache operations are explicit. Only the active binary is saved. Restoring
evaluates it against the current attributes. Implement `ConfigCache.read`
and `write` for other storage backends, as in the
[Flutter browser cache](apps/example/lib/demo/model.dart).

## Sign a release

Use a private base64-encoded 32-byte Ed25519 seed file. Generate it once
and keep it outside the repository. The following shell commands use
OpenSSL and refuse to overwrite an existing seed.

```sh
key="$HOME/.remote-config.seed"
(umask 077 && set -C && openssl rand -base64 32 > "$key")
config_cli public-key --sign-key "$key"
config_cli compile --sign-key "$key" --out signed.bin
```

Pin the printed public key in the app. Import `dart:convert` for
`base64Decode`. Use the same seed for subsequent releases.

```dart
final config = RemoteConfig(
  url: Uri.parse('https://cdn.example.com/signed.bin'),
  publicKey: base64Decode('REPLACE_WITH_PRINTED_PUBLIC_KEY'),
);
await config.fetchAndActivate();
```

With a pinned key, the client rejects unsigned, modified, and incorrectly
signed binaries, including cached and bundled copies. Signing does not
hide values. Keep secrets and authorization decisions out of client config.

## Run the Flutter example

From the repository root, rebuild the bundled assets and generated getters,
then start the [example app](apps/example) in Chrome.

```sh
dart pub get
dart run tool/rebuild_demo.dart
cd apps/example
flutter pub get
flutter run -d chrome
```

**Playground** compares active and staged values from an asset, URL, or file.
**Live demo** shows experiment assignments, signature rejection, browser
storage, and a 10-second offer. The [rebuild script](tool/rebuild_demo.dart)
uses a public test seed. Never use that seed for a release.
