#!/bin/sh
# Runs the Cargo-provider check of acoliver/andlang#21 (tests/cargo)
# against andlang-build and prints its report. Unlike the other checks it
# needs Rust: `cargo` and `rustc` on PATH, and the memchr crate, which Cargo
# downloads once if it is not in its cache.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
# Builds andlang-build and checks it starts; its usage message goes nowhere.
"$root/scripts/andlang-build" > /dev/null 2>&1 || true
"$root/scripts/andlang" build --error-format=short "$root/tests/cargo" -o "$root/out/bin/cargo-check"
"$root/scripts/andlang" build --error-format=short "$root/cmd/cargo-andlang" -o "$root/out/bin/cargo-andlang"
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
ANDLANG_STD_DIR=${ANDLANG_STD_DIR:-$src/stage0/std}
ANDLANG_RUNTIME_DIR=${ANDLANG_RUNTIME_DIR:-$src/stage0/runtime}
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
"$root/out/bin/cargo-check" "$root/out/bin/andlang-build" "$root/tests/cargo/fixture"
sh "$root/tests/cargo/shared.sh" "$root/out/bin/andlang-build" "$root/tests/cargo/fixture"
