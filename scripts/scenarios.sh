#!/bin/sh
# Runs the measurement protocol of acoliver/andlang#24 (tests/scenarios) on
# andlang-build's own source and prints the pins, the machine and the
# results table. RUNS defaults to 5.
#
#   scripts/scenarios.sh [RUNS]
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
# Builds andlang-build and checks it starts; its usage message goes nowhere.
"$root/scripts/andlang-build" > /dev/null 2>&1 || true
"$root/scripts/andlang" build --error-format=short "$root/tests/scenarios" -o "$root/out/bin/scenarios"
src="$root/third_party/andlang"
echo "== pins"
echo "  andlang-build  $(git -C "$root" rev-parse --short HEAD)$(git -C "$root" diff --quiet HEAD -- cmd pkgs || echo ' (with local changes)')"
echo "  compiler       $(git -C "$src" rev-parse --short HEAD)"
echo "  cc             $(cc --version | head -1)"
echo "== machine"
"$root/scripts/machine.sh" | sed 's/^/  /'
echo "== scenarios"
ANDLANG_COMPILER="$root/out/bin/andlang"
ANDLANG_STD_DIR=${ANDLANG_STD_DIR:-$src/stage0/std}
ANDLANG_RUNTIME_DIR=${ANDLANG_RUNTIME_DIR:-$src/stage0/runtime}
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
exec "$root/out/bin/scenarios" "$root/out/bin/andlang-build" "$root" "${1:-5}"
