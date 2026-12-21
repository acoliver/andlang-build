#!/bin/sh
# Regression tests for compiler-layout.sh. Fast and offline: every case
# builds a fake checkout in a temp directory and runs the helper in a
# child shell, so inherited ANDLANG_STD_DIR / ANDLANG_RUNTIME_DIR can be
# set, unset, empty, one or both, independently of this script.
#
# The four directories std, runtime, stage0/std and stage0/runtime give
# 16 combinations. Exactly two are valid: std+runtime only, and
# stage0/std+stage0/runtime only. The other 14 (partial, mixed, both,
# neither) must fail, under every override policy.
set -eu

scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/compiler-layout-test.XXXXXX")
trap 'rm -rf "$work"' EXIT

# probe MODE CHECKOUT [std] [runtime]
# Runs one resolver in a child shell. Each value is -, + or an explicit
# path: - unsets the variable, + sets it to an existing directory, and a
# path sets it verbatim. Prints the resolved pair on stdout.
probe() {
    _mode=$1 _co=$2 _std=${3:--} _rt=${4:--}
    sh -c '
        . "$1"
        case "$3" in
            -) unset ANDLANG_STD_DIR ;;
            +) ANDLANG_STD_DIR=/explicit/std ;;
            *) ANDLANG_STD_DIR=$3 ;;
        esac
        case "$4" in
            -) unset ANDLANG_RUNTIME_DIR ;;
            +) ANDLANG_RUNTIME_DIR=/explicit/runtime ;;
            *) ANDLANG_RUNTIME_DIR=$4 ;;
        esac
        case "$2" in
            discover) discover_layout "$5" probe ;;
            wrapper) resolve_layout "$5" probe ;;
            bound) resolve_layout_checkout_bound "$5" probe ;;
        esac
        case "$2" in discover) exit ;; esac
        printf "%s\n%s\n" "${ANDLANG_STD_DIR-}" "${ANDLANG_RUNTIME_DIR-}"
    ' _ "$scripts/compiler-layout.sh" "$_mode" "$_std" "$_rt" "$_co" 2>"$work/err"
}

# make_checkout NAME MASK
# Builds a checkout whose four directories follow MASK, a 4-character
# string in the order std runtime stage0/std stage0/runtime.
make_checkout() {
    _name=$1 _mask=$2 _co="$work/$_name"
    mkdir -p "$_co"
    case "$_mask" in 1*) mkdir -p "$_co/std" ;; esac
    case "$_mask" in ?1*) mkdir -p "$_co/runtime" ;; esac
    case "$_mask" in ??1*) mkdir -p "$_co/stage0/std" ;; esac
    case "$_mask" in ???1) mkdir -p "$_co/stage0/runtime" ;; esac
    printf '%s' "$_co"
}

fail() { echo "compiler-layout-test: $*" >&2; exit 1; }

# The 16 combinations, by mask. 1100 is std+runtime only, 0011 is
# stage0/std+stage0/runtime only; every other mask must be rejected.
for mask in 0000 0001 0010 0011 0100 0101 0110 0111 1000 1001 1010 1011 1100 1101 1110 1111; do
    co=$(make_checkout "co-$mask" "$mask")
    case "$mask" in
        1100)
            want="$co/std
$co/runtime"
            ;;
        0011)
            want="$co/stage0/std
$co/stage0/runtime"
            ;;
        *)
            if probe discover "$co" >"$work/out"; then
                fail "mask $mask: discover_layout accepted $co"
            fi
            if probe wrapper "$co" >"$work/out"; then
                fail "mask $mask: resolve_layout accepted $co"
            fi
            if probe bound "$co" >"$work/out"; then
                fail "mask $mask: resolve_layout_checkout_bound accepted $co"
            fi
            continue
            ;;
    esac
    got=$(probe discover "$co") || fail "mask $mask: discover_layout rejected $co"
    [ "$got" = "$want" ] || fail "mask $mask: discover_layout printed '$got', want '$want'"
    got=$(probe wrapper "$co") || fail "mask $mask: resolve_layout rejected $co"
    [ "$got" = "$want" ] || fail "mask $mask: resolve_layout printed '$got', want '$want'"
    got=$(probe bound "$co") || fail "mask $mask: resolve_layout_checkout_bound rejected $co"
    [ "$got" = "$want" ] || fail "mask $mask: resolve_layout_checkout_bound printed '$got', want '$want'"
done

