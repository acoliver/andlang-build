#!/bin/sh
# Installs the toolchain into PREFIX (default: out/install):
#
#   PREFIX/bin/andlang                 the dispatcher (cmd/andlang)
#   PREFIX/bin/cargo-andlang           `cargo andlang`, which runs `andlang cargo`
#   PREFIX/lib/andlang/compiler        the compiler, built from the seed
#   PREFIX/lib/andlang/compiler.rev    the compiler's source revision
#   PREFIX/lib/andlang/andlang-build   the store-backed build tool
#   PREFIX/lib/andlang/std, runtime    the standard library and runtime
#   PREFIX/lib/andlang/files           what the installation put in PREFIX
#
# Everything is built from the C seed with only a C compiler. The
# installed tree needs nothing from this repository: the dispatcher finds
# the rest from its own path. PREFIX is replaced whole, so it may hold only
# an earlier installation. Files are staged and moved into place: a failed
# install leaves PREFIX as it was, or says where the earlier one is.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/third_party/andlang"
prefix=${1:-$root/out/install}
while [ "${prefix%/}" != "$prefix" ]; do
    prefix=${prefix%/}
done
if [ -z "$prefix" ]; then
    echo "install: the prefix cannot be /" >&2
    exit 2
fi
. "$root/scripts/compiler-layout.sh"
resolve_layout_checkout_bound "$src" install
. "$root/scripts/installed-files.sh"
toolchain=$(
    printf '%s\n' 'd ./bin' 'd ./lib' 'd ./lib/andlang' 'd ./lib/andlang/std' 'd ./lib/andlang/runtime' \
        'f ./bin/andlang' 'f ./bin/cargo-andlang' 'f ./lib/andlang/compiler' 'f ./lib/andlang/compiler.rev' \
        'f ./lib/andlang/andlang-build' 'f ./lib/andlang/files' &&
        list_below "$ANDLANG_STD_DIR" lib/andlang/std &&
        list_below "$ANDLANG_RUNTIME_DIR" lib/andlang/runtime
)
# Fails if the tree $1 holds anything the installation did not put there.
# One from before the lists were kept may hold what this one installs.
# Replacing a link deletes nothing it leads to, so a link passes.
only_toolchain() {
    if [ -L "$1" ]; then
        return 0
    fi
    known=$toolchain
    if [ -f "$1/lib/andlang/files" ]; then
        known=$(cat "$1/lib/andlang/files") || return 1
    fi
    if [ -f "$1/lib/andlang/lint/files" ]; then
        lint=$(cat "$1/lib/andlang/lint/files") || return 1
    elif [ -f "$1/lib/andlang/files" ]; then
        # install-lint.sh writes its list wherever this one is kept.
        lint=
    else
        lint=$(lint_files "$root") || return 1
    fi
    lint=$(printf '%s\n' "$lint" | below lib/andlang/lint) || return 1
    known="$known
d ./lib/andlang/lint
$lint"
    present=$(list_tree "$1") || return 1
    other=$(not_listed "$known" "$present") || return 1
    if [ -n "$other" ]; then
        echo "install: $prefix holds files that are not the toolchain's, and an install would delete them:" >&2
        echo "$other" | head -5 | cut -c3- >&2
        return 1
    fi
}
# Fails if PREFIX is gone because another install moved it aside: one still
# running, or one killed between its two moves.
not_moved_aside() {
    if [ -e "$prefix" ] || [ -L "$prefix" ]; then
        return 0
    fi
    for aside in "$prefix".install.*/old; do
        if [ -e "$aside" ] || [ -L "$aside" ]; then
            echo "install: another install moved $prefix to $aside; if none is running, move it back or remove it" >&2
            return 1
        fi
    done
}
not_moved_aside || exit 2
if [ -e "$prefix" ]; then
    only_toolchain "$prefix" || exit 2
fi

