#!/bin/sh
# Runs tests/diskfull: a build store on a small volume made for the test,
# filled while a build runs. macOS uses a disk image (hdiutil); Linux a
# tmpfs, which needs sudo, as on CI runners.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/andlang-build" > /dev/null 2>&1 || true
"$root/scripts/andlang" build --release --error-format=short "$root/tests/diskfull" -o "$root/out/bin/diskfull"

work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-diskfull.XXXXXX")
vol="$work/vol"
mkdir -p "$vol"
case "$(uname -s)" in
Darwin)
    # A catalog clump of 256 blocks (1 MiB): newfs_hfs sizes the catalog
    # from it, so the catalog never grows during the test. A catalog that
    # must grow on a nearly full volume cannot use the small, scattered
    # pieces collection frees, and then every new file fails with ENOSPC
    # while megabytes are free (docs/design/store.md, "A full disk").
    hdiutil create -quiet -size 32m -fs HFS+ -fsargs "-c c=256" -volname andl-diskfull -o "$work/vol.dmg"
    # -owners on: the store refuses a volume that ignores ownership.
    hdiutil attach -quiet -nobrowse -owners on -mountpoint "$vol" "$work/vol.dmg"
    cleanup() { hdiutil detach -quiet "$vol" || hdiutil detach -quiet -force "$vol"; rm -rf "$work"; }
    ;;
Linux)
    sudo -n mount -t tmpfs -o size=32m tmpfs "$vol"
    sudo -n chown "$(id -u):$(id -g)" "$vol"
    cleanup() { sudo -n umount "$vol"; rm -rf "$work"; }
    ;;
*)
    echo "diskfull: no small-volume support on $(uname -s)" >&2
    exit 2
    ;;
esac
trap cleanup EXIT

app="$work/app"
mkdir -p "$app/src" "$app/lib/src"
printf '[package]\nname = "app"\nversion = "0.1.0"\nedition = "2027"\n\n[dependencies]\nlib = { path = "lib" }\n' > "$app/andlang.toml"
printf 'import lib.{answer}\n\nfn main() {\n    println("answer {answer()}")\n}\n' > "$app/src/main.and"
printf '[package]\nname = "lib"\nversion = "0.1.0"\nedition = "2027"\n' > "$app/lib/andlang.toml"

src="$root/third_party/andlang"
ANDLANG_COMPILER="$root/out/bin/andlang"
ANDLANG_STD_DIR=${ANDLANG_STD_DIR:-$src/stage0/std}
ANDLANG_RUNTIME_DIR=${ANDLANG_RUNTIME_DIR:-$src/stage0/runtime}
export ANDLANG_COMPILER ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
"$root/out/bin/diskfull" "$root/out/bin/andlang-build" "$vol" "$app"