# Inherited environment, against both valid layouts. For each layout the
# wrapper keeps an explicit value and fills only an unset or empty one,
# while the checkout-bound resolver ignores both values and uses the
# checkout. A wrapper with both values set never consults the checkout,
# so even an invalid one is accepted.
for mask in 1100 0011; do
    co=$(make_checkout "env-$mask" "$mask")
    case "$mask" in
        1100) want="$co/std
$co/runtime" ;;
        0011) want="$co/stage0/std
$co/stage0/runtime" ;;
    esac
    # Nothing inherited: both policies take the checkout.
    got=$(probe wrapper "$co") || fail "mask $mask: wrapper with no env failed"
    [ "$got" = "$want" ] || fail "mask $mask: wrapper with no env printed '$got', want '$want'"
    got=$(probe bound "$co") || fail "mask $mask: bound with no env failed"
    [ "$got" = "$want" ] || fail "mask $mask: bound with no env printed '$got', want '$want'"
    # Both inherited: the wrapper keeps them, the bound resolver drops them.
    got=$(probe wrapper "$co" + +) || fail "mask $mask: wrapper with both env failed"
    [ "$got" = "/explicit/std
/explicit/runtime" ] || fail "mask $mask: wrapper with both env printed '$got'"
    got=$(probe bound "$co" + +) || fail "mask $mask: bound with both env failed"
    [ "$got" = "$want" ] || fail "mask $mask: bound with both env printed '$got', want '$want'"
    # Only std inherited: the wrapper keeps std and takes runtime from the
    # checkout; the bound resolver drops both.
    _nl='
'
    want_std=${want%%"$_nl"*}
    want_rt=${want#*"$_nl"}
    got=$(probe wrapper "$co" + -) || fail "mask $mask: wrapper with std env failed"
    [ "$got" = "/explicit/std
$want_rt" ] || fail "mask $mask: wrapper with std env printed '$got'"
    got=$(probe bound "$co" + -) || fail "mask $mask: bound with std env failed"
    [ "$got" = "$want" ] || fail "mask $mask: bound with std env printed '$got', want '$want'"
    # Only runtime inherited: the wrapper keeps runtime and takes std from
    # the checkout; the bound resolver drops both.
    got=$(probe wrapper "$co" - +) || fail "mask $mask: wrapper with runtime env failed"
    [ "$got" = "$want_std
/explicit/runtime" ] || fail "mask $mask: wrapper with runtime env printed '$got'"
    got=$(probe bound "$co" - +) || fail "mask $mask: bound with runtime env failed"
    [ "$got" = "$want" ] || fail "mask $mask: bound with runtime env printed '$got', want '$want'"
    # Empty values count as unset for the wrapper, and are dropped by the
    # bound resolver.
    got=$(probe wrapper "$co" "" "") || fail "mask $mask: wrapper with empty env failed"
    [ "$got" = "$want" ] || fail "mask $mask: wrapper with empty env printed '$got', want '$want'"
    got=$(probe bound "$co" "" "") || fail "mask $mask: bound with empty env failed"
    [ "$got" = "$want" ] || fail "mask $mask: bound with empty env printed '$got', want '$want'"
done

# The wrapper with both values set does not consult the checkout at all:
# a checkout with no valid pair still resolves from the environment.
co=$(make_checkout "both-env-0000" 0000)
got=$(probe wrapper "$co" + +) || fail "wrapper with both env consulted an empty checkout"
[ "$got" = "/explicit/std
/explicit/runtime" ] || fail "wrapper with both env printed '$got'"

# Discovery must not set variables or leak helper state: after a
# successful resolve the _andlang_* temporaries are gone, and a second
# resolve in the same shell still works.
sh -c '
    . "$1"
    unset ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
    resolve_layout "$2" probe
    for v in _andlang_nl _andlang_layout _andlang_layout_std _andlang_layout_runtime; do
        eval "[ -z \"\${$v+x}\" ]" || { echo "leaked $v" >&2; exit 1; }
    done
    unset ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
    resolve_layout_checkout_bound "$2" probe
    for v in _andlang_nl _andlang_layout _andlang_layout_std _andlang_layout_runtime; do
        eval "[ -z \"\${$v+x}\" ]" || { echo "leaked $v" >&2; exit 1; }
    done
' _ "$scripts/compiler-layout.sh" "$work/env-1100" || fail "helper polluted shared variables"

echo "compiler-layout-test: ok"
