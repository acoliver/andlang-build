#!/bin/sh
# Runs the concurrent-worktree check of acoliver/andlang#20
# (tests/worktrees): N worktrees, default 20, built together against one
# store. Optional second argument: where to write the results as JSON.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/andlang-build" > /dev/null 2>&1 || true
"$root/scripts/andlang" build --release --error-format=short "$root/tests/worktrees" -o "$root/out/bin/worktrees"
src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
ANDLANG_STD_DIR=${ANDLANG_STD_DIR:-$src/stage0/std}
ANDLANG_RUNTIME_DIR=${ANDLANG_RUNTIME_DIR:-$src/stage0/runtime}
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
exec "$root/out/bin/worktrees" "$root/out/bin/andlang-build" "$@"
