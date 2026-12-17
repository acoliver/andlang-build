#!/usr/bin/env bash
# Writes manifest.json into the bundle: each archive's SHA-256 beside
# both full commits that produced it. The publisher checks every
# downloaded archive against this file, so the bytes are bound to the
# commits. SHA256SUMS keeps its own format for people; this file is for
# the publisher.
set -euo pipefail
: "${BASE:?bundle base name}" "${LANG_SHA:?compiler commit}" "${TOOLS_SHA:?tools commit}"
bundle=$1
cd "$bundle"
# sha256sum pads with two spaces after the digest; both splits collapse
# the run so the name stays one field.
sha256sum "$BASE"-* | jq -R -s 'split("\n") | map(select(length > 0) |
    split(" ") | map(select(length > 0)) | {sha256: .[0], name: .[1]}) | sort_by(.name)' \
    > files.json
jq -n --arg base "$BASE" --arg lang "$LANG_SHA" --arg tools "$TOOLS_SHA" \
    --slurpfile files files.json \
    '{base: $base, lang: $lang, tools: $tools, files: $files[0]}' \
    > manifest.json
rm files.json
jq -e '.files | length > 0' manifest.json > /dev/null