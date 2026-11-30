# Command reference

All commands share:

```text
devkit <command> [arguments]
  -h, --help
  -V, --version
      --verbose
      --quiet
```

Typical exit codes:

| Code | Meaning |
|------|---------|
| `0` | Success |
| `64` | Invalid usage (bad args / missing prerequisites) |
| `1` | Execution failure (tools, refused overwrite, analysis, …) |

---

## `create`

Create a Flutter application with DevKit overlays. Material by default;
pass `--chico` (or `--chico-ui` / `--chico-kit` / `--chico-services`) to opt in.

```bash
devkit create shop_app --architecture clean --state bloc --no-interactive
devkit create shop_app --chico --no-interactive
devkit create shop_app --di riverpod --locales en,fr --no-interactive
devkit create shop_app --output ../apps/shop_app --org com.acme --no-example-feature
```

Notable flags (full table in [CREATE_APP.md](CREATE_APP.md)):

| Flag | Notes |
|------|--------|
| `--chico` | Opt in to ui + kit + services |
| `--di` | `get_it` (default), `riverpod`, `manual` |
| `--localization` / `--locales` | gen-l10n ARB setup (default on / `en`) |
| `--routing` | `go_router` (default) or `navigator` |
| `--platforms` | Comma-separated Flutter platforms (default `android,ios,web`) |

---

## `adopt`

Bring an **existing** Flutter app into the DevKit stack matrix (config + anchors).
Does **not** replace a Home page that lacks DevKit markers.

```bash
devkit adopt --architecture clean --state bloc --routing go_router --di get_it
devkit adopt --dry-run
devkit adopt --force   # overwrite .chico/devkit.yaml
```

Requires `pubspec.yaml` with a `flutter:` section. Creates missing
`feature_routes` / DI / `AppRouter` / Home scaffolds; refuses if existing files
are missing expected markers.

---

## `generate`

```bash
devkit generate <type> <name> [flags]
```

**Types:** `feature`, `model`, `widget`, `screen`, `bloc`, `cubit`, `provider`,
`repository`, `service`, `enum`, `extension`, `test`, `api`, `auth`

Shared flags:

| Flag | Meaning |
|------|---------|
| `--dry-run` | Plan only; write nothing |
| `-f`, `--force` | Allow overwrite (backups when configured) |
| `--sync` | Refresh unchanged generate-manifest files (preserves custom regions) |
| `--tests` / `--no-tests` | Toggle companion tests (default on) |
| `--architecture` | `clean` \| `feature_first` \| `layered` |
| `--state` | `bloc` \| `cubit` \| `riverpod` \| `provider` |
| `--feature` | Place output inside a feature |
| `--add-missing-chico` | Add missing Chico deps for UI gens (never on dry-run) |
| `--spec` | OpenAPI path (`api`, or `feature` one-shot client+wire) |
| `--from-api` | Wire feature to existing `lib/api/<name>/generated` |
| `--api-name` | API client name when using feature `--spec` |
| `--ui` | Include login UI + route guard (`auth session`) |

Full examples: [GENERATOR_GUIDE.md](GENERATOR_GUIDE.md)

---

## `config`

Manage `.chico/devkit.yaml`.

```bash
devkit config init --name shop_app
devkit config show
devkit config show --json
devkit config path
devkit config set project.architecture feature_first
devkit config set flutter.state_management cubit
```

Schema: [CONFIGURATION.md](CONFIGURATION.md)

---

## `doctor`

```bash
devkit doctor
devkit doctor --json
devkit doctor --fix          # show plan, ask confirmation
devkit doctor --fix --yes     # apply safe fixes, then re-inspect
```

Safe fixes include creating missing config, `analysis_options.yaml`, and `test/`.
After `--fix`, the report shows **issues fixed** vs **remaining**.

When `.chico/generate_manifest.yaml` exists, doctor also reports
`generate.manifest_drift` (low) for generated files whose on-disk hash no longer
matches the manifest — use `generate … --sync` (region-safe) or `--force`.

---

## `release`

Consumer-app release pack (signing / AAB / CI stubs — no store upload).

```bash
devkit release init
devkit release init --signing-only
devkit release doctor
devkit release build
devkit release build --flavor prod --env prod
```

| Subcommand | Meaning |
|------------|---------|
| `init` | Android `key.properties.example` + gradle signing, consumer GitHub Actions, Fastlane/store stubs |
| `doctor` | Advisory checks for signing props / CI stubs |
| `build` | `flutter build appbundle --release` (fail-closed without `android/key.properties`) |

---

## `analyze` / `format` / `test` / `clean`

```bash
devkit analyze
devkit format
devkit test
devkit clean
```

These wrap Flutter/Dart tooling for the current project.

---

## `add`

Add one Chico package to an existing app.

```bash
devkit add chico_ui
devkit add chico_kit --version "^1.4.0"
devkit add chico_services --bootstrap --force
```

| Flag | Meaning |
|------|---------|
| `--version` | Pub constraint override |
| `--bootstrap` / `--no-bootstrap` | Write `lib/core/chico_bootstrap.dart` |
| `-f`, `--force` | Overwrite bootstrap |

---

## `setup`

Configure the Chico stack (ui + kit + services by default).

```bash
devkit setup chico
devkit setup chico --force
```

---

## `upgrade`

Update DevKit-managed Chico constraints, or refresh DevKit scaffold anchors.

```bash
devkit upgrade --dry-run
devkit upgrade
devkit upgrade scaffolds --dry-run
devkit upgrade scaffolds
```

`upgrade scaffolds` recreates missing `feature_routes` / `feature_registrations`
stubs and reports manifest drift (use `generate … --sync` for generated code).

---

## `list`

```bash
devkit list
devkit list commands
devkit list generators
```
