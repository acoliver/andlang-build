#!/bin/sh
# Negative controls for tests/cargo. Run by hand.
#
# Removes one safeguard at a time, from pkgs/build/src/cargo.and unless
# another file is named, and shows which check of scripts/cargo.sh then
# fails. Each file is restored after its control and compared with the
# original at the end. A control whose edit does not apply reports no
# result. A safeguard with no failing check is untested, which is the thing
# this script exists to find. ONLY=LABEL runs one control.
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
"$root/scripts/andlang" build --error-format=short "$root/tests/harness" -o "$root/out/bin/harness"
files="pkgs/build/src/cargo.and pkgs/build/src/archive.and pkgs/build/src/ledger.and cmd/andlang-build/src/main.and"
for rel in $files; do
    cp "$root/$rel" "/tmp/control-$(basename "$rel").good"
done

control_in() { # file, label, text to replace (must occur once), replacement
    if [ -n "${ONLY:-}" ] && [ "$ONLY" != "$2" ]; then
        return
    fi
    f="$root/$1"
    good="/tmp/control-$(basename "$1").good"
    cp "$good" "$f"
    "$root/out/bin/harness" replace-once "$f" "$3" "$4"
    if cmp -s "$good" "$f"; then
        echo "== $2: the edit did not apply; no result"
        return
    fi
    "$root/scripts/cargo.sh" > "/tmp/cargo-control-$2.log" 2>&1
    echo "== $2: exit $? ok=$(grep -c '^  ok' "/tmp/cargo-control-$2.log") fail=$(grep -c '^  FAIL' "/tmp/cargo-control-$2.log")"
    grep -E '^  FAIL|^src/|error\[|^panic' "/tmp/cargo-control-$2.log" | cut -c1-200
    cp "$good" "$f"
}

control() { # label, text to replace in cargo.and, replacement
    control_in pkgs/build/src/cargo.and "$@"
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
    'if contains_any(built[..], spellings(plan.needle.as_str())[..]) {' \
    'if false {'
control warnings-not-collected \
    'm.warnings.push_str(shown)' \
    'const _ = shown'
control warnings-not-replayed \
    'every_build: List.new(), warnings })' \
    'every_build: List.new(), warnings: String.new() })'

control_in cmd/andlang-build/src/main.and called-twice-not-checked \
    'check_one_definition(pins, unit_blobs[..], provided.step.output(ARCHIVE).unwrap(), label.as_str())?' \
    'const _ = unit_blobs.len()'
control_in pkgs/build/src/archive.and second-member-not-counted \
    '        if offsets.len() > 1 {' \
    '        if offsets.len() > 2 {'
control pins-not-compared \
    'if !dropped.is_empty() {' \
    'if false {'
control together-remap-dropped \
    'rustflags: "--remap-path-prefix={src}=/andlang-src",' \
    'rustflags: String.new(),'
control copy-not-named-by-content \
    'const name = m.digest.as_str()[0..16]' \
    'const fixed = "p{k}"
        const name = fixed.as_str()'
control profile-section-not-refused \
    'if t.starts_with(section) {' \
    'if false {'
control identical-members-not-merged \
    'if m.digest == d {' \
    'if false {'
control registry-dependency-not-generated \
    'deps.push_str("r{k} = {{ package = {quote(r.package.as_str())}, version = {quote(r.version.as_str())}, features = [{features}] }}\n".as_str())' \
    'const _ = k'
control program-lock-not-refused \
    'if locked {
            const why = "{program_lock} does not match' \
    'if false {
            const why = "{program_lock} does not match'
control program-lock-not-compared \
    'if !registry.is_empty() && (!have_lock || resolved.join("\n") != pinned.join("\n")) {' \
    'if !registry.is_empty() && !have_lock {'
control missing-program-lock-not-refused \
    'Err(_) => if locked {' \
    'Err(_) => if false {'
control_in cmd/andlang-build/src/main.and jobserver-not-shared \
    'Some(t) => Jobs.Shared(t.makeflags()),' \
    'Some(_) => Jobs.Own(1),'
control_in cmd/andlang-build/src/main.and jobserver-ignored \
    'Some(t) => Jobs.Shared(t.makeflags()),' \
    'Some(_) => Jobs.Own(parallel),'
control foreign-target-not-refused \
    'if pair.0.len() != 1 || pair.0[0] != host {' \
    'if false {'
control config-include-not-refused \
    'if v.get("include") is Some(_) {' \
    'if false {'
control combined-home-config-not-keyed \
    'if !settings.configs.is_empty() {' \
    'if false {'
control cc-environment-not-keyed \
    '    const set = keyed_environment()
    if set.is_empty() {
        return
    }' \
    '    const set = keyed_environment()
    if true {
        return
    }'
control area-shared-across-environments \
    '    if set.is_empty() {
        return "cargo-{toolchain[0..12]}"' \
    '    if true {
        return "cargo-{toolchain[0..12]}"'
control carried-package-not-refused \
    'if lib == "andlang_{p.name}".as_str() {' \
    'if false {'
control_in pkgs/build/src/ledger.and duplicate-not-reported \
    '                    if vs.len() > 1 {' \
    '                    if false {'
control_in cmd/andlang-build/src/main.and failure-not-traced \
    'trace.set("failed", take fv)' \
    'const _ = fv'

for rel in $files; do
    cmp "/tmp/control-$(basename "$rel").good" "$root/$rel" && echo "$rel restored"
done
