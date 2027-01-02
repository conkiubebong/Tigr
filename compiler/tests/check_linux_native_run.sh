#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
set -euo pipefail

if [[ $# != 2 && $# != 3 ]]; then
    echo 'usage: check_linux_native_run.sh DAO_MAI OUTPUT_DIR [RUNTIME_ROOT]' >&2
    exit 2
fi
if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
    echo 'check_linux_native_run.sh requires Linux x64' >&2
    exit 2
fi
for tool in strace timeout; do
    if ! command -v "$tool" >/dev/null; then
        echo "check_linux_native_run.sh requires $tool" >&2
        exit 2
    fi
done

tests=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
compiler=$(realpath -e -- "$1")
test -x "$compiler"
paths=()
if [[ $# == 3 ]]; then
    paths=(--path "$(realpath -e -- "$3")")
fi
mkdir -p -- "$2"
work=$(mktemp -d "$(realpath -e -- "$2")/native-run.XXXXXXXX")
mkdir -- "$work/bin" "$work/app" "$work/tmp" "$work/cache"
# A regression in --no-cache must not write beside the supplied compiler.
cp -- "$compiler" "$work/bin/daomai"
chmod u+x -- "$work/bin/daomai"
if [[ -d $(dirname -- "$compiler")/runtime ]]; then
    cp -R -- "$(dirname -- "$compiler")/runtime" "$work/bin/runtime"
fi
compiler="$work/bin/daomai"

export TMPDIR="$work/tmp" TMP="$work/tmp" TEMP="$work/tmp" XDG_CACHE_HOME="$work/cache"
export TIGR_NATIVE_RUN_TEST_ENV=$'value with spaces and "quotes"\nsecond line'
ulimit -c 0
cd -- "$work/app"
source='argv probe.tg'
cp -- "$tests/linux_native_run/probe.tg" "$source"
cp -- "$tests/linux_native_run/reject.tg" reject.tg
# What a stopped run left behind; the first cleanup check fails unless it is swept.
mkdir .daomai-run.tmp-999999999-1
: >.daomai-run.tmp-999999999-1/program

fail() {
    printf '%s (captures in %s)\n' "$*" "$work" >&2
    exit 1
}

run() {
    local name=$1 expected_status=$2 status=0
    shift 2
    timeout -k 2s 30s "$@" >"$work/$name.out" 2>"$work/$name.err" || status=$?
    if [[ $status != "$expected_status" ]]; then
        cat "$work/$name.out" "$work/$name.err" >&2
        fail "$name exited $status, expected $expected_status"
    fi
}

check_stdout() {
    local name=$1
    shift
    if ! cmp -s "$work/$name.out" <(printf '[%s]\n' "$source" "$@"); then
        diff -u <(printf '[%s]\n' "$source" "$@") "$work/$name.out" >&2 || :
        fail "$name changed application argv or stdout"
    fi
}

check_stderr() {
    if ! cmp -s "$work/$1.err" <(printf '%s\n' 'native run stderr'); then
        cat "$work/$1.err" >&2
        fail "$1 changed application stderr"
    fi
}

check_cleanup() {
    local name=$1 image left
    if [[ $name != reject ]]; then
        test -s launched-image.txt || fail "$name did not record the launched ELF"
        mv -- launched-image.txt "$work/$name.image"
        image=$(cat -- "$work/$name.image")
        image=${image%" (deleted)"}
        if [[ $image != /* || -e $image || -L $image ]]; then
            fail "$name did not retire the launched ELF: $image"
        fi
    fi
    left=$(find "$work/app" "$TMPDIR" "$XDG_CACHE_HOME" -mindepth 1 \
        ! -path "$work/app/$source" ! -path "$work/app/reject.tg" -print -quit)
    if [[ -n $left ]]; then
        fail "$name left private output or cache files: $left"
    fi
    left=$(find "$work/bin" -mindepth 1 -path "$work/bin/runtime" -prune \
        -o ! -path "$compiler" -print -quit)
    if [[ -n $left ]]; then
        fail "$name left files beside the compiler: $left"
    fi
}

args=(exit '' 'with spaces' ' leading and trailing ' "quote\"and'quote"
    '$(false);*' $'line one\nline two\n' --mem-debug --no-cache --)
native=("$compiler" run --native --no-cache "${paths[@]}")

trace="$work/exec.trace"
run argv 37 strace -f -qq -s 4096 -e trace=%file,execve,execveat -o "$trace" \
    "${native[@]}" "$source" -- "${args[@]}"
check_stdout argv "${args[@]}"
check_stderr argv
# One exec for DaoMai and one successful exec of the app. A shell in between,
# even one that uses exec to replace itself, adds another recorded exec.
mapfile -t exec_calls < <(grep -E 'execve(at)?\(' "$trace")
if [[ ${#exec_calls[@]} != 2 || ${exec_calls[1]} != *"\"$source\""* ||
      ! ${exec_calls[1]} =~ =[[:space:]]0$ ]]; then
    printf '%s\n' "${exec_calls[@]}" >&2
    fail 'expected DaoMai to execute the application directly'
fi
if grep -Eq '(/|")(__tgcache__|cache\.key)(/|")' "$trace"; then
    fail '--no-cache run accessed the compiler cache'
fi
check_cleanup argv

run natural-exit 0 "${native[@]}" "$source" normal
check_stdout natural-exit normal
check_stderr natural-exit
check_cleanup natural-exit

run application-exit-125 125 "${native[@]}" "$source" -- exit125
check_stdout application-exit-125 exit125
check_stderr application-exit-125
check_cleanup application-exit-125

run signal 143 "${native[@]}" "$source" -- signal
check_stdout signal signal
check_stderr signal
check_cleanup signal

run mem-stats 37 "${native[@]}" --mem-stats "$source" -- exit
check_stdout mem-stats exit
mapfile -t stats < "$work/mem-stats.err"
if [[ ${#stats[@]} != 2 || ${stats[0]} != 'native run stderr' ||
      ! ${stats[1]} =~ ^mem:\ alloc=[1-9][0-9]*\ free=[0-9]+\ live=[0-9]+$ ]]; then
    cat "$work/mem-stats.err" >&2
    fail '--mem-stats did not reach the compiled application'
fi
check_cleanup mem-stats

status=0
timeout -k 2s 30s "${native[@]}" reject.tg >"$work/reject.out" 2>"$work/reject.err" || status=$?
if (( status == 0 || status >= 124 )) ||
    ! grep -qF 'native_run_missing_symbol' "$work/reject.out" "$work/reject.err"; then
    cat "$work/reject.out" "$work/reject.err" >&2
    fail "expected a source error from native compilation, got exit $status"
fi
check_cleanup reject

printf 'Linux x64 native run: PASS (%s)\n' "$work"
