#!/usr/bin/env bash
# Refuses a Shorebird patch whose changes need a full Play release: the
# database (schema, migrations), native code, bundled assets, updater config, dependencies and
# the Dart/Flutter environment.
#
#   tool/shorebird_patch_guard.sh BASE_REF PATCH_REF   checks git refs
#   tool/shorebird_patch_guard.sh --self-test           checks the rules
#
# Prints "A full release is needed: <files>" and exits 1 when refused.
set -euo pipefail

# needs_release FILE: true when FILE's change cannot ship as a patch.
needs_release() {
  case "$1" in
    lib/src/data/database/* | drift_schemas/* | */drift_schemas/* | \
      *.drift | *migration* | android/* | ios/* | assets/* | shorebird.yaml | pubspec.lock) return 0 ;;
  esac
  return 1
}

# pubspec_sections OLD NEW: true when pubspec.yaml's dependencies,
# dev_dependencies, dependency_overrides, environment or Flutter settings differ.
pubspec_sections() {
  local pick='/^(dependencies|dev_dependencies|dependency_overrides|environment|flutter):/{on=1; print; next}
    /^[^[:space:]#]/{on=0}
    on {print}'
  [ "$(printf '%s\n' "$1" | awk "$pick")" != "$(printf '%s\n' "$2" | awk "$pick")" ]
}

# check FILES OLD_PUBSPEC NEW_PUBSPEC: prints the refusal, returns 1.
check() {
  local files="$1" old="$2" new="$3" blocked=() file
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    if needs_release "$file"; then
      blocked+=("$file")
    elif [ "$file" = pubspec.yaml ] && pubspec_sections "$old" "$new"; then
      blocked+=("pubspec.yaml (dependencies, environment or Flutter configuration)")
    fi
  done <<<"$files"
  if [ "${#blocked[@]}" -gt 0 ]; then
    echo "A full release is needed: ${blocked[*]}"
    return 1
  fi
  echo "Patch-safe: no database, native, asset, dependency or environment changes."
}

self_test() {
  local base='name: app
version: 1.0.0+1
environment:
  sdk: ^3.9.0
dependencies:
  http: ^1.0.0
flutter:
  assets:
    - a/'
  local fails=0
  expect() { # expect WANT(0|1) DESCRIPTION FILES [NEW_PUBSPEC]
    local got=0
    check "$3" "$base" "${4:-$base}" >/dev/null || got=1
    if [ "$got" != "$1" ]; then echo "self-test FAILED: $2"; fails=1; fi
  }
  expect 0 'Dart fix' 'lib/src/features/home/home_screen.dart'
  expect 0 'no changes' ''
  expect 0 'tests and docs' $'test/a_test.dart\ndocs/x.md'
  expect 0 'version bump' 'pubspec.yaml' "${base/1.0.0+1/1.0.1+2}"
  expect 1 'asset declaration' 'pubspec.yaml' "${base/a\//b\/}"
  expect 1 'bundled asset' 'assets/sounds/update.wav'
  expect 1 'updater configuration' 'shorebird.yaml'
  expect 1 'database code' 'lib/src/data/database/app_database.dart'
  expect 1 'drift file' 'lib/src/features/x/queries.drift'
  expect 1 'drift schema' 'drift_schemas/app_database/drift_schema_v9.json'
  expect 1 'migration' 'lib/src/features/x/settings_migration.dart'
  expect 1 'android' 'android/app/build.gradle.kts'
  expect 1 'ios' 'ios/Runner/Info.plist'
  expect 1 'lockfile' 'pubspec.lock'
  expect 1 'dependency' 'pubspec.yaml' "${base/http: ^1.0.0/http: ^1.2.0}"
  expect 1 'new dev dependency' 'pubspec.yaml' "$base"$'\ndev_dependencies:\n  test: any'
  expect 1 'environment' 'pubspec.yaml' "${base/\^3.9.0/^3.10.0}"
  expect 1 'mixed' $'lib/a.dart\nandroid/x'
  local out
  out=$(check $'lib/a.dart\nios/x\npubspec.lock' "$base" "$base" || true)
  [ "$out" = 'A full release is needed: ios/x pubspec.lock' ] ||
    { echo "self-test FAILED: message was: $out"; fails=1; }
  [ "$fails" = 0 ] && echo 'shorebird_patch_guard self-test: ok'
  return "$fails"
}

if [ "${1:-}" = --self-test ]; then
  self_test
  exit
fi
if [ "$#" -ne 2 ]; then
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
fi
base_ref="$1" patch_ref="$2"
for ref in "$base_ref" "$patch_ref"; do
  git rev-parse --verify --quiet "$ref^{commit}" >/dev/null ||
    { echo "Unknown git ref: $ref" >&2; exit 2; }
done
files=$(git diff --name-only --no-renames "$base_ref" "$patch_ref" --)
old=$(git show "$base_ref:pubspec.yaml" 2>/dev/null || true)
new=$(git show "$patch_ref:pubspec.yaml" 2>/dev/null || true)
check "$files" "$old" "$new"
