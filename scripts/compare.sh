#!/bin/sh
# Installs the toolchain into a temporary prefix and runs tests/compare:
# equivalent Andlang and Cargo fixtures put to andlang and to Cargo, which
# is only a comparator (acoliver/andlang#19). Without cargo on PATH it
# reports a skip, unless ANDLANG_COMPARE_REQUIRED=1.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-compare.XXXXXX")
trap 'rm -rf "$work"' EXIT
"$root/scripts/install.sh" "$work/prefix" > /dev/null
ANDLANG_CACHE_DIR="$root/out/cache" "$root/scripts/andlang" build --release --error-format=short \
    "$root/tests/compare" -o "$root/out/bin/compare"
mkdir "$work/run"
"$root/out/bin/compare" "$work/prefix" "$work/run"
