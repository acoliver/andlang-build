#!/bin/sh
# Installs the toolchain into a temporary prefix and runs tests/drivers:
# the action protocol's recipes (docs/design/actions.md) with Ninja, Make
# and CMake, each where it is installed.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-drivers.XXXXXX")
trap 'rm -rf "$work"' EXIT
"$root/scripts/install.sh" "$work/prefix" > /dev/null
ANDLANG_CACHE_DIR="$root/out/cache" "$root/scripts/andlang" build --release --error-format=short \
    "$root/tests/drivers" -o "$root/out/bin/drivers"
mkdir "$work/run"
# CC is split at spaces, so the paths are resolved and must have none.
prefix=$(cd "$work/prefix" && pwd -P)
run=$(cd "$work/run" && pwd -P)
"$root/out/bin/drivers" "$prefix" "$run"
