#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
# Record the probe; keep mapping assertions in the Tigr validator.
set -euo pipefail

if [[ $# != 2 && ( $# != 3 || $3 != --mixed ) ]]; then
    echo 'usage: check_linux_allocator_pool.sh DAO_MAI EXECUTABLE [--mixed]' >&2
    exit 2
fi
if ! command -v strace >/dev/null 2>&1; then
    echo 'strace is required on Linux' >&2
    exit 1
fi
tests=$(cd -- "$(dirname -- "$0")" && pwd)
compiler=$(command -v -- "$1")
compiler=$(cd -- "$(dirname -- "$compiler")" && pwd)/$(basename -- "$compiler")
executable=$(cd -- "$(dirname -- "$2")" && pwd)/$(basename -- "$2")
trace=$(mktemp "${TMPDIR:-/tmp}/tigr-pool-XXXXXX.strace")
trap 'rm -f -- "$trace"' EXIT
status=0
strace -f -qq -e trace=mmap,munmap -o "$trace" "$executable" || status=$?
if [[ $status != 0 ]]; then
    echo "probe exited $status" >&2
    exit 1
fi
"$compiler" run --path "$(dirname -- "$compiler")" "$tests/check_linux_allocator_pool.tg" -- "$trace" "${@:3}"
