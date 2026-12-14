#!/bin/sh
# Installs the toolchain into a temporary prefix and runs the CLI
# conformance records (tests/conformance/cases.json, docs/design/
# conformance.md) against it: acoliver/andlang#24.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-conformance.XXXXXX")
trap 'rm -rf "$work"' EXIT
"$root/scripts/install.sh" "$work/prefix" > /dev/null
ANDLANG_CACHE_DIR="$root/out/cache" "$root/scripts/andlang" build --release --error-format=short \
    "$root/tests/conformance" -o "$root/out/bin/conformance"
# The CLI suite's fixtures and this suite's own, in one directory.
mkdir "$work/fixtures"
cp -R "$root/tests/cli/fixtures/." "$root/tests/conformance/fixtures/." "$work/fixtures/"
prefix=$(cd "$work/prefix" && pwd -P)
"$root/out/bin/conformance" --matrix "$root" "$root/tests/conformance/cases.json"
"$root/out/bin/conformance" "$prefix" "$work/fixtures" "$root/tests/conformance/cases.json"
