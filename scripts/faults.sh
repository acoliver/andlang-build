#!/bin/sh
# Runs the fault injection of acoliver/andlang#20, acceptance test 4,
# (tests/faults) against andlang-build and prints its report.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
# Builds andlang-build and checks it starts; its usage message goes nowhere.
"$root/scripts/andlang-build" > /dev/null 2>&1 || true
"$root/scripts/andlang" build --error-format=short "$root/tests/faults" -o "$root/out/bin/faults"
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
ANDLANG_STD_DIR=${ANDLANG_STD_DIR:-$src/stage0/std}
ANDLANG_RUNTIME_DIR=${ANDLANG_RUNTIME_DIR:-$src/stage0/runtime}
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
exec "$root/out/bin/faults" "$root/out/bin/andlang-build"
