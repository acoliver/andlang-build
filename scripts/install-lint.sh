#!/bin/sh
# Adds `andlang lint` to an installed toolchain (docs/design/lint.md):
#
#   PREFIX/lib/andlang/lint/parser.so      tree-sitter-andlang, compiled
#   PREFIX/lib/andlang/lint/rules/         the reviewed rules
#   PREFIX/lib/andlang/lint/rule-tests/    their fixtures and snapshots
#   PREFIX/lib/andlang/lint/VERSION        what it was made from
#   PREFIX/lib/andlang/lint/files          what this put there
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
prefix=$(cd "$prefix" && pwd)
lib="$prefix/lib/andlang"
tmp=$(cd "${TMPDIR:-/tmp}" && pwd)
# Everything below is relative to this directory, so that nothing is put in
# another one that takes its name meanwhile.
cd "$lib"
# Through a link the files would go into, and replace, another directory's.
for dir in "$prefix/lib" "$lib" "$lib/lint"; do
    if [ -L "$dir" ]; then
        echo "install-lint: $dir is a link; remove it, or name the prefix it leads to" >&2
        exit 2
    fi
done
. "$root/scripts/installed-files.sh"
installed=$(lint_files "$root")
# Fails if the directory $1 holds anything this script did not put there.
only_lint() {
    known=$installed
    if [ -f "$1/files" ]; then
        known=$(cat "$1/files") || return 1
    elif [ -f files ]; then
        # An install that keeps lists is newer than any lint without one.
        known=
    fi
    present=$(list_tree "$1") || return 1
    other=$(not_listed "$known" "$present") || return 1
    if [ -n "$other" ]; then
        echo "install-lint: $lib/lint holds files this did not install, and would delete them:" >&2
        echo "$other" | head -5 | cut -c3- >&2
        return 1
    fi
}
# Fails if the files are gone because another run moved them aside: one still
# running, or one killed between its two moves.
not_moved_aside() {
    if [ -e lint ] || [ -L lint ]; then
        return 0
    fi
    for aside in lint.install.*/old; do
        if [ -e "$aside" ] || [ -L "$aside" ]; then
            echo "install-lint: another run moved $lib/lint to $lib/$aside; if none is running, move it back or remove it" >&2
            return 1
        fi
    done
}
not_moved_aside || exit 2
if [ -e lint ]; then
    only_lint lint || exit 2
fi
for tool in node npm cc; do
    if ! command -v "$tool" > /dev/null 2>&1; then
        echo "install-lint: needs $tool to generate and compile the Andlang parser" >&2
        exit 2
    fi
done
work=$(mktemp -d "$tmp/andlang-lint.XXXXXX")
place=
# Until the new files are in place, any exit puts the old ones back.
undo() {
    if [ -n "$place" ]; then
        if { [ -e "$place/old" ] || [ -L "$place/old" ]; } && { [ -e lint ] || [ -L lint ] || ! mv "$place/old" lint; }; then
            echo "install-lint: the previous files are in $lib/$place/old" >&2
        else
            rm -rf "$place"
        fi
    fi
    rm -rf "$work"
}
trap undo EXIT
trap 'exit 1' HUP INT TERM
cp -R "$grammar/." "$work/grammar"
(cd "$work/grammar" && npm ci --no-audit --no-fund > "$work/npm.log" 2>&1) || { cat "$work/npm.log" >&2; exit 1; }
(cd "$work/grammar" && npx --no-install tree-sitter generate > "$work/generate.log" 2>&1) || { cat "$work/generate.log" >&2; exit 1; }
ts_version=$(cd "$work/grammar" && npx --no-install tree-sitter --version)
cc -shared -fPIC -O2 -I "$work/grammar/src" "$work/grammar/src/parser.c" "$work/grammar/src/scanner.c" -o "$work/parser.so"

place=$(mktemp -d lint.install.XXXXXX)
name="stage-${place##*.}"
stage="$place/$name"
mkdir "$stage"
# Read before VERSION is written: a failure inside `echo` would be lost.
revision=$(git -C "$root/third_party/andlang" rev-parse HEAD)
cat "$grammar/grammar.js" "$grammar/src/scanner.c" > "$work/digested"
digest=$(shasum -a 256 "$work/digested")
cp "$work/parser.so" "$stage/parser.so"
cp -R "$root/lint/rules" "$stage/rules"
cp -R "$root/lint/rule-tests" "$stage/rule-tests"
{
    echo "grammar andlang $revision"
    echo "grammar-digest ${digest%% *}"
    echo "generator $ts_version"
    echo "ast-grep 0.40"
} > "$stage/VERSION"
printf '%s\n' "$installed" > "$stage/files"
# From here a signal waits: the moves are finished or undone.
trap '' HUP INT TERM
if ! [ "$lib" -ef . ]; then
    echo "install-lint: $lib was replaced during the install" >&2
    exit 1
fi
not_moved_aside || exit 1
if [ -e lint ] || [ -L lint ]; then
    mv lint "$place/old"
    # The build took a while, so what was moved is checked too.
    if [ -L "$place/old" ]; then
        echo "install-lint: $lib/lint became a link during the install" >&2
        exit 1
    fi
    only_lint "$place/old" || exit 1
    chmod "$(stat -c %a "$place/old" 2> /dev/null || stat -f %Lp "$place/old")" "$stage"
fi
mv "$stage" lint
# mv puts the new files inside a directory made there meanwhile.
if [ -e "lint/$name" ]; then
    mv "lint/$name" "$stage"
    echo "install-lint: something else created $lib/lint during the install" >&2
    exit 1
fi
trap - EXIT
if [ -e "$place/old" ] && ! remove_listed "$place/old" "$present"; then
    echo "install-lint: what is left of the previous files is in $lib/$place/old" >&2
    place=
fi
rm -rf "$work" ${place:+"$place"} || echo "install-lint: could not remove $work or $lib/$place" >&2
echo "install-lint: $lib/lint"
