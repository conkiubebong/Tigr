#!/usr/bin/env bash
set -euo pipefail

if (( $# > 1 )); then
    echo "Usage: $0 [path-to-daomai]" >&2
    exit 2
fi
if [[ $(uname -s) != Linux ]]; then
    echo 'This checker-retirement launcher requires native Linux.' >&2
    exit 2
fi
if ! compiler=$(command -v "${1:-daomai}"); then
    printf 'DaoMai executable not found: %s\n' "${1:-daomai}" >&2
    exit 127
fi
compiler=$(realpath -e -- "$compiler")
tests=$(cd -- "$(dirname -- "$0")" && pwd -P)
cd -P -- "$tests/../.."

scratch="$PWD/.scratch"
if [[ -L $scratch ]]; then
    printf 'Checkout scratch directory must not be a symlink: %s\n' "$scratch" >&2
    exit 2
fi
mkdir -p -- "$scratch"
work=$(mktemp -d -- "$scratch/tigr-checker-retirement.XXXXXXXX")
fixtures="$work/fixtures"
mkdir -- "$fixtures"
trap 'rm -f -- "$fixtures"/* "$work/gate" "$work/worker"; rmdir -- "$fixtures" "$work"' EXIT
gate="$work/gate"
worker="$work/worker"

build() {
    "$compiler" build "$1" --strict --release --no-cache --mem-stats \
        --path cli --path compiler --path compiler/native --path compiler/runtime \
        --path compiler/modules/tigr_pe --path compiler/modules/tigr_bytesutil \
        --path compiler/modules/tigr_sha256 --path compiler/modules/tigr_checksums \
        -o "$2"
}

run_case() {
    local mode=$1 source=$2 count=$3 output=$4
    local stem="$fixtures/current-$mode-$count" status
    if "$worker" "$source" "$count" "$mode" "$output" >"$stem.out" 2>"$stem.mem"; then
        return 0
    else
        status=$?
        printf 'Checker worker failed in %s at %s runs (exit %s)\n' "$mode" "$count" "$status" >&2
        cat -- "$stem.out" "$stem.mem" >&2 || true
        return "$status"
    fi
}

build "$tests/check_discarded_checker_node_tables.tg" "$gate"
"$gate" setup-current "$fixtures"
build "$fixtures/probe.tg" "$worker"
for count in 1 11; do
    run_case control "$tests/win_test_modules.tg" "$count" -
    run_case recheck "$tests/win_test_coll_dicts.tg" "$count" -
    run_case error "$fixtures/error.tg" "$count" -
    run_case mir "$tests/win_test_coll_dicts.tg" "$count" "$fixtures/current-$count.mir"
done
"$gate" check-current "$fixtures" --live-blocks
