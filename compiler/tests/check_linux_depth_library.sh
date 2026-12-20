#!/usr/bin/env bash
# Run with the exact Linux x64 compiler to be verified.
set -euo pipefail
compiler=$(realpath "$1")
fixture=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/linux_depth_library
scratch=$(mktemp -d)
trap 'rm -f -- "$scratch"/{depth_test_bridge.so,host,inline.so,no-inline.so,stdout,stderr}; rmdir -- "$scratch"' EXIT
cd "$scratch"
ulimit -c 0
cc -Wall -Wextra -Werror -fPIC -shared -DDEPTH_TEST_BRIDGE "$fixture/host.c" -o depth_test_bridge.so
cc -Wall -Wextra -Werror -pthread "$fixture/host.c" -o host -ldl
export LD_LIBRARY_PATH="$scratch${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for variant in inline no-inline; do
    flags=()
    if [[ $variant == no-inline ]]; then flags=(--ssa-no-inlining); fi
    "$compiler" build --target linux-x64 --strict --release --no-cache "${flags[@]}" \
        --manifest-path "$fixture/tigr.toml" --locked --lib -o "$variant.so"
    readelf -lW "$variant.so" | grep -E '^[[:space:]]+TLS[[:space:]]'
    readelf -rDW "$variant.so" | grep -F R_X86_64_DTPMOD64
    timeout 60 ./host "./$variant.so" ok
    for mode in trap nested-trap closed-stderr; do
        code=0
        timeout 30 ./host "./$variant.so" "$mode" >stdout 2>stderr || code=$?
        printf '%s %s: status %s\n' "$variant" "$mode" "$code"
        test "$code" = 70
        test ! -s stdout
        if [[ $mode == closed-stderr ]]; then
            test ! -s stderr
        else
            test "$(cat stderr)" = 'trap: stack overflow'
        fi
    done
done