---
name: remote-config-s3-client
description: Integrate remote_config_s3 into a Dart or Flutter app. Use for fetching compiled configs, evaluating feature flags and experiments, supplying typed attributes and nested lists, using namespaced getters and streams, verifying signatures, or restoring cached configs.
---

# Use remote_config_s3 in an app

Inspect the app's config owner, schema, and generated bindings first. Reuse its
client and state management. Keep one client per environment and call
`dispose()` when its owner shuts down.

## Load and activate

Use the compiled binary. YAML is an input to the separate
`remote_config_s3_cli` package. The client evaluates rules locally.

```dart
import 'package:remote_config_s3/remote_config_s3.dart';

Future<void> refresh(RemoteConfig config, Uri url) async {
  await config.fetch(source: ConfigSource.url(url));

  if (config.hasPendingChanges) {
    config.activate();
  }
}
```

- Supply a default `url` at construction for repeated `fetch()` calls. Use
  `fetchAndActivate()` when immediate updates are safe. For a stable screen,
  fetch first and activate at a suitable transition. A 304 can leave a
  previously staged snapshot pending.
- For Flutter assets use `ConfigSource.loader(() => rootBundle.load(assetPath))`
  with `package:flutter/services.dart`. For files use
  `ConfigSource.loader(file.readAsBytes)`. Both work without a URL.
- Handle fetch errors at the app boundary. Keep using the active values.
  Fetching is app-controlled. Time conditions re-evaluate automatically.
- If the release is signed, supply the trusted 32-byte Ed25519 public key
  as `publicKey` at construction. Decode base64 with `base64Decode`. All
  sources, including caches and fallback assets, must verify with that key.
  Keep signing seeds out of client code.

## Supply targeting attributes

Read the root schema and the generated file. The app supplies every input,
including versions, IDs and custom data. Pass app fallbacks as `defaults`.
Use a stable nonempty string for a rollout or experiment ID. Read an
assignment with `config.variant('workspace')`.

When the schema declares `attributes`, regenerate the bindings with the
project's CLI command. Import the generated file alongside the SDK.
For a `user.id` string and an array of `projects` with a string `role` and
string list `tags`, construct the full input together.

```dart
const attributes = ConfigAttributes(
  user: ConfigAttributesUser(id: 'user-42'),
  projects: [
    ConfigAttributesProjectsItem(role: 'owner', tags: ['beta']),
  ],
);

config.setAttributes(attributes.toMap());
```

- Use `RemoteConfig(attributes: attributes.toMap())` at construction.
  For schemas without declarations, pass a map of nested maps and lists.
- Generated fields are optional. `toMap()` omits unset fields, preserves
  original keys and serializes list items. Use an empty list for a known
  empty collection. Omit the field for unknown data.
- `setAttributes()` replaces the whole map and re-evaluates locally.
  Keep unchanged fields and clear previous account data on sign-out.
  Schema validation runs during compilation. The client does not enforce
  the declared types on raw input maps.
- Test missing, empty and populated collections. A missing array fails
  `some`, `every` and `none`. An empty array passes `every` and `none`.
  Verify the deployed SDK understands new operators before rollout.

## Resolve values

Prefer existing generated getters when available. Otherwise use
`config.get<bool>('new_ui')` to distinguish a missing flag from false.
`getBool`, `getInt`, `getDouble`, and `getString` return scalar fallbacks.
`getObject` and `getArray` return nullable structured values.

`config.watch<bool>('new_ui')` emits the current value and distinct updates.
Use `config.changes` for the whole resolved map. Cancel owned subscriptions.

## Consume modular configs

Imports are compiled into one binary per environment. Load it once. For a
schema module imported as `auth`, read its `social_login` flag with
`ConfigValues(config).auth.socialLogin` or `config.get<bool>('auth.social_login')`.
The corresponding streams are `values.auth.watchSocialLogin` and
`config.watch<bool>('auth.social_login')`. Use qualified experiment names
such as `config.variant('auth.login_flow')`. Only explicit import namespaces
create nested parameter groups. Regenerate from the root schema after changes.

Keep targeting attributes independent of the namespace. For a rule on
`user.email`, pass `{'user': {'email': 'alex@example.com'}}`. Literal and
regex checks are case-sensitive. Missing or non-string attributes fail
even `notContains` and `notMatches`. Test those cases when a signed-out
user has no email.

## Persist explicitly

Restore with `await config.restoreFrom(cache)` before staging a new snapshot.
Use `await config.saveTo(cache)` after activation. It saves the active binary
and restores it against the current attributes. Keep cache keys separate per
environment. On the VM use `FileConfigCache` from
`package:remote_config_s3/file_cache.dart`. For web or custom storage implement
`ConfigCache.read()` and `write(Uint8List bytes)`.

Test defaults before activation, an attribute change without another fetch,
and a failed refresh with a usable active config. Use a loader returning
compiled fixture bytes to keep tests offline.
