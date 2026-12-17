#!/usr/bin/env bash
# Decides whether this run may publish (D016: not until the repository
# opts in). Prints publish=true only for an exact, lowercase `true` in
# ENABLED, in one of the two upstream repositories, on the nightly
# schedule or a version-tag push. Everything else prints publish=false.
#
# GitHub expressions compare strings without regard to case, so the
# comparison is made here, where `==` is exact.
set -euo pipefail
publish=false
case "${REPOSITORY:-}" in
    acoliver/andlang|acoliver/andlang-build) upstream=true ;;
    *) upstream=false ;;
esac
case "${EVENT:-}" in
    schedule) releasing=true ;;
    push) [[ ${REF:-} == refs/tags/v* ]] && releasing=true || releasing=false ;;
    *) releasing=false ;;
esac
if [[ ${ENABLED:-} == true && $upstream == true && $releasing == true ]]; then
    publish=true
fi
echo "publish=$publish"
