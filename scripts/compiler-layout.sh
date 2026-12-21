#!/bin/sh
# Sourced by scripts that need the compiler checkout's std and runtime
# directories. Gate 7 moved them from stage0/std and stage0/runtime to
# std and runtime; both layouts are accepted, and only a complete pair
# is used.
#
#   . "$(dirname "$0")/compiler-layout.sh"
#   resolve_layout CHECKOUT CALLER
#
# Sets ANDLANG_STD_DIR and ANDLANG_RUNTIME_DIR for whichever is unset, from
# the complete pair in CHECKOUT. An explicit value is never replaced. A
# checkout holding both pairs, or neither complete pair, is an error.
resolve_layout() {
    if [ -d "$1/std" ] && [ -d "$1/runtime" ] && \
       { [ -d "$1/stage0/std" ] || [ -d "$1/stage0/runtime" ]; }; then
        echo "$2: $1 holds both std and runtime and stage0/std and stage0/runtime" >&2
        exit 1
    fi
    if [ -d "$1/std" ] && [ -d "$1/runtime" ]; then
        std="$1/std"
        runtime="$1/runtime"
    elif [ -d "$1/stage0/std" ] && [ -d "$1/stage0/runtime" ]; then
        std="$1/stage0/std"
        runtime="$1/stage0/runtime"
    else
        echo "$2: $1 holds neither std and runtime nor stage0/std and stage0/runtime" >&2
        exit 1
    fi
    if [ -z "${ANDLANG_STD_DIR:-}" ]; then ANDLANG_STD_DIR="$std"; fi
    if [ -z "${ANDLANG_RUNTIME_DIR:-}" ]; then ANDLANG_RUNTIME_DIR="$runtime"; fi
}
