#!/bin/sh
# Measures an installed toolchain (acoliver/andlang#19 A): the size of each
# installed file, the libraries each program loads, and how long common
# invocations take from start to exit. Installs into a temporary prefix
# first. Times are the median and 90th percentile of RUNS runs (default
# 100); they depend on the machine's load, which is printed with them.
#
#   scripts/measure.sh [RUNS]
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
runs=${1:-100}
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-measure.XXXXXX")
trap 'rm -rf "$work"' EXIT
"$root/scripts/install.sh" "$work/prefix" > /dev/null
"$root/scripts/andlang" build --error-format=short "$root/tests/harness" -o "$root/out/bin/harness"
prefix=$(cd "$work/prefix" && pwd -P)
lib="$prefix/lib/andlang"

echo "== machine"
"$root/scripts/machine.sh" | sed 's/^/  /'

echo "== installed sizes (bytes)"
for f in "$prefix/bin/andlang" "$lib/compiler" "$lib/andlang-build"; do
    printf '  %-16s %10s\n' "$(basename "$f")" "$(wc -c < "$f" | tr -d ' ')"
done
for d in std runtime; do
    printf '  %-16s %10s  (%s files)\n' "$d/" "$(find "$lib/$d" -type f -exec cat {} + | wc -c | tr -d ' ')" "$(find "$lib/$d" -type f | wc -l | tr -d ' ')"
done
printf '  %-16s %10s\n' "total" "$(find "$prefix" -type f -exec cat {} + | wc -c | tr -d ' ')"

echo "== libraries each program loads"
for f in "$prefix/bin/andlang" "$lib/compiler" "$lib/andlang-build"; do
    echo "  $(basename "$f"):"
    case "$(uname -s)" in
    Darwin) otool -L "$f" | tail -n +2 | sed 's/ (.*//; s/^[[:space:]]*/    /' ;;
    *) ldd "$f" | sed 's/ (0x.*//; s/^[[:space:]]*/    /' ;;
    esac
done

pkg="$work/pkg"
mkdir -p "$pkg/src"
printf '[package]\nname = "pkg"\nversion = "0.1.0"\nedition = "2027"\n' > "$pkg/andlang.toml"
printf 'fn main() {}\n' > "$pkg/src/main.and"
: > "$work/empty.and"
export ANDLANG_CACHE_DIR="$work/store"
# One build first, so `build` below is a warm build: every action a hit.
# From inside the package: `andlang build DIR` is the compiler's own build.
(cd "$pkg" && "$prefix/bin/andlang" build > /dev/null 2>&1)

echo "== start to exit, $runs runs each (ms)"
export ANDLANG_STD_DIR="$lib/std" ANDLANG_RUNTIME_DIR="$lib/runtime"
time_it() { # label, directory, program and arguments
    label=$1
    dir=$2
    shift 2
    "$root/out/bin/harness" time "$runs" "$label" "$dir" "$@"
}
time_it "compiler lex, run directly" "$work" "$lib/compiler" lex "$work/empty.and"
time_it "andlang lex, through the dispatcher" "$work" "$prefix/bin/andlang" lex "$work/empty.and"
time_it "andlang --version" "$work" "$prefix/bin/andlang" --version
time_it "andlang metadata (build tool)" "$pkg" "$prefix/bin/andlang" metadata
time_it "andlang build, warm" "$pkg" "$prefix/bin/andlang" build
echo "== load after"
uptime | sed 's/^/  /'
