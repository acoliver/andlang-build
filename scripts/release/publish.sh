#!/usr/bin/env bash
# Run only after the native matrix and verification. Never edit a dated
# or versioned release. A retry can complete a missed index update.
#
# EVENT and REF_NAME are the release run's event and ref name. The
# publishing workflow is started by that run finishing, so its own
# GITHUB_EVENT_NAME is workflow_run.
set -euo pipefail
: "${EVENT:?the release run's event}" "${REF_NAME:?the release run's ref name}"
source "$(dirname "$0")/verify.sh"
check_bundle bundle
cd bundle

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

# Only a scheduled run may create a tag. If the tag already exists the
# create request can fail, but the exact ref must still resolve correctly.
if [[ $EVENT == schedule ]]; then
    if ! gh api "repos/$GH_REPO/git/ref/tags/$TAG" --silent; then
        gh api "repos/$GH_REPO/git/refs" -f ref="refs/tags/$TAG" -f sha="$SOURCE" --silent
    fi
elif [[ $EVENT != push || $TAG != "$REF_NAME" ]]; then
    exit 1
fi
check_tag
notes="Compiler $LANG_SHA"$'\n'"Build tools $TOOLS_SHA"
if ! gh release view "$TAG" --json tagName > /dev/null; then
    args=(--verify-tag)
    if [[ $PRE == true ]]; then args+=(--prerelease --latest=false); fi
    gh release create "$TAG" "${args[@]}" --title "$TITLE" --notes "$notes" \
        "${archives[@]}" SHA256SUMS
fi

# Check the published copy after creation AND on retries. A draft can
# still have notes and a checksum file after a partial upload.
expected=$(printf '%s\n' "${archives[@]}" SHA256SUMS | jq -R . | jq -s 'sort')
gh release view "$TAG" --json tagName,isDraft,isPrerelease,body,assets |
    jq -e --arg tag "$TAG" --arg notes "$notes" --argjson pre "$PRE" --argjson files "$expected" '
        .tagName == $tag and .isDraft == false and .isPrerelease == $pre and
        (.body | gsub("\r\n"; "\n")) == $notes and
        ([.assets[].name] | sort) == $files' > /dev/null
remote=$(mktemp -d)
trap 'rm -rf "$remote"' EXIT
gh release download "$TAG" --dir "$remote"
check_bundle "$remote"
cmp SHA256SUMS "$remote/SHA256SUMS"
check_tag

if [[ $EVENT == schedule ]]; then
    # created_at and the run ID survive retries, even across UTC midnight.
    order="$CREATED_AT/$GITHUB_RUN_ID"
    link="[$TITLE](https://github.com/$GH_REPO/releases/tag/$TAG)"$'\n\n'"<!-- run $order -->"
    link+=$'\n'"<!-- inputs $LANG_SHA $TOOLS_SHA -->"
    if index=$(gh release view nightly --json body,isDraft,isPrerelease); then
        old=$(jq -er 'select(.isDraft == false and .isPrerelease == true) |
            .body | capture("<!-- run (?<order>[0-9TZ:-]+/[0-9]+) -->").order' <<<"$index")
        if [[ $(printf '%s\n' "$old" "$order" | LC_ALL=C sort -V | tail -1) == "$order" ]]; then
            gh release edit nightly --notes "$link"
        fi
    else
        gh release create nightly --title 'Last successful nightly' --notes "$link" \
            --target "$SOURCE" --prerelease --latest=false
    fi
fi
