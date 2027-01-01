#!/usr/bin/env bash
# Run only after the native matrix and verification, from publish.yml,
# whose concurrency group is the publish lock. Never edit a published
# release. A retry can complete an interrupted draft or a missed index
# update.
#
# EVENT and REF_NAME are the release run's event and ref name. The
# publishing workflow is started by that run finishing, so its own
# GITHUB_EVENT_NAME is workflow_run.
#
# NOTES_FILE, for a version tag only, is a file whose text follows the two
# commits in the release notes. A retry must be given the same text.
set -euo pipefail
: "${EVENT:?the release run event is required}" "${REF_NAME:?the release run ref name is required}"
# shellcheck source=scripts/release/verify.sh
source "$(dirname "$0")/verify.sh"
extra=
if [[ -n ${NOTES_FILE:-} ]]; then
    [[ $EVENT == push ]] || { echo "only a version tag takes release notes" >&2; exit 1; }
    extra=$(cat "$NOTES_FILE")
    [[ -n $extra ]] || { echo "the release notes $NOTES_FILE are empty" >&2; exit 1; }
fi
cd bundle
check_bundle .
check_manifest .

inputs="<!-- inputs $LANG_SHA $TOOLS_SHA -->"

# A nightly is a scheduled run or a manual run on main, as gate.sh allows.
nightly=false
if [[ $EVENT == schedule || ($EVENT == workflow_dispatch && $REF_NAME == main) ]]; then
    nightly=true
fi

# The linked release in an index note, or nothing.
linked_tag() { sed -n 's/.*releases\/tag\/\([^) ]*\).*/\1/p' <<<"$1" | head -1; }

# Whether the release named by tag $1 exists and is published.
published() {
    local state
    state=$(gh release view "$1" --json isDraft --jq .isDraft) || return 1
    [[ $state == false ]]
}

# The nightly skip is decided here, under the publish lock, not from the
# plan: a nightly publishes nothing when the index already records this
# compiler and tools pair and the release it links to exists. An index
# that records the pair but links to a missing or unpublished release is
# repaired by publishing again.
index=
if [[ $nightly == true ]] && index=$(gh release view nightly --json body,isDraft,isPrerelease); then
    body=$(jq -er 'select(.isDraft == false and .isPrerelease == true) | .body' <<<"$index")
    if [[ $body == *"$inputs"* ]]; then
        linked=$(linked_tag "$body")
        if [[ -n $linked ]] && published "$linked"; then
            echo "the nightly index already records this compiler and tools pair ($linked)"
            exit 0
        fi
        echo "the nightly index records this pair, but its release ${linked:-(none)} is not published; publishing again"
    fi
fi

check_tag() {
    local object kind sha
    object=$(gh api "repos/$GH_REPO/git/ref/tags/$TAG" --jq .object)
    kind=$(jq -er .type <<<"$object")
    sha=$(jq -er .sha <<<"$object")
    while [[ $kind == tag ]]; do
        object=$(gh api "repos/$GH_REPO/git/tags/$sha" --jq .object)
        kind=$(jq -er .type <<<"$object")
        sha=$(jq -er .sha <<<"$object")
    done
    [[ $kind == commit && $sha == "$SOURCE" ]] ||
        { echo "tag $TAG moved or has the wrong target" >&2; exit 1; }
}

# Only a nightly may create a tag. If the tag already exists the create
# request can fail, but the exact ref must still resolve correctly.
if [[ $nightly == true ]]; then
    if ! gh api "repos/$GH_REPO/git/ref/tags/$TAG" --silent; then
        gh api "repos/$GH_REPO/git/refs" -f ref="refs/tags/$TAG" -f sha="$SOURCE" --silent
    fi
elif [[ $EVENT != push || $TAG != "$REF_NAME" ]]; then
    exit 1
