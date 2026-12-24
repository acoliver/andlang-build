#!/bin/sh
# Installs the toolchain into a temporary prefix and runs tests/cli: the
# installed dispatcher against the compiler it dispatches to (#19).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-cli.XXXXXX")
trap 'rm -rf "$work"' EXIT
"$root/scripts/test-install.sh"
"$root/scripts/install.sh" "$work/prefix" > /dev/null
# With ANDLANG_INSTALL_LINT=1, also `andlang lint` (needs Node.js), so
# section 20 checks it with ast-grep; otherwise section 20 checks the
# minimal installation, without it.
if [ "${ANDLANG_INSTALL_LINT:-}" = 1 ]; then
    "$root/scripts/install-lint.sh" "$work/prefix" > /dev/null
fi
# Every command of the pinned compiler must be one the dispatcher reserves.
sed -n '/^const COMPILER_COMMANDS/,/^]/p' "$root/cmd/andlang/src/main.and" > "$work/reserved"
# Each source is read by itself, so one that is missing fails the check.
listed=$(grep '^const COMMANDS:.*\]$' "$root/third_party/andlang/compiler/src/driver.and") || {
    echo "cli: no one-line COMMANDS in the compiler's driver.and" >&2
    exit 1
}
compared=$(grep 'args\[1\].as_str() ==' "$root/third_party/andlang/compiler/src/main.and") || {
    echo "cli: no commands in the compiler's main.and" >&2
    exit 1
}
named=$(printf '%s\n' "${listed##*= }" | grep -o '"[^"]*"')
count=$(printf '%s\n' "$listed" | sed 's/^const COMMANDS: \[str; \([0-9]*\)\].*/\1/')
if [ "$(printf '%s\n' "$named" | wc -l | tr -d ' ')" != "$count" ]; then
    echo "cli: cannot read the $count commands in the compiler's driver.and" >&2
    exit 1
fi
handled=$(printf '%s\n' "$compared" | grep -o 'args\[1\].as_str() == "[^"]*"' | grep -o '"[^"]*"')
commands=$(printf '%s\n%s\n' "$named" "$handled" | sort -u)
for name in $commands; do
    if ! grep -Fq "$name" "$work/reserved"; then
        echo "cli: the compiler's command $name is not in COMPILER_COMMANDS of cmd/andlang" >&2
        exit 1
    fi
done
ANDLANG_CACHE_DIR="$root/out/cache" "$root/scripts/andlang" build --release --error-format=short \
    "$root/tests/cli" -o "$root/out/bin/cli"
mkdir "$work/scratch"
cp -R "$root/tests/cli/fixtures/." "$work/scratch/"
mkdir "$work/scratch/dir with space ü"
mv "$work/scratch/args.and" "$work/scratch/dir with space ü/"
# Resolve symbolic links in the paths (macOS /var -> /private/var), as the
# dispatcher reports its own path resolved.
prefix=$(cd "$work/prefix" && pwd -P)
scratch=$(cd "$work/scratch" && pwd -P)
"$root/out/bin/cli" "$prefix" "$scratch"
