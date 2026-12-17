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
    [[ ${#files[@]} == 4 && -f SHA256SUMS && ! -L SHA256SUMS ]]
    for file in "${archives[@]}"; do
        [[ -s $file && ! -L $file ]] || { echo "invalid archive $file" >&2; exit 1; }
    done
    # Recompute with the exact names, order and content. Do not follow
    # arbitrary paths from an existing checksum file.
    sha256sum "${archives[@]}" | cmp - SHA256SUMS
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    dirs=(incoming/*)
    [[ ${#dirs[@]} == 3 ]] || { echo 'expected three package artifacts' >&2; exit 1; }
    mkdir bundle
    for i in "${!platforms[@]}"; do
        dir="incoming/package-${platforms[i]}"
        files=("$dir"/*)
        [[ ${#files[@]} == 1 && ${files[0]} == "$dir/${archives[i]}" ]] ||
            { echo "unexpected file set for $dir" >&2; exit 1; }
        mv -- "${files[0]}" bundle/
    done
    (cd bundle && sha256sum "${archives[@]}" > SHA256SUMS)
    check_bundle bundle
fi