"$root/scripts/bootstrap.sh" > /dev/null
mkdir -p "$(dirname "$prefix")"
# A new directory beside the prefix, so nothing in it is anyone else's.
work=$(mktemp -d "$prefix.install.XXXXXX")
name="stage-${work##*.}"
stage="$work/$name"
old="$work/old"
# Until the new tree is in place, any exit puts the old one back.
undo() {
    # A link moved here may lead nowhere from here.
    if { [ -e "$old" ] || [ -L "$old" ]; } && { [ -e "$prefix" ] || [ -L "$prefix" ] || ! mv "$old" "$prefix"; }; then
        echo "install: the previous installation is in $old" >&2
        return
    fi
    rm -rf "$work"
}
trap undo EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$stage/bin" "$stage/lib/andlang"

build() {
    ANDLANG_CACHE_DIR="$root/out/cache" "$root/scripts/andlang" build --release --error-format=short "$1" -o "$2"
}
cp "$root/out/bin/andlang" "$stage/lib/andlang/compiler"
cp "$root/out/bin/andlang.rev" "$stage/lib/andlang/compiler.rev"
# Another bootstrap may have replaced the compiler and not yet its revision.
copied="$(cat "$stage/lib/andlang/compiler.rev") $(cksum < "$stage/lib/andlang/compiler")"
if [ "$(cat "$root/out/bin/andlang.sum")" != "$copied" ]; then
    echo "install: the compiler was replaced during the install; run it again" >&2
    exit 1
fi
cp -R "$ANDLANG_STD_DIR" "$stage/lib/andlang/std"
cp -R "$ANDLANG_RUNTIME_DIR" "$stage/lib/andlang/runtime"
build "$root/cmd/andlang-build" "$stage/lib/andlang/andlang-build"
build "$root/cmd/andlang" "$stage/bin/andlang"
build "$root/cmd/cargo-andlang" "$stage/bin/cargo-andlang"
printf '%s\n' "$toolchain" > "$stage/lib/andlang/files"

# Copy rather than move: undo needs the whole previous installation.
# Do not take ownership of anything added since only_toolchain checked it.
keep_lint() {
    dest="$stage/lib/andlang/lint"
    cp -RpP "$old/lib/andlang/lint" "$dest"
    checked=$(printf '%s\n' "$present" | sed -n 's|^\([df]\) \./lib/andlang/lint/|\1 ./|p')
    [ ! -L "$dest" ] || exit 1
    copied=$(list_tree "$dest")
    added=$(not_listed "$checked" "$copied")
    missing=$(not_listed "$copied" "$checked")
    if [ -n "$added$missing" ]; then
        echo "install: the lint files changed during the install" >&2
        exit 1
    fi
    # Once the toolchain has a list, lint needs its own on the next install.
    if [ ! -f "$old/lib/andlang/files" ] && [ ! -f "$dest/files" ]; then
        printf '%s\n' 'f ./files' "$checked" > "$dest/files"
    fi
}

# From here a signal waits: the moves are finished or undone.
trap '' HUP INT TERM
not_moved_aside || exit 1
if [ -e "$prefix" ] || [ -L "$prefix" ]; then
    mv "$prefix" "$old"
    # The builds took a while, so what was moved is checked too.
    only_toolchain "$old" || exit 1
    if [ ! -L "$old" ]; then
        chmod "$(stat -c %a "$old" 2> /dev/null || stat -f %Lp "$old")" "$stage"
        if [ -d "$old/lib/andlang/lint" ]; then
            keep_lint
        fi
    fi
fi
mv "$stage" "$prefix"
# mv puts the new tree inside a directory made there meanwhile.
if [ -e "$prefix/$name" ]; then
    mv "$prefix/$name" "$stage"
    echo "install: something else created $prefix during the install" >&2
    exit 1
fi
trap - EXIT
if { [ -e "$old" ] || [ -L "$old" ]; } && ! remove_listed "$old" "${present:-}"; then
    echo "install: what is left of the previous installation is in $old" >&2
else
    rm -rf "$work" || echo "install: could not remove $work" >&2
fi
echo "install: $prefix"
