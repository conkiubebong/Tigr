#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
    echo 'usage: check_ssa_packed_release.sh DAO_MAI' >&2
    exit 2
fi

tests=$(cd -- "$(dirname -- "$0")" && pwd)
compiler=$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")
validator="$tests/check_ssa_packed_release.tg"
scratch=$(mktemp -d)
trap 'rm -f -- "$scratch"/*; rmdir -- "$scratch"' EXIT

record_run() {
    local binary=$1 name=$2 status=0
    shift 2
    (cd -- "$scratch" && timeout 30 "$binary" "$@") >"$scratch/$name.out" 2>"$scratch/$name.err" || status=$?
    printf '%s\n' "$status" >"$scratch/$name.status"
}

timeout 60 "$compiler" run --path "$tests" "$validator" -- plan >"$scratch/plan"
while read -r source name; do
    binary="$scratch/$name"
    trace="$scratch/$name.trace"
    if ! timeout 60 "$compiler" build "$tests/$source.tg" --release --backend=ssa \
        --target linux-x64 --no-cache "--ssa-dump=$name" -o "$binary" >"$trace" 2>&1; then
        cat "$trace" >&2
        exit 1
    fi
    if [[ $source != ssa_packed_release_probe ]]; then
        record_run "$binary" "$name"
    fi
    if [[ $name == read_arbitrary ]]; then
        for rounds in 1 1000; do
            record_run "$binary" "$name-$rounds" "$rounds" sample.bin
        done
    fi
done <"$scratch/plan"
timeout 60 "$compiler" run --path "$tests" "$validator" -- verify "$scratch" "$tests" linux-x64
