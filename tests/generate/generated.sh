#!/bin/sh
# Standalone integration test for root generate providers.
set -eu
case ${1-} in
    /*) driver=$1 ;;
    *) echo "usage: $0 /absolute/path/to/andlang-build" >&2; exit 2 ;;
esac
: "${ANDLANG_COMPILER:?}" "${ANDLANG_STD_DIR:?}" "${ANDLANG_RUNTIME_DIR:?}"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/andlang-generated.XXXXXX")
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

# A bare generator program is found through PATH entries as written:
# a relative entry and an empty entry both resolve against the
# driver's working directory, not the generator's. Each case below
# runs from a fresh checkout with a fresh cache, so the tool must run.
phase='generator tool through relative and empty PATH entries'
make_path_app() {
    mkdir -p "$1/src" "$1/gen/data"
    cat > "$1/andlang.toml" <<'MANIFEST'
[package]
name = "pathapp"
version = "0.1.0"
edition = "2027"

[dependencies]
pathlib = { provider = "generate", path = "gen" }
MANIFEST
    cat > "$1/src/main.and" <<'MAIN'
import pathlib.{answer}

fn main() {
    println("{answer()}")
}
MAIN
    printf 'answer,42\n' > "$1/gen/data/a.csv"
    cat > "$1/gen/generate.toml" <<'DECL'
[tool]
program = "pathgen-tool"
args = ["{out}"]

[inputs]
files = ["data/a.csv"]

[outputs]
package = "pathlib"
DECL
}
# The second argument is added to the value, so the answer says which
# tool ran.
write_path_tool() {
    { printf '#!/bin/sh\nadd=%s\n' "$2"; cat <<'TOOL'; } > "$1"
set -eu
out=$1
IFS=, read -r _ value < data/a.csv
value=$((value + add))
mkdir -p "$out/src"
printf '[package]\nname = "pathlib"\nversion = "0.1.0"\nedition = "2027"\n' > "$out/andlang.toml"
printf 'pub fn answer() -> i32 { %s }\n' "$value" > "$out/src/lib.and"
TOOL
    chmod +x "$1"
}
path_case() {
    (cd "$3" && PATH="$4" ANDLANG_CACHE_DIR="$2" "$driver" build "$1" -j 1 > "$log" 2>&1)
    grep -Fq 'generate   built' "$log"
    actual=$("$1/target/andl/debug/pathapp")
    test "$actual" = "$5"
}
rel_scratch=$tmp/path-rel
empty_scratch=$tmp/path-empty
mkdir -p "$rel_scratch/lookup" "$empty_scratch"
make_path_app "$tmp/path-rel-app"
make_path_app "$tmp/path-empty-app"
write_path_tool "$rel_scratch/lookup/pathgen-tool" 1
write_path_tool "$empty_scratch/pathgen-tool" 2
path_case "$tmp/path-rel-app" "$tmp/cache-rel" "$rel_scratch" "lookup:$PATH" 43
path_case "$tmp/path-empty-app" "$tmp/cache-empty" "$empty_scratch" ":$PATH" 44

# One program under two names, which answers by the name it was called by.
phase='a PATH tool is told apart by its name'
multi=$tmp/path-multi
mkdir "$multi"
write_path_tool "$multi/call-1" '${0##*-}'
cp "$multi/call-1" "$multi/call-2"
make_path_app "$tmp/path-multi-app"
for call in 1 2; do
    sed "s|^program = .*|program = \"call-$call\"|" "$tmp/path-multi-app/gen/generate.toml" > "$tmp/multi.toml"
    mv "$tmp/multi.toml" "$tmp/path-multi-app/gen/generate.toml"
    path_case "$tmp/path-multi-app" "$tmp/cache-multi" "$tmp" "$multi:$PATH" "$((42 + call))"
done

phase='a PATH tool is told apart by where it is'
where=$tmp/path-where
mkdir -p "$where/one" "$where/two"
write_path_tool "$where/one/pathgen-tool" '$(case $0 in (*/one/*) echo 1 ;; (*) echo 2 ;; esac)'
cp "$where/one/pathgen-tool" "$where/two/pathgen-tool"
make_path_app "$tmp/path-where-app"
path_case "$tmp/path-where-app" "$tmp/cache-where" "$tmp" "$where/one:$PATH" 43
path_case "$tmp/path-where-app" "$tmp/cache-where" "$tmp" "$where/two:$PATH" 44

phase='a PATH tool replaced while it is in use'
swap=$tmp/path-swap
mkdir "$swap"
write_path_tool "$swap/pathgen-tool" '$(cp "$0" "$0.new"; mv "$0.new" "$0"; echo 1)'
make_path_app "$tmp/path-swap-app"
if PATH="$swap:$PATH" ANDLANG_CACHE_DIR="$tmp/cache-swap" "$driver" build "$tmp/path-swap-app" -j 1 > "$log" 2>&1; then
    echo 'a replaced tool is accepted' >&2
    exit 1
fi
grep -Fq 'changed while the build was using it' "$log"

phase='a program in the generator directory runs as an executable'
local_app=$tmp/path-local-app
make_path_app "$local_app"
mkdir "$local_app/gen/tools"
write_path_tool "$local_app/gen/tools/gen" 3
sed 's|pathgen-tool|tools/gen|' "$local_app/gen/generate.toml" > "$tmp/local.toml"
mv "$tmp/local.toml" "$local_app/gen/generate.toml"
path_case "$local_app" "$tmp/cache-local" "$tmp" "$PATH" 45
chmod 644 "$local_app/gen/tools/gen"
if ANDLANG_CACHE_DIR="$tmp/cache-local" "$driver" build "$local_app" -j 1 > "$log" 2>&1; then
    echo 'a program without execute permission is accepted' >&2
    exit 1
fi
grep -Fq 'program tools/gen is not executable' "$log"
chmod 755 "$local_app/gen/tools/gen"
# Declared as an input too, it is still executable.
sed 's|"data/a.csv"|"data/a.csv", "tools/gen"|' "$local_app/gen/generate.toml" > "$tmp/local.toml"
mv "$tmp/local.toml" "$local_app/gen/generate.toml"
path_case "$local_app" "$tmp/cache-local" "$tmp" "$PATH" 45
# Refused on every system, also where a backslash or a colon is an ordinary
# character. The names are as TOML writes them.
missed=0
for bad in ../gen/tools/gen /bin/sh 'tools/..\\gen' 'tools\\gen' '..\\gen' 'C:gen' 'C:/gen' 'C:\\gen' '\\\\host\\share\\gen' tools/. tools/; do
    rm -rf "$tmp/bad-app"
    cp -R "$local_app" "$tmp/bad-app"
    BAD=$bad awk '/^program = / { print "program = \"" ENVIRON["BAD"] "\""; next } { print }' "$local_app/gen/generate.toml" > "$tmp/bad-app/gen/generate.toml"
    if "$driver" build "$tmp/bad-app" -j 1 > "$log" 2>&1 || ! grep -Fq 'must be a name on PATH or a path in' "$log"; then
        echo "program \"$bad\" is not refused as a path: $(tail -1 "$log")" >&2
        missed=1
    fi
done

phase='a program that is a link must stay in the generator directory'
rm -rf "$tmp/bad-app"
cp -R "$local_app" "$tmp/bad-app"
# A declared input may not be a link, so the program is not one here.
sed 's|, "tools/gen"||' "$local_app/gen/generate.toml" > "$tmp/bad-app/gen/generate.toml"
mv "$tmp/bad-app/gen/tools/gen" "$tmp/bad-app/gen/tools/real"
ln -s real "$tmp/bad-app/gen/tools/gen"
path_case "$tmp/bad-app" "$tmp/cache-link" "$tmp" "$PATH" 45
mv "$tmp/bad-app/gen/tools/real" "$tmp/outside-gen"
rm "$tmp/bad-app/gen/tools/gen"
ln -s "$tmp/outside-gen" "$tmp/bad-app/gen/tools/gen"
if "$driver" build "$tmp/bad-app" -j 1 > "$log" 2>&1 || ! grep -Fq 'is a link to a file outside' "$log"; then
    echo "a link to a program outside the directory is not refused: $(tail -1 "$log")" >&2
    missed=1
fi
rm -rf "$tmp/bad-app"
test "$missed" = 0

echo 'root generate provider checks passed'
