#!/bin/sh
# Measures an installed toolchain (acoliver/andlang#19 A): the size of each
# installed file, the libraries each program loads, and how long common
# invocations take from start to exit. Installs into a temporary prefix
# first. Times are the median and 90th percentile of RUNS runs (default
# 100); they depend on the machine's load, which is printed with them.
#
#   scripts/measure.sh [RUNS]
#
# Needs python3 for the timing loop.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
runs=${1:-100}
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-measure.XXXXXX")
trap 'rm -rf "$work"' EXIT
"$root/scripts/install.sh" "$work/prefix" > /dev/null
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
python3 - "$runs" "$prefix" "$lib" "$work" "$pkg" <<'PY'
import os, statistics, subprocess, sys, time
runs, prefix, lib, work, pkg = int(sys.argv[1]), *sys.argv[2:]
andlang = f"{prefix}/bin/andlang"
env = dict(os.environ, ANDLANG_STD_DIR=f"{lib}/std", ANDLANG_RUNTIME_DIR=f"{lib}/runtime")
cases = [
    ("compiler lex, run directly", [f"{lib}/compiler", "lex", f"{work}/empty.and"], work),
    ("andlang lex, through the dispatcher", [andlang, "lex", f"{work}/empty.and"], work),
    ("andlang --version", [andlang, "--version"], work),
    ("andlang metadata (build tool)", [andlang, "metadata"], pkg),
    ("andlang build, warm", [andlang, "build"], pkg),
]
for name, argv, cwd in cases:
    times = []
    for _ in range(runs):
        t = time.perf_counter()
        subprocess.run(argv, cwd=cwd, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        times.append((time.perf_counter() - t) * 1000)
    times.sort()
    print(f"  {name:38} median {statistics.median(times):7.2f}  p90 {times[int(len(times) * 0.9) - 1]:7.2f}")
PY
echo "== load after"
uptime | sed 's/^/  /'
