#!/bin/sh
# Run by scripts/cargo.sh with the compiler environment already set.
# Two independent checkouts share one reviewed generator and one store.
set -eu
driver=$1
fixture=$2
tmp=$(mktemp -d "${TMPDIR:-/tmp}/andlang-cargo-shared.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/other"
export ANDLANG_CACHE_DIR="$tmp/store" ANDLANG_CARGO_INPUTS=../value.txt
for tool in cargo rustc; do
    real=$(command -v "$tool")
    cat > "$tmp/bin/$tool" <<SCRIPT
#!/bin/sh
echo "$tool \$1" >> "$tmp/log"
exec "$real" "\$@"
SCRIPT
    chmod +x "$tmp/bin/$tool"
done
export PATH="$tmp/bin:$PATH"
for app in a b; do
    cp -R "$fixture/app" "$tmp/$app"
    cp "$fixture/extras/build.rs" "$tmp/$app/rust/glue/"
    cp "$fixture/extras/lib.rs" "$tmp/$app/rust/glue/src/"
    echo 8 > "$tmp/$app/rust/value.txt"
done
ANDLANG_CARGO_REVIEW=show "$driver" build "$tmp/a" >"$tmp/show" 2>&1 || :
test ! -s "$tmp/log"
digest=$(sed -n 's/^Cargo review digest for glue: //p' "$tmp/show")
test ${#digest} -eq 64
export ANDLANG_CARGO_REVIEW="$digest"
"$driver" build "$tmp/a" &
first=$!
"$driver" build "$tmp/b" &
second=$!
wait "$first"
wait "$second"
test "$(grep -c '^cargo rustc$' "$tmp/log")" = 1
: > "$tmp/log"
for app in a b; do
    "$driver" build "$tmp/$app"
    test "$("$tmp/$app/target/andl/debug/app")" = 'commas: 11'
done
test ! -s "$tmp/log"

# A passed environment variable participates in the key, including
# the difference between absent and set. A changed tool version must
# also miss even when the sources and review stay the same.
TMPDIR="$tmp/other" "$driver" build "$tmp/a"
test "$(grep -c '^cargo rustc$' "$tmp/log")" = 1
: > "$tmp/log"
mv "$tmp/bin/rustc" "$tmp/bin/original"
cat > "$tmp/bin/rustc" <<SCRIPT
#!/bin/sh
if [ "\$1" = -vV ]; then
    "$tmp/bin/original" "\$@" || exit 1
    echo 'test toolchain revision'
    exit 0
fi
exec "$tmp/bin/original" "\$@"
SCRIPT
chmod +x "$tmp/bin/rustc"
"$driver" build "$tmp/a"
test "$(grep -c '^cargo rustc$' "$tmp/log")" = 1
test "$("$tmp/a/target/andl/debug/app")" = 'commas: 11'
echo 'shared provider, environment and toolchain checks passed'
