#!/bin/sh
# Runs the Cargo-provider check of acoliver/andlang#21 (tests/cargo)
# against andlang-build and prints its report. Unlike the other checks it
# needs Rust: `cargo` and `rustc` on PATH, and the memchr crate, which Cargo
# downloads once if it is not in its cache.
set -eu
# Fixtures choose their target directories and tools. Keep the caller's
# Cargo and rustup installations, but not overrides for another project.
unset CARGO CARGO_TARGET_DIR CARGO_BUILD_TARGET_DIR CARGO_BUILD_BUILD_DIR CARGO_BUILD_TARGET \
    CARGO_BUILD_RUSTFLAGS CARGO_ENCODED_RUSTFLAGS RUSTFLAGS RUSTDOCFLAGS \
    RUSTC RUSTC_WRAPPER RUSTC_WORKSPACE_WRAPPER CARGO_BUILD_RUSTC \
    CARGO_BUILD_RUSTC_WRAPPER CARGO_BUILD_RUSTC_WORKSPACE_WRAPPER \
    CC CFLAGS AR ANDLANG_MANAGED DOCS_RS SOURCE_DATE_EPOCH
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/build-driver.sh"
"$root/scripts/andlang" build --error-format=short "$root/tests/process-env" -o "$root/out/bin/process-env"
"$root/out/bin/process-env"
"$root/scripts/andlang" build --error-format=short "$root/tests/cargo" -o "$root/out/bin/cargo-check"
"$root/scripts/andlang" build --error-format=short "$root/cmd/cargo-andlang" -o "$root/out/bin/cargo-andlang"
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
. "$(dirname "$0")/compiler-layout.sh"
resolve_layout "$src" cargo
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
"$root/out/bin/cargo-check" "$root/out/bin/andlang-build" "$root/tests/cargo/fixture"
sh "$root/tests/cargo/shared.sh" "$root/out/bin/andlang-build" "$root/tests/cargo/fixture"
