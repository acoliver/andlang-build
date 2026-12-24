#!/bin/sh
# Runs the measurement protocol of acoliver/andlang#24 (tests/scenarios) on
# andlang-build's own source and prints the pins, the machine and the
# results table. RUNS defaults to 5.
#
#   scripts/scenarios.sh [RUNS]
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/build-driver.sh"
"$root/scripts/andlang" build --error-format=short "$root/tests/scenarios" -o "$root/out/bin/scenarios"
src="$root/third_party/andlang"
# Read first: a failure inside `echo` would be lost.
own=$(git -C "$root" rev-parse --short HEAD)
changes=$(git -C "$root" status --porcelain -- cmd pkgs)
pin=$(git -C "$src" rev-parse --short HEAD)
echo "== pins"
echo "  andlang-build  $own${changes:+ (with local changes)}"
echo "  compiler       $pin"
echo "  cc             $(cc --version | head -1)"
echo "== machine"
machine=$("$root/scripts/machine.sh")
printf '%s\n' "$machine" | sed 's/^/  /'
echo "== scenarios"
ANDLANG_COMPILER="$root/out/bin/andlang"
. "$(dirname "$0")/compiler-layout.sh"
resolve_layout "$src" scenarios
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
exec "$root/out/bin/scenarios" "$root/out/bin/andlang-build" "$root" "${1:-5}"
