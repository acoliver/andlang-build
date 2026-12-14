#!/bin/sh
# Prepare a disposable seed installation and source tree. The rebuilds
# and comparisons are in tests/self-host (acoliver/andlang#19 A).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/third_party/andlang"
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-self-host.XXXXXX")
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd -P)
unset ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR ANDLANG_PROTOCOL
"$root/scripts/install.sh" "$work/prefix"

# Keep lockfiles and target views out of both repositories. Never copy an
# existing executable or a store from the developer's checkout.
for pkg in "$src/compiler" "$root"/cmd/* "$root"/pkgs/*; do
    [ -f "$pkg/andlang.toml" ] || continue
    case "$pkg" in
        "$src/compiler") dest="$work/compiler" ;;
        *) dest="$work/${pkg#"$root"/}" ;;
    esac
    mkdir -p "$dest"
    cp -R "$pkg/andlang.toml" "$pkg/src" "$dest/"
done
mkdir -p "$work/hello/src"
cp "$src/tests/run/hello.and" "$work/hello/src/main.and"
ANDLANG_CACHE_DIR="$root/out/cache" "$root/scripts/andlang" build --release --error-format=short \
    "$root/tests/self-host" -o "$work/self-host"
"$work/self-host" "$work"
