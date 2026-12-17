#!/bin/sh
# Standalone integration test for root generate providers.
set -eu
case ${1-} in
    /*) driver=$1 ;;
    *) echo "usage: $0 /absolute/path/to/andlang-build" >&2; exit 2 ;;
esac
: "${ANDLANG_COMPILER:?}" "${ANDLANG_STD_DIR:?}" "${ANDLANG_RUNTIME_DIR:?}"

tmp=$(mktemp -d)
log=$tmp/driver.log
phase=setup
trap 'status=$?; if [ "$status" -ne 0 ]; then
    echo "generated provider test failed: $phase (status $status)" >&2
    if [ -f "$log" ]; then cat "$log" >&2; fi
fi; rm -rf "$tmp"' EXIT
export ANDLANG_CACHE_DIR="$tmp/store"

run_driver() {
    "$driver" "$@" -j 1 > "$log" 2>&1
}

expect_output() {
    actual=$("$root/target/andl/debug/app")
    if [ "$actual" != "$1" ]; then
        printf 'expected program output %s, got %s\n' "$1" "$actual" >&2
        exit 1
    fi
}

root=$tmp/app
gen=$root/gen/tables
mkdir -p "$root/src" "$gen/data"
cat > "$root/andlang.toml" <<'MANIFEST'
[package]
name = "app"
version = "0.1.0"
edition = "2027"

[dependencies]
tables = { provider = "generate", path = "gen/tables" }
MANIFEST
cat > "$root/src/main.and" <<'MAIN'
import tables.{answer, seven, stamp}

fn main() {
    println("{answer() + seven() + stamp()}")
}

@test
fn generated_total() {
    assert_eq(answer() + seven() + stamp(), 49)
}
MAIN

# As in tests/cli section 12, generate one Andlang function per CSV row.
cat > "$gen/gen.sh" <<'GEN'
set -eu
out=$1
stamp=0
if [ "$#" -gt 1 ]; then
    stamp=$(cat "$2")
fi
mkdir -p "$out/src"
printf '[package]\nname = "tables"\nversion = "0.1.0"\nedition = "2027"\n' > "$out/andlang.toml"
{
    for f in data/*.csv; do
        while IFS=, read -r name value; do
            printf 'pub fn %s() -> i32 { %s }\n' "$name" "$value"
        done < "$f"
    done
    printf 'pub fn stamp() -> i32 { %s }\n' "$stamp"
} > "$out/src/lib.and"
GEN
printf 'answer,42\nseven,7\n' > "$gen/data/a.csv"
cat > "$gen/generate.toml" <<'DECL'
[tool]
program = "sh"
args = ["gen.sh", "{out}"]

[inputs]
files = ["gen.sh", "data/*.csv"]

[outputs]
package = "tables"
DECL

phase='dependency queries do not generate sources'
queries=$tmp/queries
cp -R "$root" "$queries"
printf 'touch "%s"\nexit 1\n' "$tmp/invoked" > "$queries/gen/tables/gen.sh"
# Two different providers can have their declarations in the same directory.
printf 'glue = { provider = "cargo", path = "gen/tables" }\n' >> "$queries/andlang.toml"
printf '[package]\nname = "glue"\nversion = "0.1.0"\n' > "$queries/gen/tables/Cargo.toml"
"$driver" tree "$queries" > "$log" 2>&1
grep -Fq 'tables (gen/tables) [generate]' "$log"
grep -Fq 'glue (gen/tables) [cargo]' "$log"
for name in tables glue; do
    "$driver" tree -i "$name" "$queries" > "$log" 2>&1
    if [ "$name" = tables ]; then
        grep -Fxq 'tables (gen/tables) [generate]' "$log"
    else
        grep -Fxq 'glue (gen/tables) [cargo]' "$log"
    fi
    grep -Fxq '└── app (.)' "$log"
    if grep -Fq 'imports it as' "$log"; then exit 1; fi
    "$driver" why "$name" "$queries" > "$log" 2>&1
    grep -Fxq "app -> $name" "$log"
done
"$driver" metadata "$queries" > "$log" 2>&1
grep -Eq '"provider":[[:space:]]*"generate"' "$log"
test ! -e "$tmp/invoked"

# Copy just the inputs, before the first checkout has a build view.
other=$tmp/other
cp -R "$root" "$other"

phase='cold build'
run_driver build "$root"
grep -Fq 'generate   built' "$log"
expect_output 49

phase=check
run_driver check "$root"
grep -Fq 'check      built' "$log"

phase='test'
run_driver test "$root"
grep -Fq 'test generated_total ... ok' "$log"

phase='warm build'
run_driver build "$root"
grep -Fq 'generate   hit' "$log"
grep -Fq 'emit-c     hit' "$log"
grep -Fq 'link       hit' "$log"
expect_output 49

phase='same generated library in another checkout'
run_driver check "$other"
grep -Fq 'check      hit' "$log"
run_driver build "$other"
grep -Fq 'generate   hit' "$log"
grep -Fq 'emit-c     hit' "$log"
grep -Fq 'link       hit' "$log"
cmp "$root/target/andl/gen/tables/src/lib.and" "$other/target/andl/gen/tables/src/lib.and"
actual=$("$other/target/andl/debug/app")
test "$actual" = 49

phase='declared input edit'
printf 'answer,43\nseven,7\n' > "$gen/data/a.csv"
run_driver build "$root"
grep -Fq 'generate   built' "$log"
expect_output 50

# Neither the declaration nor the declared inputs change between these
# builds. Only the external file changes, and main uses the new value.
stamp_file=$tmp/stamp.txt
cat > "$gen/generate.toml" <<DECL
[tool]
program = "sh"
args = ["gen.sh", "{out}", "$stamp_file"]
cache = false

[inputs]
files = ["gen.sh", "data/*.csv"]

[outputs]
package = "tables"
DECL
for stamp in 100 200; do
    phase="uncached build with stamp $stamp"
    printf '%s\n' "$stamp" > "$stamp_file"
    run_driver build "$root"
    grep -Fq 'generate   built' "$log"
    expect_output "$((50 + stamp))"
done

phase='transitive provider refusal'
transitive=$tmp/transitive
mkdir -p "$transitive/src" "$transitive/leaf/src"
cat > "$transitive/andlang.toml" <<'MANIFEST'
[package]
name = "transitive"
version = "0.1.0"
edition = "2027"

[dependencies]
leaf = { path = "leaf" }
MANIFEST
cat > "$transitive/src/main.and" <<'MAIN'
import leaf.{value}

fn main() {
    println("{value()}")
}
MAIN
cat > "$transitive/leaf/andlang.toml" <<MANIFEST
[package]
name = "leaf"
version = "0.1.0"
edition = "2027"

[dependencies]
tables = { provider = "generate", path = "$gen" }
MANIFEST
cat > "$transitive/leaf/src/lib.and" <<'LIB'
import tables.{answer}

pub fn value() -> i32 { answer() }
LIB
status=0
run_driver build "$transitive" || status=$?
test "$status" -eq 2
grep -Fq "leaf/andlang.toml: dependency \`tables\`: transitive generate dependencies are not supported" "$log"

echo 'root generate provider checks passed'
