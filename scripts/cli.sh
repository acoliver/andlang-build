#!/bin/sh
# Installs the toolchain into a temporary prefix and runs tests/cli: the
# installed dispatcher against the compiler it dispatches to (#19).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-cli.XXXXXX")
trap 'rm -rf "$work"' EXIT
"$root/scripts/install.sh" "$work/prefix" > /dev/null
ANDLANG_CACHE_DIR="$root/out/cache" "$root/scripts/andlang" build --release --error-format=short \
    "$root/tests/cli" -o "$root/out/bin/cli"
mkdir "$work/scratch"
cp -R "$root/tests/cli/fixtures/." "$work/scratch/"
mkdir "$work/scratch/dir with space ü"
mv "$work/scratch/args.and" "$work/scratch/dir with space ü/"
# Resolve symbolic links in the paths (macOS /var -> /private/var), as the
# dispatcher reports its own path resolved.
prefix=$(cd "$work/prefix" && pwd -P)
scratch=$(cd "$work/scratch" && pwd -P)
"$root/out/bin/cli" "$prefix" "$scratch"
