#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
set -euo pipefail

if [[ $# != 1 ]]; then
    echo 'usage: check_native_cache.sh DAO_MAI' >&2
    exit 2
fi

tests=$(cd -- "$(dirname -- "$0")" && pwd)
compiler=$1
host=linux
suffix=
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        compiler=$(cygpath -u "$compiler")
        host=windows
        suffix=.exe
        ;;
esac
compiler_dir=$(cd -- "$(dirname -- "$compiler")" && pwd)
compiler="$compiler_dir/$(basename -- "$compiler")"
output="app$suffix"
# Resolve the temporary base before creating the disposable tree.
scratch_base=$(cd -- "${TMPDIR:-/tmp}" && pwd -P)
scratch=$(mktemp -d "$scratch_base/tigr-native-cache.XXXXXXXX")
cleanup() {
    cd -- "$tests"
    if [[ $scratch == "$scratch_base"/tigr-native-cache.* && $(cd -- "$scratch" && pwd -P) == "$scratch" ]]; then
        rm -rf -- "$scratch"
    fi
}
trap cleanup EXIT
cd -- "$scratch"

record() {
    local name=$1 seconds=$2 status=0
    shift 2
    local capture="$scratch/$name"
    timeout "$seconds" "$@" >"$capture.out" 2>"$capture.err" || status=$?
    if [[ $status -ge 124 && $status -le 127 ]]; then
        cat "$capture.err" >&2
        echo "$name could not finish (status $status)" >&2
        return 1
    fi
    printf '%s\n' "$status" >"$capture.status"
}

build() {
    local name=$1
    shift
    record "$name" 45 "$compiler" build --incremental app.tg --message-format=json "$@" -o "$output"
}

printf 'from input import value\nprint(value())\n' > app.tg
printf 'def value() -> int:\n    return 71\n' > input.tg
build cold --release
cp -p -- "$output" original-image
cp -- "$output.daomai-cache" original-cache
build warm --release
if [[ $output -nt original-image || original-image -nt $output ]]; then
    echo 'cache hit changed the executable timestamp' >&2
    exit 1
fi
cp -- "$output" warm-image
record initial 5 "./$output"
printf 'def value() -> int:\n    return 97\n' > input.tg
build edited --release
build edited-warm --release
record new-input 5 "./$output"
printf 'corrupt artifact' > "$output"
build corrupt --release
record repaired 5 "./$output"
build debug --debug
build debug-warm --debug
rm -- "$output"
build missing-output --debug
record recreated 5 "./$output"
build stats-option --debug --backend-stats
cp -- "$output" before-reject-image
printf 'def value() -> int:\n    return "invalid"\n' > input.tg
build invalid-input --debug

if [[ $host == windows ]]; then
    mkdir project runtime-a runtime-b runtime-a/runtime runtime-b/runtime
    for bundle in runtime-a runtime-b; do
        cp -p -- "$compiler" "$bundle/daomai.exe"
        printf 'def rt_str_m_upper(text: str) -> str:\n    return "%s"\n' "$bundle" > "$bundle/runtime/str_case.tg"
    done
    cd project
    printf 'print("abc".upper())\n' > upper.tg
    for stage in first second return; do
        bundle=runtime-a
        if [[ $stage == second ]]; then bundle=runtime-b; fi
        entry="$scratch/$bundle/daomai.exe"
        record "bundle-$stage-run" 45 "$entry" run --path "$compiler_dir" upper.tg
        timeout 45 "$entry" build --path "$compiler_dir" upper.tg --incremental -o upper.exe
        record "bundle-$stage-built" 5 ./upper.exe
    done
    cd -- "$scratch"
fi

timeout 120 "$compiler" run --no-cache --path "$compiler_dir" "$tests/check_native_cache.tg" -- "$output" "$host"
