#!/bin/sh
# Builds out/bin/andlang-build with the bootstrapped compiler's own `build`.
# The compiler's cache decides what is current: file times miss a source that
# was deleted or replaced by an older one. Exits nonzero if the build fails,
# so a script that tests the tool does not go on with an old one.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/bootstrap.sh" > /dev/null
tool="$root/out/bin/andlang-build"
# mv would put the new tool inside it.
if [ -d "$tool" ]; then
    echo "build-driver: $tool is a directory" >&2
    exit 1
fi
# The same file name each time: macOS puts it in the program's signature.
work=$(mktemp -d "$root/out/driver.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
# The compiler's own cache stays in out/cache: ANDLANG_CACHE_DIR, if set,
# names the store the tool is about to use, not a place for the compiler's
# files.
ANDLANG_CACHE_DIR="$root/out/cache" "$root/scripts/andlang" build --release --error-format=short \
    "$root/cmd/andlang-build" -o "$work/andlang-build" >&2
# An unchanged tool keeps its file, which other builds may have recorded.
same=1
if [ -x "$tool" ]; then
    same=0
    cmp -s "$work/andlang-build" "$tool" || same=$?
fi
case $same in
    0) ;;
    1) mv "$work/andlang-build" "$tool" ;;
    *) echo "build-driver: cannot compare $tool with the new one" >&2; exit 1 ;;
esac
