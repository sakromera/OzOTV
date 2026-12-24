#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

sources=(OzOTV/{Library,ExtendedFeatures,OzOTV2Engine,Localization}.swift)
flags=(-parse-as-library)
case "${1:-}" in
    "") ;;
    --coverage) flags+=(-profile-generate -profile-coverage-mapping) ;;
    *) printf 'Usage: bash Tests/run.sh [--coverage]\n' >&2; exit 2 ;;
esac

test_dir=$(mktemp -d "${TMPDIR:-/tmp}/ozotv-tests.XXXXXXXX")
trap 'rm -f "$test_dir/tests" "$test_dir/run.profraw" "$test_dir/run.profdata"; rmdir "$test_dir"' EXIT

if [[ ${1:-} == --coverage ]]; then
    xcrun swiftc "${flags[@]}" "${sources[@]}" Tests/*.swift -o "$test_dir/tests" -lz
    LLVM_PROFILE_FILE="$test_dir/run.profraw" "$test_dir/tests"
    xcrun llvm-profdata merge -sparse "$test_dir/run.profraw" -o "$test_dir/run.profdata"
    xcrun llvm-cov report "$test_dir/tests" -instr-profile="$test_dir/run.profdata" "${sources[@]}"
else
    swift run --package-path "$PWD" OzOTVCoreTests
fi
