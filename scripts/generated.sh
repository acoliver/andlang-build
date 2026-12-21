#!/bin/sh
# Runs tests/generate/generated.sh, the root generate provider test of
# acoliver/andlang#112, against andlang-build and the pinned compiler.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
# Builds andlang-build and checks it starts; its usage message goes nowhere.
"$root/scripts/andlang-build" > /dev/null 2>&1 || true
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
. "$(dirname "$0")/compiler-layout.sh"
resolve_layout "$src" generated
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
exec sh "$root/tests/generate/generated.sh" "$root/out/bin/andlang-build"
