---
name: remote-config-s3-cli-authoring
description: Use remote_config_s3_cli to edit modular YAML schemas and environments, declare typed attributes, target nested objects and arrays, validate overrides and experiments, compile or sign binaries, and generate Dart config bindings.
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
  from a named condition. Declare the ID as a string first. For the starter
  schema run `config_cli attribute user.id string` before using this example.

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

## Declare targeting inputs

Inspect the app's input map before choosing paths. The SDK supplies no
automatic fields. Keep `attributes` beside `parameters` in the schema.
Omitting the section permits arbitrary paths. Even an empty section enables
strict validation. When migrating, add all paths used by conditions and
experiments across environments in one edit. CLI edits validate before saving.

Use `string`, `bool`, `int` or `double` for leaves. Use `object` with
`properties` and `array` with `items` recursively. Use dotted shorthand
or an explicit object for each root. Avoid declaring both `user` and
`user.id`. A dotted index declares a specific path. Use an explicit array
for arbitrary indexes, list operators and generated Dart lists.

```yaml
attributes:
  user.id: {type: string}
  orders:
    type: array
    items:
      type: object
      properties:
        paid: {type: bool}
        total: {type: double}
        tags: {type: array, items: {type: string}}
```

For individual edits use `config_cli attribute custom.level int` or
`config_cli attribute custom.tags '{type: array, items: {type: string}}'`.
A YAML declaration replaces the whole entry. Preserve any `description`
and `metadata`. Remove references before `config_cli remove attribute PATH`.
Module namespaces never prefix attribute paths. Declare shared paths once.

## Match structured data

Use `some` with one nested `all` when the same item must satisfy every
test. Two separate `some` rules can match different orders.

```yaml
conditions:
  paid_offer:
    field: orders
    some:
      all:
        - {field: item.paid, eq: true}
        - {field: item.total, between: [10, 100]}
        - {field: item.tags, containsAny: [beta, preview]}
```

- Inside `some`, `every` and `none`, use `item` for a scalar or `item.key`
  for a property. A missing list fails all three. An empty list passes
  `every` and `none`. Test a split match across two items.
- Use `containsAny`, `containsAll` or `containsNone` with a nonempty list.
  Reserve `contains` for substrings. Use `hasKey` for an object property.
- Use `isEmpty: true` or `length: {gte: 2}` on strings, objects or arrays.
  Length accepts `eq`, `neq`, `lt`, `lte`, `gt` or `gte` and a nonnegative integer.
- `eq` and `neq` compare nested values including array order. `in` and
  `notIn` compare against a nonempty list of candidates. Missing fields
  fail these comparisons. `exists: false` matches missing or null values.
  `not` negates a whole rule, including a failed missing-field lookup.
- `between` includes both numeric endpoints. Use `versionNeq` for semantic
  version inequality. Confirm deployed clients support any new operators
  before publishing a binary that uses them.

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
`values.auth.watchSocialLogin`. With declared attributes it also emits
`ConfigAttributes`, nested classes and typed lists. Check the generated
names and run the consuming app's analyzer and tests after changes.
Regenerate instead of editing generated code.

For signed releases use `config_cli compile --sign-key "$KEY_FILE" --out signed.bin`.
The key file holds a base64-encoded 32-byte Ed25519 seed. Reuse the release
key and compare `config_cli public-key --sign-key "$KEY_FILE"` with the app's
pinned public key. Never print the seed or use a demo key for a release.
Compilation is local. Publishing is a separate action.
