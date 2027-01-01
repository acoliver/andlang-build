#!/usr/bin/env bash
# Nonpublishing regression tests. Simulate GitHub responses, including the
# downloaded bytes, with no credentials or access to a remote repository.
set -euo pipefail
scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-release-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
unset GH_TOKEN GITHUB_TOKEN
export GH_REPO=local/andlang GITHUB_REPOSITORY=local/andlang GITHUB_RUN_ID=101
export CREATED_AT=2026-12-31T23:59:59Z BASE=test TITLE=test PRE=true
export GITHUB_EVENT_NAME=schedule EVENT=schedule
export LANG_SHA=lang TOOLS_SHA=tools SOURCE=commit
# The plan's nightly tag name carries both short commits.
export TAG=nightly-20261231-g1234567-t7654321
export GITHUB_REF_NAME=v0.1.0 REF_NAME=v0.1.0
export GITHUB_REF=refs/tags/v0.1.0
mkdir mock
# plan.sh reads the scheduled date with GNU `date -d`, which macOS lacks.
# The suite is documented to run on Linux; on any other platform the
# GNU-only form fails with a clear message and nothing else changes.
export PATH="$work/mock:$PATH"
cat > mock/gh <<'MOCK'
#!/usr/bin/env bash
# A local double for the gh calls plan.sh and publish.sh make. Releases
# live in ../releases/TAG: state (draft or published), pre, body and
# the uploaded files. ../index is the nightly index note.
set -eu
case "$1 $2" in
    "api --paginate")
        [[ $3 == "repos/$GH_REPO/releases?per_page=100" ]]
        if [[ ${CASE:-} == offline ]]; then exit 1; fi
        printf '%s\n' "${INDEX:-}" ;;
    "api repos/$GH_REPO/actions/runs/"*) echo "$CREATED_AT" ;;
    "api repos/$GH_REPO/git/ref/tags/"*)
        if [[ $3 == --silent ]]; then
            [[ -e ../created ]]
            exit
        fi
        sha=$SOURCE
        if [[ $CASE == moved || ($CASE == late-move && -f ../fetched) ]]; then sha=other; fi
        jq -n --arg sha "$sha" '{type:"commit",sha:$sha}' ;;
    "api repos/$GH_REPO/git/refs")
        [[ $3 == -f && $4 == "ref=refs/tags/$TAG" && $5 == -f && $6 == "sha=$SOURCE" ]]
        touch ../created ;;
    "release view")
        if [[ $3 == nightly ]]; then
            [[ -e ../index ]] || exit 1
            jq -n --rawfile body ../index '{body:$body,isDraft:false,isPrerelease:true}'
            exit
        fi
        dir=../releases/$3
        [[ -e $dir/state ]] || exit 1
        names='[]'
        for file in "$dir"/*; do
            case ${file##*/} in state|pre|body) ;; *) names=$(jq -c --arg n "${file##*/}" '. + [$n]' <<<"$names") ;; esac
        done
        body=$(cat "$dir/body" 2>/dev/null || true)
        pre=$(cat "$dir/pre" 2>/dev/null || echo true)
        out=$(jq -n --arg tag "$3" --arg body "$body" --arg state "$(cat "$dir/state")" \
            --argjson pre "$pre" --argjson assets "$names" \
            '{tagName:$tag, body:$body, isDraft:($state=="draft"), isPrerelease:$pre,
              assets:($assets | map({name:.}))}')
        # gh applies --jq itself.
        if [[ ${*: -2:1} == --jq ]]; then jq -r "${!#}" <<<"$out"; else printf '%s\n' "$out"; fi ;;
    "release create")
        args=("$@")
        for i in "${!args[@]}"; do
            if [[ ${args[i]} == --notes ]]; then notes=${args[i + 1]}; fi
        done
        if [[ $3 == nightly ]]; then
            printf '%s\n' "$notes" > ../index
            exit
        fi
        # --verify-tag: a scheduled run created the tag; a pushed tag exists.
        [[ $3 == "$TAG" && $4 == --verify-tag && $5 == --draft && ($EVENT == push || -e ../created) ]]
        mkdir -p "../releases/$3"
        echo draft > "../releases/$3/state"
        if [[ " $* " == *" --prerelease "* ]]; then echo true; else echo false; fi > "../releases/$3/pre"
        printf '%s\n' "$notes" > "../releases/$3/body" ;;
    "release upload")
        [[ $(cat "../releases/$3/state") == draft ]]
        # An interrupted run stops while uploading the Windows archive.
        if [[ $CASE == interrupted && $4 == *windows* ]]; then exit 1; fi
        cp "$4" "../releases/$3/" ;;
    "release download")
        dir=${!#}
        for file in ../releases/"$3"/*; do
            case ${file##*/} in state|pre|body) ;; *) cp "$file" "$dir/" ;; esac
        done
        if [[ $CASE == corrupt ]]; then echo changed >> "$dir/test-windows-x86_64.zip"; fi
        if [[ $CASE == different ]]; then
            echo changed >> "$dir/test-windows-x86_64.zip"
            (cd "$dir" && sha256sum test-* > SHA256SUMS)
        fi
        if [[ $CASE == manifest-commits ]]; then
            jq '.tools = "other"' "$dir/manifest.json" > "$dir/m" && mv "$dir/m" "$dir/manifest.json"
        fi
        touch ../fetched ;;
    "release edit")
        if [[ $3 == nightly ]]; then
            [[ ${*: -2:1} == --notes && ${!#} == *"<!-- inputs $LANG_SHA $TOOLS_SHA -->"* ]]
            printf '%s\n' "${!#}" > ../index
            touch ../promoted
        else
            [[ $3 == "$TAG" && $4 == --draft=false && $(cat "../releases/$3/state") == draft ]]
            echo published > "../releases/$3/state"
        fi ;;
    *) exit 2 ;;
esac
MOCK
chmod +x mock/gh
[[ $(command -v gh) == "$work/mock/gh" ]]
reject() { if "$@" >log 2>&1; then echo "unexpected success $*" >&2; exit 1; fi; }

git init -q -b maintenance andlang
git init -q andlang-build
for p in andlang andlang-build; do
    git -C "$p" -c user.name=Test -c user.email=test@example.org commit -q --allow-empty -m fixture
done
mkdir andlang/compiler
echo 'version = "0.1.0"' > andlang/compiler/andlang.toml
export TOOLS_PIN
TOOLS_PIN=$(git -C andlang-build rev-parse HEAD)
bash "$scripts/plan.sh" andlang > plan
grep -q '^tag=nightly-20261231-' plan
grep -q "^created=$CREATED_AT$" plan
if grep -qx 'unchanged=true' plan; then exit 1; fi
# The nightly's name carries both short commits.
lang=$(git -C andlang rev-parse HEAD)
grep -q "^tag=nightly-20261231-g${lang:0:7}-t${TOOLS_PIN:0:7}$" plan
export INDEX="<!-- inputs $lang $TOOLS_PIN -->"
bash "$scripts/plan.sh" andlang > plan
grep -qx 'unchanged=true' plan
for pair in "old $TOOLS_PIN" "$lang old"; do
    INDEX="<!-- inputs $pair -->" bash "$scripts/plan.sh" andlang > plan
    if grep -qx 'unchanged=true' plan; then exit 1; fi
done
CASE=offline reject bash "$scripts/plan.sh" andlang
export GITHUB_EVENT_NAME=push
bash "$scripts/plan.sh" andlang > plan
if grep -qx 'unchanged=true' plan; then exit 1; fi
grep -q "^source=$(git -C andlang rev-parse HEAD)$" plan
GITHUB_REF_NAME=v0.1.1 reject bash "$scripts/plan.sh" andlang
GITHUB_REF_NAME=v0.1.0-01 reject bash "$scripts/plan.sh" andlang
GITHUB_REF_NAME=v0.1.0-rc.1 bash "$scripts/plan.sh" andlang | grep -q '^pre=true$'
# A branch push, even one named like a version, is staged as a nightly.
GITHUB_REF=refs/heads/v0.1.0 GITHUB_REF_NAME=v0.1.0 bash "$scripts/plan.sh" andlang | grep -q '^tag=nightly-'
# A manual run on main is a nightly and records when it was created; on
# another branch it is staged without that record.
GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main bash "$scripts/plan.sh" andlang > plan
grep -q "^created=$CREATED_AT$" plan
grep -q "^tag=nightly-20261231-g${lang:0:7}-t${TOOLS_PIN:0:7}$" plan
GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/feature bash "$scripts/plan.sh" andlang > plan
if grep -q '^created=' plan; then exit 1; fi
export GITHUB_EVENT_NAME=schedule

export PREFIX=package
for platform in linux-x86_64 macos-arm64 windows-x86_64; do
    ext=tar.gz
    if [[ $platform == windows* ]]; then ext=zip; fi
    mkdir -p "incoming/package-$platform"
    echo "$platform" > "incoming/package-$platform/test-$platform.$ext"
done
mv incoming/package-windows-x86_64 missing
reject bash "$scripts/verify.sh"
mv missing incoming/package-windows-x86_64
touch incoming/package-linux-x86_64/extra.tar.gz
reject bash "$scripts/verify.sh"
rm incoming/package-linux-x86_64/extra.tar.gz
rmdir bundle
export LANG_SHA TOOLS_SHA
bash "$scripts/verify.sh"
# The bundle holds the archives, the checksums and the manifest that
# binds the bytes to both commits.
[[ -f bundle/SHA256SUMS && -f bundle/manifest.json ]]
jq -e --arg lang "$LANG_SHA" --arg tools "$TOOLS_SHA" \
    '.lang == $lang and .tools == $tools and (.files | length == 3)' bundle/manifest.json > /dev/null
# A manifest for another commit does not verify. check_manifest runs
# against a copy, because verify.sh moves the archives out of incoming/
# and the publisher reuses the bundle afterwards.
mkdir -p other
cp bundle/* other/
jq '.tools = "other"' other/manifest.json > other/manifest.json.new
mv other/manifest.json.new other/manifest.json
# shellcheck disable=SC2016 # the inner $0 is the child shell's own, expanded on purpose
reject bash -c 'source "$0/verify.sh"; check_manifest other' "$scripts"
rm -rf other

export CASE
files=(test-linux-x86_64.tar.gz test-macos-arm64.tar.gz test-windows-x86_64.zip SHA256SUMS manifest.json)
reset_state() { rm -rf releases created fetched promoted index log; mkdir releases; }
# A release already on the remote: state, prerelease flag, body and files.
seed() {
    local tag=$1 state=$2 body=$3
    shift 3
    mkdir -p "releases/$tag"
    echo "$state" > "releases/$tag/state"
    echo true > "releases/$tag/pre"
    printf '%s\n' "$body" > "releases/$tag/body"
    for file in "$@"; do cp "bundle/$file" "releases/$tag/"; done
}
notes=$'Compiler lang\nBuild tools tools'
state() { cat "releases/$TAG/state"; }

# First publication: no index yet. The release is published from its
# draft and the index is created linking to it.
reset_state
CASE=clean bash "$scripts/publish.sh"
[[ $(state) == published && -e created && -e index && ! -e promoted ]]
grep -q "releases/tag/$TAG)" index
grep -qF '<!-- inputs lang tools -->' index
for file in "${files[@]}"; do cmp "bundle/$file" "releases/$TAG/$file"; done

# A manual run on main publishes a nightly as the schedule does, creating
# its tag and the index. On any other branch it creates and publishes
# nothing.
reset_state
CASE=clean EVENT=workflow_dispatch REF_NAME=main bash "$scripts/publish.sh"
[[ $(state) == published && -e created && -e index ]]
grep -q "releases/tag/$TAG)" index
reset_state
CASE=clean EVENT=workflow_dispatch REF_NAME=feature reject bash "$scripts/publish.sh"
[[ ! -e created && ! -e "releases/$TAG" && ! -e index ]]

# A stable tag is published, not a prerelease, and leaves no index.
reset_state
CASE=clean EVENT=push TAG=v0.1.0 REF_NAME=v0.1.0 PRE=false bash "$scripts/publish.sh"
[[ $(cat releases/v0.1.0/state) == published && $(cat releases/v0.1.0/pre) == false && ! -e index ]]
# A tag push may publish only its own tag.
CASE=clean EVENT=push TAG=v0.1.0 REF_NAME=v0.1.1 PRE=false reject bash "$scripts/publish.sh"

# A version tag's notes file follows the two commits. A retry with the
# same text is accepted, and one with other text or none is not. An empty
# or missing file, or notes for a nightly, publish nothing.
reset_state
printf '%s\n' '## Premises' '' '- one' > notes.md
printf '%s\n' '## Premises' '' '- two' > other.md
: > empty.md
tagged() { CASE=clean EVENT=push TAG=v0.1.0 REF_NAME=v0.1.0 NOTES_FILE=$1 bash "$scripts/publish.sh"; }
reject tagged empty.md
reject tagged missing.md
[[ ! -e releases/v0.1.0 ]]
tagged notes.md
[[ $(cat releases/v0.1.0/state) == published ]]
[[ $(cat releases/v0.1.0/body) == "$notes"$'\n\n## Premises\n\n- one' ]]
tagged notes.md
reject tagged other.md
reject tagged ''
reset_state
CASE=clean NOTES_FILE=notes.md reject bash "$scripts/publish.sh"
[[ ! -e created && ! -e "releases/$TAG" && ! -e index ]]

# An interrupted upload leaves a draft with some of the files. The retry
# resumes it, uploads the rest, checks everything and publishes it.
reset_state
CASE=interrupted reject bash "$scripts/publish.sh"
[[ $(state) == draft && ! -e "releases/$TAG/test-windows-x86_64.zip" && ! -e index ]]
CASE=clean bash "$scripts/publish.sh"
[[ $(state) == published && -e index ]]
for file in "${files[@]}"; do cmp "bundle/$file" "releases/$TAG/$file"; done

# A published release is never edited, but a retry still repairs the
# index it failed to update.
reset_state
seed "$TAG" published "$notes" "${files[@]}"
CASE=clean bash "$scripts/publish.sh"
[[ $(state) == published && -e index ]]

# Releases that are not ours to resume stop the run, and nothing becomes
# visible: a draft for other commits, a draft with a foreign file, a
# published release missing a file, a draft whose file has other bytes.
reset_state
seed "$TAG" draft $'Compiler other\nBuild tools tools' test-linux-x86_64.tar.gz
CASE=clean reject bash "$scripts/publish.sh"
[[ $(state) == draft ]]
reset_state
seed "$TAG" draft "$notes" test-linux-x86_64.tar.gz
echo foreign > "releases/$TAG/other.zip"
CASE=clean reject bash "$scripts/publish.sh"
[[ $(state) == draft ]]
reset_state
seed "$TAG" published "$notes" test-linux-x86_64.tar.gz SHA256SUMS
CASE=clean reject bash "$scripts/publish.sh"
[[ ! -e index ]]
reset_state
seed "$TAG" draft "$notes" test-linux-x86_64.tar.gz
echo stale >> "releases/$TAG/test-linux-x86_64.tar.gz"
CASE=clean reject bash "$scripts/publish.sh"
[[ $(state) == draft ]]

# The tag and the downloaded bytes are checked before publication: a tag
# that moved before or after upload, a corrupt archive, a consistent but
# different archive and checksum file, or a manifest for another commit
# leave at most a draft and no index.
for CASE in moved late-move corrupt different manifest-commits; do
    reset_state
    reject bash "$scripts/publish.sh"
    [[ ! -e index ]]
    if [[ -e "releases/$TAG/state" ]]; then [[ $(state) == draft ]]; fi
done

# The skip is decided under the publish lock: an index recording this
# pair whose linked release exists means nothing is created.
reset_state
seed nightly-old published "$notes" "${files[@]}"
printf '%s\n' "[t](https://github.com/local/andlang/releases/tag/nightly-old)" '' \
    '<!-- run 2026-12-30T04:37:00Z/90 -->' '<!-- inputs lang tools -->' > index
before=$(cat index)
CASE=clean bash "$scripts/publish.sh" > log
grep -q 'already records this compiler and tools pair' log
[[ ! -e created && ! -e "releases/$TAG" && $(cat index) == "$before" ]]
# The same index linking to a release that no longer exists, or that is
# still a draft, is repaired by publishing again.
for gone in delete draft; do
    reset_state
    if [[ $gone == draft ]]; then seed nightly-old draft "$notes" "${files[@]}"; fi
    printf '%s\n' "$before" > index
    CASE=clean bash "$scripts/publish.sh" > log
    grep -q 'is not published; publishing again' log
    [[ $(state) == published && -e promoted ]]
    grep -q "releases/tag/$TAG)" index
done
# A different pair is published and moves the index forward.
reset_state
seed nightly-old published "$notes" "${files[@]}"
printf '%s\n' "${before/inputs lang tools/inputs lang older}" > index
CASE=clean bash "$scripts/publish.sh"
[[ $(state) == published && -e promoted ]]
grep -q "releases/tag/$TAG)" index
# An index that already links a newer run is left alone.
reset_state
seed nightly-old published "$notes" "${files[@]}"
sed -e 's/inputs lang tools/inputs lang older/' -e 's|run [^ ]*|run 2027-01-01T00:00:00Z/102|' <<<"$before" > index
newer=$(cat index)
CASE=clean bash "$scripts/publish.sh"
[[ $(state) == published && ! -e promoted && $(cat index) == "$newer" ]]
# The publication gate: only an exact `true`, upstream, on the schedule, a
# manual run on main or a version tag.
gate() { ENABLED=$1 REPOSITORY=$2 EVENT=$3 REF=$4 bash "$scripts/gate.sh"; }
[[ $(gate true acoliver/andlang-build schedule refs/heads/main) == publish=true ]]
[[ $(gate true acoliver/andlang push refs/tags/v0.1.0) == publish=true ]]
[[ $(gate true acoliver/andlang-build workflow_dispatch refs/heads/main) == publish=true ]]
for ref in refs/heads/feature refs/heads/main-old refs/tags/v0.1.0 ''; do
    [[ $(gate true acoliver/andlang-build workflow_dispatch "$ref") == publish=false ]]
done
for enabled in '' false TRUE True ' true' 'true '; do
    [[ $(gate "$enabled" acoliver/andlang-build schedule refs/heads/main) == publish=false ]]
done
for repo in someone/andlang-build acoliver/andlang-build-fork ''; do
    [[ $(gate true "$repo" schedule refs/heads/main) == publish=false ]]
done
for event in pull_request workflow_call ''; do
    [[ $(gate true acoliver/andlang-build "$event" refs/heads/main) == publish=false ]]
done
[[ $(gate true acoliver/andlang-build push refs/heads/v0.1.0) == publish=false ]]
[[ $(gate true acoliver/andlang-build push refs/heads/main) == publish=false ]]
echo 'release controls passed'