fi
check_tag
notes="Compiler $LANG_SHA"$'\n'"Build tools $TOOLS_SHA"
if [[ -n $extra ]]; then notes+=$'\n\n'"$extra"; fi
expected=$(printf '%s\n' "${archives[@]}" SHA256SUMS manifest.json | jq -R . | jq -s 'sort')

# The release is created as a draft, so nobody can see it until every
# asset has been compared with the verified bundle. An existing release
# is accepted only for the same commits: a draft holding some of the
# expected files (an interrupted upload) is resumed, a published release
# holding all of them is left as it is so the index can be repaired.
# Anything else stops the run for a person to inspect.
if existing=$(gh release view "$TAG" --json isDraft,isPrerelease,body,assets); then
    jq -e --arg notes "$notes" --argjson pre "$PRE" --argjson files "$expected" '
        (.body | gsub("\r\n"; "\n")) == $notes and .isPrerelease == $pre and
        ([.assets[].name] - $files) == [] and
        (.isDraft or ([.assets[].name] | sort) == $files)' <<<"$existing" > /dev/null ||
        { echo "release $TAG exists for other commits or files; inspect it before retrying" >&2; exit 1; }
    draft=$(jq -r .isDraft <<<"$existing")
else
    args=(--verify-tag --draft)
    if [[ $PRE == true ]]; then args+=(--prerelease --latest=false); fi
    gh release create "$TAG" "${args[@]}" --title "$TITLE" --notes "$notes"
    draft=true
fi

if [[ $draft == true ]]; then
    have=$(gh release view "$TAG" --json assets --jq '[.assets[].name]')
    for file in "${archives[@]}" SHA256SUMS manifest.json; do
        jq -e --arg n "$file" 'index($n)' <<<"$have" > /dev/null ||
            gh release upload "$TAG" "$file"
    done
fi
gh release view "$TAG" --json tagName,isDraft,isPrerelease,body,assets |
    jq -e --arg tag "$TAG" --arg notes "$notes" --argjson pre "$PRE" \
        --argjson draft "$draft" --argjson files "$expected" '
        .tagName == $tag and .isDraft == $draft and .isPrerelease == $pre and
        (.body | gsub("\r\n"; "\n")) == $notes and
        ([.assets[].name] | sort) == $files' > /dev/null

# Download every asset and compare the bytes with the verified bundle,
# the manifest with both commits, and the tag with its target.
remote=$(mktemp -d "${TMPDIR:-/tmp}/andlang-publish.XXXXXX")
trap 'rm -rf "$remote"' EXIT
gh release download "$TAG" --dir "$remote"
check_bundle "$remote"
check_manifest "$remote"
cmp SHA256SUMS "$remote/SHA256SUMS"
cmp manifest.json "$remote/manifest.json"
check_tag

if [[ $draft == true ]]; then
    # Only now is the release public.
    gh release edit "$TAG" --draft=false
    [[ $(gh release view "$TAG" --json isDraft --jq .isDraft) == false ]]
fi

if [[ $nightly == true ]]; then
    # created_at and the run ID survive retries, even across UTC midnight.
    order="$CREATED_AT/$GITHUB_RUN_ID"
    link="[$TITLE](https://github.com/$GH_REPO/releases/tag/$TAG)"$'\n\n'"<!-- run $order -->"
    link+=$'\n'"$inputs"
    if [[ -n $index ]]; then
        old=$(jq -er '.body | capture("<!-- run (?<order>[0-9TZ:-]+/[0-9]+) -->").order' <<<"$index")
        if [[ $(printf '%s\n' "$old" "$order" | LC_ALL=C sort -V | tail -1) == "$order" ]]; then
            gh release edit nightly --notes "$link"
        else
            echo "the nightly index already links a newer run ($old); left as it is"
        fi
    else
        # First promotion: there is no index yet.
        gh release create nightly --title 'Last successful nightly' --notes "$link" \
            --target "$SOURCE" --prerelease --latest=false
    fi
fi
