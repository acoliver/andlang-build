#!/bin/sh
# Sourced by scripts that need the compiler checkout's std and runtime
# directories. Gate 7 moved them from stage0/std and stage0/runtime to
# std and runtime; both layouts are accepted, and only a complete pair
# from one layout is used.
#
#   . "$(dirname "$0")/compiler-layout.sh"
#   resolve_layout CHECKOUT CALLER
#
# Discovery and override policy are separate:
#
#   discover_layout CHECKOUT CALLER
#       Prints the std and runtime directories, one per line, for the
#       unambiguous complete pair in CHECKOUT. Exactly one layout must
#       be present in full and the other must be absent entirely: of the
#       16 combinations of the four directories, only std+runtime and
#       only stage0/std+stage0/runtime are valid. Partial, mixed, both
#       and neither are errors. Sets no variables.
#
#   resolve_layout CHECKOUT CALLER
#       Wrapper policy, as the wrappers behaved before Gate 7: an
#       explicit ANDLANG_STD_DIR or ANDLANG_RUNTIME_DIR is kept, and
#       only an unset or empty one is filled from the discovered pair.
#       When both are set the checkout is not consulted at all.
#
#   resolve_layout_checkout_bound CHECKOUT CALLER
#       Checkout-bound policy, as bootstrap, the installer and the
#       bench driver behaved before Gate 7: inherited
#       ANDLANG_STD_DIR and ANDLANG_RUNTIME_DIR are ignored and both
#       are set from the discovered pair.
discover_layout() {
    if [ -d "$1/std" ] && [ -d "$1/runtime" ] && \
       [ ! -d "$1/stage0/std" ] && [ ! -d "$1/stage0/runtime" ]; then
        printf '%s\n%s\n' "$1/std" "$1/runtime"
        return 0
    fi
    if [ -d "$1/stage0/std" ] && [ -d "$1/stage0/runtime" ] && \
       [ ! -d "$1/std" ] && [ ! -d "$1/runtime" ]; then
        printf '%s\n%s\n' "$1/stage0/std" "$1/stage0/runtime"
        return 0
    fi
    echo "$2: $1 holds neither a complete std and runtime pair nor a complete stage0/std and stage0/runtime pair, or holds both" >&2
    return 1
}

# Splits the two lines discover_layout prints into _andlang_layout_std
# and _andlang_layout_runtime, exiting on a discovery error. The caller
# unsets the _andlang_layout_* variables it uses, so the helper leaves
# no shared variable behind.
_andlang_split_layout() {
    _andlang_nl='
'
    _andlang_layout=$(discover_layout "$1" "$2") || exit 1
    _andlang_layout_std=${_andlang_layout%%"$_andlang_nl"*}
    _andlang_layout_runtime=${_andlang_layout#*"$_andlang_nl"}
}

resolve_layout() {
    if [ -n "${ANDLANG_STD_DIR:-}" ] && [ -n "${ANDLANG_RUNTIME_DIR:-}" ]; then
        return 0
    fi
    _andlang_split_layout "$1" "$2"
    if [ -z "${ANDLANG_STD_DIR:-}" ]; then
        ANDLANG_STD_DIR="$_andlang_layout_std"
    fi
    if [ -z "${ANDLANG_RUNTIME_DIR:-}" ]; then
        ANDLANG_RUNTIME_DIR="$_andlang_layout_runtime"
    fi
    unset _andlang_nl _andlang_layout _andlang_layout_std _andlang_layout_runtime
}

resolve_layout_checkout_bound() {
    _andlang_split_layout "$1" "$2"
    ANDLANG_STD_DIR="$_andlang_layout_std"
    ANDLANG_RUNTIME_DIR="$_andlang_layout_runtime"
    unset _andlang_nl _andlang_layout _andlang_layout_std _andlang_layout_runtime
}
