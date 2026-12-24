#!/bin/sh
# Runs the first reviewable result of acoliver/andlang#18
# (tests/first-result) against andlang-build and prints its report.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/build-driver.sh"
"$root/scripts/andlang" build --error-format=short "$root/tests/first-result" -o "$root/out/bin/first-result"
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
. "$(dirname "$0")/compiler-layout.sh"
resolve_layout "$src" first-result
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
exec "$root/out/bin/first-result" "$root/out/bin/andlang-build"
