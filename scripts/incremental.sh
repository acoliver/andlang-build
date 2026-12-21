#!/bin/sh
# Runs the incremental-against-clean oracle of acoliver/andlang#20, acceptance test 2,
# (tests/incremental) against andlang-build and prints its report.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
# Builds andlang-build and checks it starts; its usage message goes nowhere.
"$root/scripts/andlang-build" > /dev/null 2>&1 || true
"$root/scripts/andlang" build --error-format=short "$root/tests/incremental" -o "$root/out/bin/incremental"
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
. "$(dirname "$0")/compiler-layout.sh"
resolve_layout "$src" incremental
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
exec "$root/out/bin/incremental" "$root/out/bin/andlang-build"
