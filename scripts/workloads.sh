#!/bin/sh
# Runs the real-workload layer of acoliver/andlang#24 (tests/workloads):
# real-disunity with its cascade refresh policy replaced by an Andlang
# library, through the exported crate, statically and managed, against the
# original Rust. Needs git, cargo and rustc, and network access the first
# time, to clone real-disunity and fetch its crates; the measured steps
# then run offline. STEPS edits of each kind per arm, default 5.
#
#   scripts/workloads.sh [STEPS]
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
pin=57e96002a6a917d5122fedc7f1c031149d0b47fb
out="$root/out/workloads"
mkdir -p "$out"
"$root/scripts/install.sh" "$out/toolchain" > /dev/null
"$root/scripts/andlang" build --error-format=short "$root/tests/workloads" -o "$root/out/bin/workloads"
source="$out/real-disunity"
if [ ! -d "$source/.git" ]; then
    git clone -q https://github.com/acoliver/real-disunity.git "$source"
fi
git -C "$source" fetch -q origin "$pin" 2>/dev/null || true
git -C "$source" -c advice.detachedHead=false checkout -q "$pin"
(cd "$source" && cargo fetch -q)
echo "== pins"
echo "  andlang-build  $(git -C "$root" rev-parse --short HEAD)$(git -C "$root" diff --quiet HEAD -- cmd pkgs tests/workloads || echo ' (with local changes)')"
echo "  compiler       $(git -C "$root/third_party/andlang" rev-parse --short HEAD)"
echo "  real-disunity  $(git -C "$source" rev-parse --short HEAD)"
echo "  cargo          $(cargo --version)"
echo "  rustc          $(rustc --version)"
echo "  cc             $(cc --version | head -1)"
echo "== machine"
"$root/scripts/machine.sh" | sed 's/^/  /'
echo "== steps"
tmp=${TMPDIR:-/tmp}
work="${tmp%/}/andlang-workloads-$$"
PATH="$out/toolchain/bin:$PATH"
export PATH
status=0
"$root/out/bin/workloads" "$root/tests/workloads" "$source" "$work" "${1:-5}" || status=$?
# A failed run keeps its copies and every step's output for diagnosis.
if [ $status -eq 0 ]; then
    rm -rf "$work"
else
    echo "workloads: kept $work" >&2
fi
exit $status
