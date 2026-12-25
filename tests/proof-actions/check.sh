#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
PROOF_TEST_ROOT="$root" "${ANDC:-andlang}" test tests/proof-actions
