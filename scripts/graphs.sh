#!/bin/sh
# Runs the dependency-graph fixtures of acoliver/andlang#24
# (tests/graphs) against andlang-build and prints its report.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/build-driver.sh"
"$root/scripts/andlang" build --error-format=short "$root/tests/graphs" -o "$root/out/bin/graphs"
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
. "$(dirname "$0")/compiler-layout.sh"
resolve_layout "$src" graphs
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
exec "$root/out/bin/graphs" "$root/out/bin/andlang-build"
