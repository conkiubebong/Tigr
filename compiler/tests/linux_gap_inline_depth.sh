#!/bin/sh
# Run on Linux x64 with a native DaoMai compiler.
set -eu
ulimit -c 0

compiler=${1:-daomai}
fixtures=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
scratch=$(mktemp -d)
trap 'rm -f -- "$scratch/inline-depth" "$scratch/stdout"; rmdir -- "$scratch"' EXIT

"$compiler" build "$fixtures/linux_gap_inline_depth.tg" \
    --target=linux-x64 --strict --release --no-cache -o "$scratch/inline-depth"
"$scratch/inline-depth" > "$scratch/stdout"
tr -d '\r' < "$fixtures/linux_gap_inline_depth.expected.txt" | diff -u - "$scratch/stdout"
