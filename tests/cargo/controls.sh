#!/bin/sh
# Negative controls for tests/cargo. Run by hand; needs python3.
#
# Removes one safeguard from pkgs/build/src/cargo.and at a time and shows
# which check of scripts/cargo.sh then fails. The file is restored after
# each control and compared with the original at the end. A control whose
# edit does not apply reports no result. A safeguard with no failing check
# is untested, which is the thing this script exists to find.
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
f="$root/pkgs/build/src/cargo.and"
good=/tmp/cargo.and.good
cp "$f" "$good"

control() { # label, text to replace (must occur once), replacement
    cp "$good" "$f"
    python3 "$root/tests/cargo/replace-once.py" "$f" "$2" "$3"
    if cmp -s "$good" "$f"; then
        echo "== $1: the edit did not apply; no result"
        return
    fi
    "$root/scripts/cargo.sh" > "/tmp/cargo-control-$1.log" 2>&1
    echo "== $1: exit $? ok=$(grep -c '^  ok' "/tmp/cargo-control-$1.log") fail=$(grep -c '^  FAIL' "/tmp/cargo-control-$1.log")"
    grep -E '^  FAIL|^src/|error\[|^panic' "/tmp/cargo-control-$1.log" | cut -c1-200
    cp "$good" "$f"
}

control outside-file-not-checked \
    'if !real.as_str().starts_with(inside.as_str()) {' \
    'if false {'
control change-during-build-not-checked \
    'first_difference(inputs.files[..], after.files[..])' \
    'first_difference(after.files[..], after.files[..])'
control build-script-result-published \
    'var publish_as: str? = None' \
    'var publish_as: str? = Some(key)'
control target-file-not-checked \
    'if rest.starts_with("target/") || rest.starts_with(".git/") {' \
    'if false {'
control manifest-above-not-in-key \
    'above.push("manifest {d}")' \
    'assert(!d.is_empty())'
control directory-link-followed \
    'if link.is_symlink() && m.is_dir() {' \
    'if false {'
control recorded-directory-not-checked \
    'if contains_bytes(built[..], needle[..]) {' \
    'if false {'
control warnings-not-collected \
    'm.warnings.push_str(shown)' \
    'const _ = shown'
control warnings-not-replayed \
    'every_build: List.new(), warnings })' \
    'every_build: List.new(), warnings: String.new() })'

cmp "$good" "$f" && echo "cargo.and restored"
