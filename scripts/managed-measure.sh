#!/bin/sh
# Measures an edit to an Andlang library's function body as a Rust program
# sees it, through the static crate (`andlang package --for cargo`, then
# `cargo run`) and through the managed loop (`andlang cargo run`), for
# acoliver/andlang#22. The Rust program is generated: MODULES modules of
# FUNCTIONS functions each, all reachable from main, calling the
# tests/cargo/export-structs/geom library.
#
#   scripts/managed-measure.sh [MODULES] [FUNCTIONS] [EDITS] [debug|release]
#
# Prints the time of each cold build and each edit, and the disk each path
# uses. Needs cargo and rustc; offline. Not run in CI: it is slow, and its
# times mean little on a shared runner.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
modules=${1:-100}
functions=${2:-50}
edits=${3:-5}
profile=${4:-debug}
"$root/scripts/andlang-build" > /dev/null 2>&1 || true
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
ANDLANG_STD_DIR=${ANDLANG_STD_DIR:-$src/stage0/std}
ANDLANG_RUNTIME_DIR=${ANDLANG_RUNTIME_DIR:-$src/stage0/runtime}
ANDLANG="$root/out/bin/andlang-build"
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-measure.XXXXXX")
ANDLANG_CACHE_DIR="$work/store"
CARGO_INCREMENTAL=1
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR ANDLANG ANDLANG_CACHE_DIR CARGO_INCREMENTAL
trap 'rm -rf "$work"' EXIT

ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }
kb() { du -sk "$1" 2>/dev/null | cut -f1; }

cp -R "$root/tests/cargo/export-structs/geom" "$work/geom"
lib="$work/geom/src/lib.and"
"$ANDLANG" package --for cargo --no-verify "$work/geom" > /dev/null 2>&1

# The same program twice, so each path has its own target directory.
gen() {
    app=$1
    mkdir -p "$app/src"
    printf '[package]\nname = "app"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\ngeom = { path = "../geom/target/andl/package/cargo/geom-0.1.0" }\n' > "$app/Cargo.toml"
    printf 'libraries = ["../geom"]\n' > "$app/andlang-managed.toml"
    python3 - "$app" "$modules" "$functions" <<'PY'
import sys
app, modules, functions = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
main = []
for m in range(modules):
    main.append(f"mod m{m};")
    body = []
    for f in range(functions):
        body.append(f"""pub fn f{f}(x: u64) -> u64 {{
    let mut v: Vec<u64> = (0..(x % 7 + {f % 5 + 1})).map(|i| i * {m + 1} + {f}).collect();
    v.sort_unstable_by(|a, b| b.cmp(a));
    let s: String = v.iter().map(|n| format!("{{n:x}}")).collect::<Vec<_>>().join("-");
    (s.len() as u64).wrapping_mul({f + 3}).wrapping_add(x)
}}
""")
    calls = " ^ ".join(f"f{f}(x)" for f in range(functions))
    body.append(f"pub fn all(x: u64) -> u64 {{\n    {calls}\n}}\n")
    open(f"{app}/src/m{m}.rs", "w").write("\n".join(body))
total = " ^ ".join(f"m{m}::all(7)" for m in range(modules))
main.append(f"""
fn main() {{
    let r = geom::make(2.0, 3.0);
    let work = {total};
    println!("area {{}} work {{}}", geom::area(r), work % 10);
}}
""")
open(f"{app}/src/main.rs", "w").write("\n".join(main))
PY
}
gen "$work/static"
gen "$work/managed"
lines=$(cat "$work/static/src"/*.rs | wc -l | tr -d ' ')
flag=""
if [ "$profile" = release ]; then flag="--release"; fi

echo "Rust program: $modules modules, $functions functions each, $lines lines; profile $profile"
echo "host: $(uname -sm), $(sysctl -n hw.ncpu 2>/dev/null || nproc) cores, load $(uptime | sed 's/.*load averages*: //')"

a=$(ms); (cd "$work/static" && cargo build -q --offline $flag 2>/dev/null); b=$(ms)
echo "cold static build: $((b - a)) ms"
a=$(ms); (cd "$work/managed" && "$ANDLANG" cargo run $flag > /dev/null 2>&1); b=$(ms)
echo "cold managed build and run: $((b - a)) ms"

v=0
for i in $(seq 1 "$edits"); do
    n=$((v + 1))
    sed -i.bak "s/    r.w \* r.h\$/    r.w * r.h + $n.0/; s/    r.w \* r.h + $v.0\$/    r.w * r.h + $n.0/" "$lib"
    v=$n
    a=$(ms)
    "$ANDLANG" package --for cargo --no-verify "$work/geom" > /dev/null 2>&1
    m=$(ms)
    out_s=$(cd "$work/static" && cargo run -q --offline $flag 2>/dev/null)
    b=$(ms)
    out_m=$(cd "$work/managed" && "$ANDLANG" cargo run $flag 2>"$work/managed.err")
    c=$(ms)
    cargo_ran=$(grep -c 'cargo      ran' "$work/managed.err" || true)
    echo "edit $i: static $((b - a)) ms (package $((m - a)), cargo $((b - m))) -> $out_s; managed $((c - b)) ms, cargo ran $cargo_ran -> $out_m"
done

echo "disk: static target $(kb "$work/static/target") KiB; managed target $(kb "$work/managed/target") KiB, of which providers $(kb "$work/managed/target/andl/managed/providers") KiB; shared store $(kb "$work/store") KiB"
