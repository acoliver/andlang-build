#!/bin/sh
# Runs every package's tests: each pkgs/NAME/test is an executable package
# whose entry module holds the @test functions (andlang test only collects
# tests from the entry module). Replaced by `andlang test --workspace` once
# the toolchain can run itself.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/compiler-layout-test.sh"
"$root/scripts/bootstrap.sh"
failed=0
for t in "$root"/pkgs/*/test; do
    [ -f "$t/andlang.toml" ] || continue
    name=$(basename "$(dirname "$t")")
    echo "== $name"
    # Tests that read fixtures use paths relative to their test package.
    if ! (cd "$t" && "$root/scripts/andlang" test --error-format=short .); then
        failed=1
    fi
done
exit $failed
