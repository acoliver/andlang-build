#!/bin/sh
# Installs the toolchain into PREFIX (default: out/install):
#
#   PREFIX/bin/andlang                 the dispatcher (cmd/andlang)
#   PREFIX/bin/cargo-andlang           `cargo andlang`, which runs `andlang cargo`
#   PREFIX/lib/andlang/compiler        the compiler, built from the seed
#   PREFIX/lib/andlang/compiler.rev    the compiler's source revision
#   PREFIX/lib/andlang/andlang-build   the store-backed build tool
#   PREFIX/lib/andlang/std, runtime    the standard library and runtime
#
# Everything is built from the C seed with only a C compiler. The
# installed tree needs nothing from this repository: the dispatcher finds
# the rest from its own path. Files are staged and moved into place, so a
# failed install leaves PREFIX as it was.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/third_party/andlang"
prefix=${1:-$root/out/install}

"$root/scripts/bootstrap.sh" > /dev/null
. "$root/scripts/compiler-layout.sh"
resolve_layout_checkout_bound "$src" install
stage="$prefix.stage.$$"
rm -rf "$stage"
mkdir -p "$stage/bin" "$stage/lib/andlang"
trap 'rm -rf "$stage"' EXIT

build() {
    ANDLANG_CACHE_DIR="$root/out/cache" "$root/scripts/andlang" build --release --error-format=short "$1" -o "$2"
}
cp "$root/out/bin/andlang" "$stage/lib/andlang/compiler"
cp "$root/out/bin/andlang.rev" "$stage/lib/andlang/compiler.rev"
cp -R "$ANDLANG_STD_DIR" "$stage/lib/andlang/std"
cp -R "$ANDLANG_RUNTIME_DIR" "$stage/lib/andlang/runtime"
build "$root/cmd/andlang-build" "$stage/lib/andlang/andlang-build"
build "$root/cmd/andlang" "$stage/bin/andlang"
build "$root/cmd/cargo-andlang" "$stage/bin/cargo-andlang"

mkdir -p "$(dirname "$prefix")"
if [ -e "$prefix" ]; then
    mv "$prefix" "$prefix.old.$$"
fi
mv "$stage" "$prefix"
rm -rf "$prefix.old.$$"
trap - EXIT
echo "install: $prefix"
