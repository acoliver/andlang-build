#!/bin/sh
# Runs the variant matrix of acoliver/andlang#20, acceptance test 1,
# (tests/variants) against andlang-build and prints its report.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/build-driver.sh"
"$root/scripts/andlang" build --error-format=short "$root/tests/variants" -o "$root/out/bin/variants"
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
. "$(dirname "$0")/compiler-layout.sh"
resolve_layout "$src" variants
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
exec "$root/out/bin/variants" "$root/out/bin/andlang-build"
