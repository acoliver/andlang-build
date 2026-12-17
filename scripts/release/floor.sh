#!/usr/bin/env bash
# Records the compatibility floors a release archive actually needs and
# fails if any of them is newer than scripts/release/floors.conf
# documents. Runs once per platform, on that platform's own build image,
# from the package job; the record goes to the run summary.
#
# PLATFORM is linux-x86_64, macos-arm64 or windows-x86_64. ROOT is the
# directory holding the extracted distribution tree.
set -euo pipefail
: "${PLATFORM:?platform}" "${ROOT:?extracted bundle}" "${SOURCE:?release script}"
conf="$SOURCE/scripts/release/floors.conf"

# The files under ROOT whose first four bytes are $1, as hex.
binaries() {
    local file
    while IFS= read -r -d '' file; do
        [[ $(head -c4 "$file" | od -An -tx1 | tr -d ' \n') == "$1" ]] && printf '%s\n' "$file"
    done < <(find "$ROOT" -type f -print0)
    return 0
}

# Whether version $1 is at most version $2.
not_above() { [[ $(printf '%s\n%s\n' "$1" "$2" | LC_ALL=C sort -V | tail -1) == "$2" ]]; }

case "$PLATFORM" in
    linux-x86_64)
        # The oldest glibc any required symbol version comes from. A
        # host with an older glibc cannot load the executable at all.
        elves=()
        while IFS= read -r file; do elves+=("$file"); done < <(binaries 7f454c46)
        [[ ${#elves[@]} -gt 0 ]] || { echo "no ELF files under $ROOT" >&2; exit 1; }
        need=$(objdump -T "${elves[@]}" | grep -oE 'GLIBC_[0-9.]+' | sed 's/GLIBC_//' |
            sort -V | tail -1)
        [[ -n $need ]] || { echo "no GLIBC symbol version found" >&2; exit 1; }
        want=$(sed -n 's/^glibc=//p' "$conf")
        [[ -n $want ]] || { echo "floors.conf has no glibc floor" >&2; exit 1; }
        not_above "$need" "$want" || {
            echo "the Linux archives need glibc $need, above the documented floor $want" >&2
            exit 1
        }
        printf 'linux: glibc %s required, floor %s\n' "$need" "$want"
        ;;
    macos-arm64)
        # The oldest macOS version the loader accepts, from each Mach-O
        # executable's LC_BUILD_VERSION minos.
        machos=()
        while IFS= read -r file; do machos+=("$file"); done < <(binaries cffaedfe)
        [[ ${#machos[@]} -gt 0 ]] || { echo "no Mach-O files under $ROOT" >&2; exit 1; }
        need=$(otool -l "${machos[@]}" |
            awk '/cmd LC_BUILD_VERSION/ {found=1} found && /minos/ {print $2; found=0}' |
            sort -V | tail -1)
        [[ -n $need ]] || { echo "no LC_BUILD_VERSION minos found" >&2; exit 1; }
        want=$(sed -n 's/^macos=//p' "$conf")
        [[ -n $want ]] || { echo "floors.conf has no macos floor" >&2; exit 1; }
        not_above "$need" "$want" || {
            echo "the macOS archives need macOS $need, above the documented floor $want" >&2
            exit 1
        }
        printf 'macos: minos %s required, floor %s\n' "$need" "$want"
        ;;
    windows-x86_64)
        # The GNU C runtime the archives are linked with. There is no
        # symbol-version floor to check; the version is recorded.
        need=$(gcc -dumpfullversion 2>/dev/null || gcc -dumpversion)
        printf 'windows: MinGW-w64 GCC %s\n' "$need"
        ;;
    *) exit 1 ;;
esac