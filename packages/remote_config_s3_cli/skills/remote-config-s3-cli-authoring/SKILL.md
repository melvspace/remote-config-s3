---
name: remote-config-s3-cli-authoring
description: Use remote_config_s3_cli to edit modular YAML schemas and environments, target users with string or regex conditions, validate overrides and experiments, compile or sign binaries, and generate Dart config bindings.
---

# Author remote_config_s3 configs

Find the shared schema, environment files, output paths, and build scripts
before editing. Use the project's existing commands when present. Otherwise
run `dart run remote_config_s3_cli:rc --help` from a package with the CLI
dependency. The executable is `rc` when installed on PATH.

## Edit and check a flag

In a fresh directory, `init` creates `schema.yaml` and `values.yaml`. For
existing projects, pass `--schema` and `--env` explicitly when paths differ.
The following example adds a flag with a Pro override to the starter config.

```sh
config_cli() {
  dart run remote_config_s3_cli:rc "$@"
}

config_cli init
config_cli define quick_export bool false
config_cli condition pro '{field: user.plan, eq: pro}'
config_cli override quick_export pro true
config_cli validate
config_cli evaluate '{user: {plan: pro}}'
config_cli evaluate '{user: {plan: free}}'
config_cli compile --out config.bin
```

Expect `quick_export` to be true for Pro and false for Free. Validate every
affected environment after a shared schema edit. Check both matching and
nonmatching inputs, including overlapping rules when order matters.

- `define` replaces a declaration. Preserve an existing default when changing
  its type. Types are `bool`, `int`, `double`, `string`, `object`, `array`, and
  `json`. Quote numeric-looking strings inside YAML.
- `set KEY VALUE` changes the environment base. The first matching override
  wins, then the base, schema default, and app default. Updating an override
  preserves its position. New overrides append.
- Use dotted paths for nested attributes and list indexes such as `items.0.id`.
  Combine predicates in `all` or `any` lists. Use `versionGte` for semantic
  versions and `gte` for numbers. Time rules such as
  `{before: "2030-01-01T00:00:00Z"}` require an explicit zone.
- For a stable percentage use `{field: user.id, rollout: 10}`. To coordinate
  several parameters, define a shared experiment and reference its variant
  from a named condition.

```yaml
experiments:
  workspace:
    field: user.id
    variants: {classic: 70, focus: 30}
conditions:
  focused:
    experiment: workspace
    variant: focus
values:
  quick_export:
    overrides:
      - {when: focused, value: true}
```

## Match strings

Use `contains`, `notContains`, `startsWith` and `endsWith` for literal text.
Use `matches` or `notMatches` for Dart regex searches. For a whole string,
anchor both ends and preserve backslashes with YAML single quotes, as in
`{field: build, matches: '^release-\d+$'}`. Invalid patterns fail compilation.
Check case differences and missing fields. All six operators are case-sensitive
and return false for missing or non-string attributes, including negative tests.

## Work with modules

Pass the root files to `--schema` and `--env`. Follow each file's `imports`
relative to that file. Both roots and modules accept the same import syntax.

```yaml
imports:
  - {path: auth/schema.yaml, namespace: auth}
  - 'shared/**/*.yaml'
```

- Preserve existing keys by omitting `namespace` when splitting a file.
  Explicit namespaces compose across nested imports. Keep glob matches
  disjoint from explicit imports. Missing matches, repeated files, cycles
  and duplicate declarations fail validation.
- Use qualified keys for existing entries. The CLI finds the owning file.
  To add a key to an imported file, use a root-relative module path, e.g.
  `config_cli define social_login bool false --module auth/schema.yaml`.
  Without `--module`, new entries go in the root.
- Split conditions, experiments and values across environment modules as
  needed. Match the schema's qualified keys. Short condition and experiment
  references resolve locally first, then globally. Attribute paths stay
  unchanged. Check every importing environment after editing shared files.

## Produce artifacts

Run `config_cli generate --out config_values.dart` after schema changes if
the app uses generated bindings. It generates `ConfigValues` with nullable
getters and per-key streams such as `values.auth.socialLogin` and
`values.auth.watchSocialLogin`. Regenerate instead of editing generated code.

For signed releases use `config_cli compile --sign-key "$KEY_FILE" --out signed.bin`.
The key file holds a base64-encoded 32-byte Ed25519 seed. Reuse the release
key and compare `config_cli public-key --sign-key "$KEY_FILE"` with the app's
pinned public key. Never print the seed or use a demo key for a release.
Compilation is local. Publishing is a separate action.
