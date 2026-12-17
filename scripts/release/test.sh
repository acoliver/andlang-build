#!/usr/bin/env bash
# Nonpublishing regression tests. Simulate GitHub responses, including the
# downloaded bytes, with no credentials or access to a remote repository.
set -euo pipefail
scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
unset GH_TOKEN GITHUB_TOKEN
export GH_REPO=local/andlang GITHUB_REPOSITORY=local/andlang GITHUB_RUN_ID=101
export CREATED_AT=2026-12-31T23:59:59Z BASE=test TITLE=test PRE=true
export TAG=nightly-20261231-g123 GITHUB_EVENT_NAME=schedule EVENT=schedule
export LANG_SHA=lang TOOLS_SHA=tools SOURCE=commit
export GITHUB_REF_NAME=v0.1.0 REF_NAME=v0.1.0
mkdir mock
export PATH="$work/mock:$PATH"
cat > mock/gh <<'MOCK'
#!/usr/bin/env bash
set -eu
case "$1 $2" in
    "api --paginate")
        [[ $3 == "repos/$GH_REPO/releases?per_page=100" ]]
        if [[ ${CASE:-} == offline ]]; then exit 1; fi
        printf '%s\n' "${INDEX:-}" ;;
    "api repos/$GH_REPO/actions/runs/"*) echo "$CREATED_AT" ;;
    "api repos/$GH_REPO/git/ref/tags/"*)
        if [[ $3 == --silent ]]; then exit 0; fi
        sha=$SOURCE
        if [[ $CASE == moved || ($CASE == late-move && -f ../fetched) ]]; then sha=other; fi
        jq -n --arg sha "$sha" '{type:"commit",sha:$sha}' ;;
    "release view")
        if [[ $3 == nightly ]]; then
            order='2026-12-31T23:59:59Z/99'
            if [[ $CASE == newer ]]; then order='2027-01-01T00:00:00Z/102'; fi
            jq -n --arg order "$order" '{body:("<!-- run "+$order+" -->"),isDraft:false,isPrerelease:true}'
        else
            if [[ $CASE == create && ! -e ../created ]]; then exit 1; fi
            jq -n --arg tag "$TAG" --arg test "$CASE" --args '
                {tagName:$tag, body:"Compiler lang\nBuild tools tools",
                isDraft:($test=="draft"), isPrerelease:($test!="stable"),
                assets:($ARGS.positional | map({name:.}))} |
                if $test=="partial" then del(.assets[0])
                elif $test=="extra" then .assets += [{name:"other.zip"}] else . end' \
                test-* SHA256SUMS
        fi ;;
    "release create")
        [[ $3 == "$TAG" && $4 == --verify-tag && $# == 14 ]]
        touch ../created ;;
    "release download")
        cp test-* SHA256SUMS "$5/"
        if [[ $CASE == corrupt ]]; then echo changed >> "$5/test-windows-x86_64.zip"; fi
        if [[ $CASE == different ]]; then
            echo changed >> "$5/test-windows-x86_64.zip"
            (cd "$5"; sha256sum test-* > SHA256SUMS)
        fi
        touch ../fetched ;;
    "release edit")
        [[ $3 == nightly && $5 == *"<!-- inputs $LANG_SHA $TOOLS_SHA -->"* ]]
        touch ../promoted ;;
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
lang=$(git -C andlang rev-parse HEAD)
export INDEX="<!-- inputs $lang $TOOLS_PIN -->"
bash "$scripts/plan.sh" andlang > plan
grep -qx 'unchanged=true' plan
for pair in "old $TOOLS_PIN" "$lang old"; do
    INDEX="<!-- inputs $pair -->" bash "$scripts/plan.sh" andlang > plan
    if grep -qx 'unchanged=true' plan; then exit 1; fi
done
CASE=offline reject bash "$scripts/plan.sh" andlang
export GITHUB_EVENT_NAME=push GITHUB_REF=refs/tags/v0.1.0
bash "$scripts/plan.sh" andlang > plan
if grep -qx 'unchanged=true' plan; then exit 1; fi
grep -q "^source=$(git -C andlang rev-parse HEAD)$" plan
GITHUB_REF_NAME=v0.1.1 reject bash "$scripts/plan.sh" andlang
GITHUB_REF_NAME=v0.1.0-01 reject bash "$scripts/plan.sh" andlang
GITHUB_REF_NAME=v0.1.0-rc.1 bash "$scripts/plan.sh" andlang | grep -q '^pre=true$'
# A branch push, even one named like a version, is staged as a nightly.
GITHUB_REF=refs/heads/v0.1.0 GITHUB_REF_NAME=v0.1.0 bash "$scripts/plan.sh" andlang | grep -q '^tag=nightly-'
export GITHUB_EVENT_NAME=schedule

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
bash "$scripts/verify.sh"
export CASE
for CASE in moved late-move draft partial extra corrupt different stable; do
    rm -f fetched
    reject bash "$scripts/publish.sh"
    [[ ! -e promoted ]]
done
CASE=moved EVENT=push TAG=v0.1.0 reject bash "$scripts/publish.sh"
CASE=newer bash "$scripts/publish.sh"
[[ ! -e promoted ]]
for CASE in create retry; do
    rm -f promoted
    bash "$scripts/publish.sh"
    [[ -f promoted ]]
done
# The publication gate: only an exact `true`, upstream, on the schedule or
# a version tag.
gate() { ENABLED=$1 REPOSITORY=$2 EVENT=$3 REF=$4 bash "$scripts/gate.sh"; }
[[ $(gate true acoliver/andlang-build schedule refs/heads/main) == publish=true ]]
[[ $(gate true acoliver/andlang push refs/tags/v0.1.0) == publish=true ]]
for enabled in '' false TRUE True ' true' 'true '; do
    [[ $(gate "$enabled" acoliver/andlang-build schedule refs/heads/main) == publish=false ]]
done
for repo in someone/andlang-build acoliver/andlang-build-fork ''; do
    [[ $(gate true "$repo" schedule refs/heads/main) == publish=false ]]
done
for event in pull_request workflow_dispatch workflow_call ''; do
    [[ $(gate true acoliver/andlang-build "$event" refs/heads/main) == publish=false ]]
done
[[ $(gate true acoliver/andlang-build push refs/heads/v0.1.0) == publish=false ]]
[[ $(gate true acoliver/andlang-build push refs/heads/main) == publish=false ]]
echo 'release controls passed'
