#!/usr/bin/env bash
set -euo pipefail

compiler=$(realpath "$1")
tests=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
if [[ ${TIGR_KEEP_WRITE_TRACES:-0} == 0 ]]; then
    trap 'rm -f -- "$work"/*; rmdir -- "$work"' EXIT
else
    echo "Receipts in $work"
fi
writer="$work/writer"
path="$work/file"
timeout -k 2s 30s "$compiler" build "$tests/linux_file_write_progress.tg" \
    --target linux-x64 --strict --release --no-cache --mem-stats -o "$writer"

expect_balanced() {
    local report pattern='^mem: alloc=([0-9]+) free=([0-9]+) live=0([[:space:]]|$)'
    report=$(grep '^mem: ' "$1")
    [[ $report =~ $pattern && ${BASH_REMATCH[1]} == "${BASH_REMATCH[2]}" ]]
}

transfer() {
    local mode=$1 name=$2 expected=$3 writes=$4 fault=${5:-} status=0
    local stem="$work/$mode-$name"
    local -a inject=()
    if [[ -n $fault ]]; then inject=(-e "inject=$fault"); fi
    printf stale >"$path"
    timeout -k 2s 10s strace -qq -o "$stem.trace" -e trace=open,openat,write,close,exit,exit_group \
        "${inject[@]}" "$writer" "$mode" "$path" >"$stem.out" 2>"$stem.err" || status=$?
    [[ $status == "$expected" ]] || { cat "$stem.trace" "$stem.err"; return 1; }
    awk -v writes="$writes" -v status="$expected" '
        /^open(at)?\(/ && /\/file"/ { fd = $NF; opened = 1 }
        opened && $0 ~ ("^write\\(" fd ",") { if (closed) exit 1; transfers++ }
        opened && $0 ~ ("^close\\(" fd "\\)") { closed++ }
        $0 ~ ("^exit(_group)?\\(" status "\\)") && closed == 1 { finished = 1 }
        END { exit !(opened && closed == 1 && finished && transfers == writes) }
    ' "$stem.trace" || { cat "$stem.trace"; return 1; }
    if [[ $expected == 0 ]]; then
        [[ $(cat "$stem.out") == returned ]]
        if [[ $mode == empty-* ]]; then
            [[ ! -s $path ]]
        else
            printf ABCDE | cmp - "$path"
        fi
        expect_balanced "$stem.err"
    else
        [[ ! -s $stem.out ]]
    fi
    echo "$mode $name: status $status, $writes file writes, one close before exit"
}

for mode in bytes text; do
    transfer "$mode" normal 0 1
    transfer "$mode" EINTR 0 2 'write:error=EINTR:when=1'
    transfer "$mode" zero 70 1 'write:retval=0:when=1'
    transfer "$mode" ENOSPC 70 1 'write:error=ENOSPC:when=1'
    transfer "$mode" close-EIO 70 1 'close:error=EIO:when=1'
done
transfer bytes close-EINTR 70 1 'close:error=EINTR:when=1'
for mode in empty-bytes empty-text; do
    transfer "$mode" normal 0 0
    transfer "$mode" close-EIO 70 0 'close:error=EIO:when=1'
done

for mode in bytes text; do
    status=0
    timeout -k 2s 10s strace -qq -o "$work/$mode-open.trace" -e trace=open,openat,close \
        "$writer" "$mode" "$work/missing/file" >"$work/$mode-open.out" 2>"$work/$mode-open.err" || status=$?
    [[ $status == 70 && ! -s $work/$mode-open.out ]]
    [[ $(cat "$work/$mode-open.err") == "$work/missing/file" ]]
    grep -qE '^open(at)?\(.* = -1 ENOENT' "$work/$mode-open.trace"
    if grep -q '^close(' "$work/$mode-open.trace"; then
        cat "$work/$mode-open.trace"
        exit 1
    fi
done

printf ABCDE >"$path"
status=0
timeout -k 2s 10s strace -qq -o "$work/invalid-byte.trace" -e trace=open,openat,close \
    "$writer" invalid-byte "$path" >"$work/invalid-byte.out" 2>"$work/invalid-byte.err" || status=$?
[[ $status == 70 && ! -s $work/invalid-byte.out ]]
if grep -qE '^(open|openat|close)\(' "$work/invalid-byte.trace"; then
    cat "$work/invalid-byte.trace"
    exit 1
fi
printf ABCDE | cmp - "$path"

for mode in bytes text; do
    timeout -k 2s 20s gdb -q -nx -nh -batch -ex 'set $zero_second = 0' -x "$tests/linux_file_short_write.gdb" \
        --args "$writer" "$mode" "$path" >"$work/$mode-short.log" 2>&1
    for line in 'request 0 offset=0 remaining=5' 'request 1 offset=2 remaining=3' \
        'request 2 offset=4 remaining=1' 'exit=0 writes=3 closes=1'; do
        grep -Fx "$line" "$work/$mode-short.log"
    done
    printf ABCDE | cmp - "$path"
    expect_balanced "$work/$mode-short.log"

    timeout -k 2s 20s gdb -q -nx -nh -batch -ex 'set $zero_second = 1' -x "$tests/linux_file_short_write.gdb" \
        --args "$writer" "$mode" "$path" >"$work/$mode-partial-zero.log" 2>&1
    for line in 'request 0 offset=0 remaining=5' 'request 1 offset=2 remaining=3' 'exit=70 writes=2 closes=1'; do
        grep -Fx "$line" "$work/$mode-partial-zero.log"
    done
    if grep -Fxq 'returned' "$work/$mode-partial-zero.log"; then
        cat "$work/$mode-partial-zero.log"
        exit 1
    fi
    printf AB | cmp - "$path"
done
