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
# out/bin/andlang.sum holds the revision and the compiler's checksum, since a
# bootstrap for another pin can replace one file and not the other.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/third_party/andlang"
out="$root/out"
cc=${CC:-cc}

if [ ! -f "$src/bootstrap/andlang.c" ]; then
    echo "bootstrap: $src is missing; run: git submodule update --init" >&2
    exit 1
fi

# mv would put the new file inside it.
for file in "$out/bin/andlang" "$out/bin/andlang.rev" "$out/bin/andlang.sum"; do
    if [ -d "$file" ]; then
        echo "bootstrap: $file is a directory" >&2
        exit 1
    fi
done

# Whether the published compiler is the one built from $rev.
current() {
    [ -x "$out/bin/andlang" ] \
        && [ "$(cat "$out/bin/andlang.rev" 2>/dev/null)" = "$rev" ] \
        && [ "$(cat "$out/bin/andlang.sum" 2>/dev/null)" = "$rev $(cksum < "$out/bin/andlang")" ]
}

rev=$(git -C "$src" rev-parse HEAD)
if [ "${1:-}" != "--force" ] && current; then
    echo "bootstrap: out/bin/andlang is current ($rev)"
    exit 0
fi

# The compiler finds std and the runtime through these, so it works from any
# directory (acoliver/andlang#26).
. "$(dirname "$0")/compiler-layout.sh"
resolve_layout_checkout_bound "$src" bootstrap
ANDLANG_CACHE_DIR="$out/cache"
export ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR ANDLANG_CACHE_DIR

mkdir -p "$out/bin" "$out/cache"
# Another bootstrap may run at the same time, so each builds in a directory
# of its own and moves whole files into place.
work=$(mktemp -d "$out/bootstrap.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

echo "bootstrap: seed -> andlang0 ($cc)"
# The flags are the ones bootstrap/README.md requires.
$cc -std=c11 -O1 -fno-strict-aliasing -fwrapv -ffp-contract=off -w \
    -o "$work/andlang0" "$src/bootstrap/andlang.c" -lm

echo "bootstrap: andlang0 -> andlang (compiler/ at $rev)"
"$work/andlang0" build --release --error-format=short "$src/compiler" \
    -o "$work/andlang"
"$work/andlang" run --error-format=short "$src/tests/run/hello.and"
echo "$rev" > "$work/andlang.rev"
sum=$(cksum < "$work/andlang")
echo "$rev $sum" > "$work/andlang.sum"
# A build of the earlier pin must not replace one of the new pin.
if [ "$(git -C "$src" rev-parse HEAD)" != "$rev" ]; then
    echo "bootstrap: $src moved from $rev during the build; run it again" >&2
    exit 1
fi
# Without a revision the compiler is not current, so a run cut short here
# leaves nothing that a later one would accept.
rm -f "$out/bin/andlang.rev"
mv "$work/andlang" "$out/bin/andlang"
mv "$work/andlang.sum" "$out/bin/andlang.sum"
mv "$work/andlang.rev" "$out/bin/andlang.rev"
# One for another pin may have put its files there between the moves.
if ! current; then
    rm -f "$out/bin/andlang.rev"
    echo "bootstrap: another bootstrap replaced out/bin/andlang; run it again" >&2
    exit 1
fi
echo "bootstrap: done"
