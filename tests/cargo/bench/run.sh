#!/bin/sh
# Run after scripts/cargo.sh. The driver trace supplies elapsed nanoseconds.
# Count driver tool launches and Cargo's non-fresh compiler artifacts separately.
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
fixture="$root/tests/cargo/fixture"
driver="$root/out/bin/andlang-build"
export ANDLANG_COMPILER="$root/out/bin/andlang"
. "$root/scripts/compiler-layout.sh"
resolve_layout_checkout_bound "$root/third_party/andlang" "cargo bench"
export ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
tmp=$(mktemp -d "${TMPDIR:-/tmp}/andlang-cargo-bench.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
for tool in cargo rustc; do
    real=$(command -v "$tool")
    cat >"$tmp/bin/$tool" <<SCRIPT
#!/bin/sh
echo $tool >> "$tmp/tools"
if [ "$tool" = cargo ] && [ "\$1" = rustc ]; then
    "$real" "\$@" > "$tmp/messages.\$\$" || exit 1
    cat "$tmp/messages.\$\$" >> "$tmp/artifacts"
    cat "$tmp/messages.\$\$"
else
    exec "$real" "\$@"
fi
SCRIPT
    chmod +x "$tmp/bin/$tool"
done
export PATH="$tmp/bin:$PATH"
measure() {
    : > "$tmp/tools"
    : > "$tmp/artifacts"
    "$driver" build "$app" >/dev/null
    "$app/target/andl/debug/app" >&2
    trace="$app/target/andl/debug/build.json"
    ns=$(sed -n 's/.*"total_ns":\([0-9]*\).*/\1/p' "$trace")
    cargo=$(grep -c '^cargo$' "$tmp/tools" || :)
    rustc=$(grep -c '^rustc$' "$tmp/tools" || :)
    compiled=$(grep '"reason":"compiler-artifact"' "$tmp/artifacts" | grep -c '"fresh":false' || :)
    echo "$graph $policy $1 $ns $cargo $rustc $compiled $(du -sk "$ANDLANG_CACHE_DIR" | awk '{print $1}')"
}
echo 'graph policy step ns cargo rustc nonfresh store_KiB'
for graph in script serde large; do
    for policy in ordinary reviewed; do
        app="$tmp/$graph-$policy"
        cp -R "$fixture/app" "$app"
        export ANDLANG_CACHE_DIR="$app-store" ANDLANG_CARGO_REVIEW='' ANDLANG_CARGO_INPUTS=''
        if [ "$graph" = script ]; then
            cp "$fixture/extras/build.rs" "$app/rust/glue/"
            cp "$fixture/extras/lib.rs" "$app/rust/glue/src/"
            echo 8 > "$app/rust/value.txt"
            export ANDLANG_CARGO_INPUTS=../value.txt
        else
            rm -rf "$app/rust/glue"
            cp -R "$root/tests/cargo/bench/$graph" "$app/rust/glue"
        fi
        if [ "$policy" = reviewed ]; then
            ANDLANG_CARGO_REVIEW=show "$driver" build "$app" >"$tmp/show" 2>&1 || :
            digest=$(sed -n 's/^Cargo review digest for glue: //p' "$tmp/show")
            test ${#digest} -eq 64
            # These fixed benchmark fixtures are the scope of this approval.
            export ANDLANG_CARGO_REVIEW="$digest"
            rm -rf "$ANDLANG_CACHE_DIR" "$app/target"
        fi
        measure cold
        for i in 1 2 3 4 5; do
            measure warm
            if [ "$policy" = reviewed ]; then test "$cargo:$rustc" = 0:0; fi
        done
        for i in 1 2 3 4 5; do
            sed "s/commas/label$i/g" "$fixture/app/src/main.and" > "$app/src/main.and"
            measure edit
            if [ "$policy" = reviewed ]; then test "$cargo:$rustc" = 0:0; fi
        done
    done
done
