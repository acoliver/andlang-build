#!/bin/sh
# Builds the pinned Andlang compiler from its C seed, with only a C compiler.
# No Rust, Cargo or network is used once third_party/andlang is checked out.
#
#   scripts/bootstrap.sh          build out/bin/andlang if the pin changed
#   scripts/bootstrap.sh --force  rebuild even if it is current
#
# The compiler is built twice: the seed (bootstrap/andlang.c) gives
# andlang0, and andlang0 builds compiler/ at the pinned revision. The pinned
# revision is recorded in out/bin/andlang.rev so later runs can skip work.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/third_party/andlang"
out="$root/out"
cc=${CC:-cc}

if [ ! -f "$src/bootstrap/andlang.c" ]; then
    echo "bootstrap: $src is missing; run: git submodule update --init" >&2
    exit 1
fi

rev=$(git -C "$src" rev-parse HEAD)
if [ "${1:-}" != "--force" ] && [ -x "$out/bin/andlang" ] \
    && [ "$(cat "$out/bin/andlang.rev" 2>/dev/null)" = "$rev" ]; then
    echo "bootstrap: out/bin/andlang is current ($rev)"
    exit 0
fi

mkdir -p "$out/bin" "$out/seed" "$out/cache"

# The compiler finds std and the runtime through these, so it works from any
# directory (acoliver/andlang#26).
. "$(dirname "$0")/compiler-layout.sh"
resolve_layout_checkout_bound "$src" bootstrap
ANDLANG_CACHE_DIR="$out/cache"
export ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR ANDLANG_CACHE_DIR

echo "bootstrap: seed -> andlang0 ($cc)"
# The flags are the ones bootstrap/README.md requires.
$cc -std=c11 -O1 -fno-strict-aliasing -fwrapv -ffp-contract=off -w \
    -o "$out/seed/andlang0" "$src/bootstrap/andlang.c" -lm

echo "bootstrap: andlang0 -> andlang (compiler/ at $rev)"
"$out/seed/andlang0" build --release --error-format=short "$src/compiler" \
    -o "$out/bin/andlang.tmp"
mv "$out/bin/andlang.tmp" "$out/bin/andlang"
echo "$rev" > "$out/bin/andlang.rev"

"$root/scripts/andlang" run --error-format=short "$src/tests/run/hello.and"
echo "bootstrap: done"
