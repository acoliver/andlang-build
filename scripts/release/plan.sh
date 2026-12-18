#!/usr/bin/env bash
# Resolve both commits once. On tag pushes the caller checks out the exact
# event commit, including when the tag is on a maintenance branch.
set -euo pipefail
project=$1
source_sha=$(git -C "$project" rev-parse HEAD)
case "$project" in
    andlang)
        lang=$source_sha
        tools=$(git -C andlang-build rev-parse HEAD)
        [[ "$tools" == "$TOOLS_PIN" ]]
        manifest=compiler/andlang.toml
        ;;
    andlang-build)
        lang=$(git -C "$project" rev-parse HEAD:third_party/andlang)
        tools=$source_sha
        manifest=cmd/andlang/andlang.toml
        ;;
    *) exit 1 ;;
esac
[[ $lang =~ ^[a-f0-9]{40}$ && $tools =~ ^[a-f0-9]{40}$ ]]
version=$(awk -F'"' '/^version *=/ {print $2}' "$project/$manifest")
num='(0|[1-9][0-9]*)'
[[ $version =~ ^$num\.$num\.$num$ ]] || { echo "invalid package version" >&2; exit 1; }
pre=true
tag=
# A tag push records no date; the nightly name is built only for a
# staged run, where the date is always set.
date=
# Only a tag push is a version release; a caller's branch push is staged
# like a manual run, whatever the branch is called.
if [[ $GITHUB_EVENT_NAME == push && ${GITHUB_REF:-} == refs/tags/* ]]; then
    tag=$GITHUB_REF_NAME
    part='(0|[1-9][0-9]*|[0-9A-Za-z-]*[A-Za-z-][0-9A-Za-z-]*)'
    if ! [[ $tag =~ ^v($num\.$num\.$num)(-$part(\.$part)*)?$ && ${BASH_REMATCH[1]} == "$version" ]]; then
        echo "tag $tag does not match $version or has invalid syntax" >&2
        exit 1
    fi
    id=${tag#v}
    if [[ "$id" == "$version" && ! $id =~ ^0\.[0-8]\. ]]; then pre=false; fi
else
    # A nightly is a scheduled run or a manual run on main (gate.sh). It
    # records when the run was created, which orders the index.
    if [[ $GITHUB_EVENT_NAME == schedule || ($GITHUB_EVENT_NAME == workflow_dispatch && ${GITHUB_REF:-} == refs/heads/main) ]]; then
        created=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" --jq .created_at)
        [[ $created =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]
        # GNU date parses the run's creation time; test.sh runs on Linux.
        date=$(date -u -d "$created" +%Y%m%d)
        printf 'created=%s\n' "$created"
        # Only the index of a successfully verified release records the pair.
        # An empty listing is normal until the first promotion. API errors
        # must not be treated as a missing index.
        index=$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases?per_page=100" \
            --jq '.[] | select(.tag_name=="nightly" and .prerelease and (.draft | not)) | .body')
        if [[ $index == *"<!-- inputs $lang $tools -->"* ]]; then
            echo 'unchanged=true'
        fi
    else
        date=$(date -u +%Y%m%d)
    fi
    id="$version-nightly.$date.g${source_sha:0:12}"
    # The nightly's name carries both short commits, so a changed tools
    # pin with an unchanged compiler still gets its own release.
    tag="nightly-$date-g${source_sha:0:7}-t${tools:0:7}"
fi
printf '%s\n' "name=$project" "source=$source_sha" "lang=$lang" "tools=$tools" \
    "id=$id" "tag=$tag" "pre=$pre" "date=$date"
