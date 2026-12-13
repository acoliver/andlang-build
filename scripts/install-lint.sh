#!/bin/sh
# Adds `andlang lint` to an installed toolchain (docs/design/lint.md):
#
#   PREFIX/lib/andlang/lint/parser.so      tree-sitter-andlang, compiled
#   PREFIX/lib/andlang/lint/rules/         the reviewed rules
#   PREFIX/lib/andlang/lint/rule-tests/    their fixtures and snapshots
#   PREFIX/lib/andlang/lint/VERSION        what it was made from
#
# The parser is generated from the grammar of the pinned compiler
# (third_party/andlang/grammar/tree-sitter-andlang), with the tree-sitter
# CLI version its package-lock.json pins, and compiled with the system C
# compiler. Generating it needs Node.js and npm, and network access for
# `npm ci`; nothing else in the toolchain does, which is why this is a
# separate step. ast-grep itself is not installed: `andlang lint` finds
# it on PATH and says what to do when it is missing.
#
#   scripts/install-lint.sh PREFIX
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
prefix=${1:?usage: scripts/install-lint.sh PREFIX}
grammar="$root/third_party/andlang/grammar/tree-sitter-andlang"
lib="$prefix/lib/andlang"
if [ ! -x "$lib/andlang-build" ]; then
    echo "install-lint: $prefix holds no toolchain; run scripts/install.sh $prefix first" >&2
    exit 2
fi
for tool in node npm cc; do
    if ! command -v "$tool" > /dev/null 2>&1; then
        echo "install-lint: needs $tool to generate and compile the Andlang parser" >&2
        exit 2
    fi
done
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-lint.XXXXXX")
trap 'rm -rf "$work"' EXIT
cp -R "$grammar/." "$work/grammar"
(cd "$work/grammar" && npm ci --no-audit --no-fund > "$work/npm.log" 2>&1) || { cat "$work/npm.log" >&2; exit 1; }
(cd "$work/grammar" && npx --no-install tree-sitter generate > "$work/generate.log" 2>&1) || { cat "$work/generate.log" >&2; exit 1; }
ts_version=$(cd "$work/grammar" && npx --no-install tree-sitter --version)
cc -shared -fPIC -O2 -I "$work/grammar/src" "$work/grammar/src/parser.c" "$work/grammar/src/scanner.c" -o "$work/parser.so"

stage="$lib/lint.stage.$$"
rm -rf "$stage"
mkdir -p "$stage"
cp "$work/parser.so" "$stage/parser.so"
cp -R "$root/lint/rules" "$stage/rules"
cp -R "$root/lint/rule-tests" "$stage/rule-tests"
{
    echo "grammar andlang $(git -C "$root/third_party/andlang" rev-parse HEAD)"
    echo "grammar-digest $(cat "$grammar/grammar.js" "$grammar/src/scanner.c" | shasum -a 256 | cut -d' ' -f1)"
    echo "generator $ts_version"
    echo "ast-grep 0.40"
} > "$stage/VERSION"
rm -rf "$lib/lint"
mv "$stage" "$lib/lint"
echo "install-lint: $lib/lint"
