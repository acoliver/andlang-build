#!/usr/bin/env bash
# Linux runner. Keep artifacts in their separate directories until we
# know each platform returned exactly the file that was requested.
set -euo pipefail
shopt -s nullglob dotglob
platforms=(linux-x86_64 macos-arm64 windows-x86_64)
archives=("$BASE-linux-x86_64.tar.gz" "$BASE-macos-arm64.tar.gz" "$BASE-windows-x86_64.zip")

check_bundle() (
    cd "$1"
    files=(*)
    [[ ${#files[@]} == 5 && -f SHA256SUMS && ! -L SHA256SUMS &&
        -f manifest.json && ! -L manifest.json ]]
    for file in "${archives[@]}"; do
        [[ -s $file && ! -L $file ]] || { echo "invalid archive $file" >&2; exit 1; }
    done
    # Recompute with the exact names, order and content. Do not follow
    # arbitrary paths from an existing checksum file.
    sha256sum "${archives[@]}" | cmp - SHA256SUMS
)

# The manifest binds the bundle to its commits: both full SHAs and each
# archive's digest, which the publisher re-checks against the downloaded
# bytes. A manifest for another commit or with another digest fails.
check_manifest() (
    cd "$1"
    # jq --args reads strings as positional arguments and takes its JSON
    # from stdin, so the archive names cannot also be file arguments;
    # the manifest is redirected in and the names arrive as $ARGS.
    jq -e --arg base "$BASE" --arg lang "$LANG_SHA" --arg tools "$TOOLS_SHA" \
        --args '
        .base == $base and .lang == $lang and .tools == $tools and
        ([.files[].name] | sort) == ($ARGS.positional | sort) and
        (.files | length == ($ARGS.positional | length))' \
        "${archives[@]}" < manifest.json > /dev/null ||
        { echo "manifest does not bind this bundle to its commits" >&2; exit 1; }
    while read -r name sha; do
        actual=$(sha256sum "$name" | cut -d' ' -f1)
        [[ $actual == "$sha" ]] || { echo "manifest digest mismatch for $name" >&2; exit 1; }
    done < <(jq -r '.files[] | "\(.name) \(.sha256)"' manifest.json)
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    : "${PREFIX:?artifact name prefix}"
    dirs=(incoming/*)
    [[ ${#dirs[@]} == 3 ]] || { echo 'expected three package artifacts' >&2; exit 1; }
    mkdir bundle
    for i in "${!platforms[@]}"; do
        dir="incoming/$PREFIX-${platforms[i]}"
        files=("$dir"/*)
        [[ ${#files[@]} == 1 && ${files[0]} == "$dir/${archives[i]}" ]] ||
            { echo "unexpected file set for $dir" >&2; exit 1; }
        mv -- "${files[0]}" bundle/
    done
    (cd bundle && sha256sum "${archives[@]}" > SHA256SUMS)
    LANG_SHA=${LANG_SHA:?compiler commit} TOOLS_SHA=${TOOLS_SHA:?tools commit} \
        bash "$(dirname "$0")/manifest.sh" bundle
    check_bundle bundle
    check_manifest bundle
fi
