#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
set -euo pipefail

if [[ $# != 1 && ( $# != 3 || $2 != --seed ) ]]; then
    echo 'usage: check_x64_memory_flags.sh DAO_MAI [--seed DAO_MAI]' >&2
    exit 2
fi
tests=$(cd -- "$(dirname -- "$0")" && pwd)
host=$(uname -s)
depth=depth
suffix=
case "$host" in
    Darwin) depth=no-depth ;;
    MINGW*|MSYS*|CYGWIN*) suffix=.exe ;;
esac

absolute_compiler() {
    local path=$1
    if [[ $suffix == .exe ]]; then path=$(cygpath -u "$path"); fi
    printf '%s/%s\n' "$(cd -- "$(dirname -- "$path")" && pwd)" "$(basename -- "$path")"
}
compiler=$(absolute_compiler "$1")
seed=
if [[ $# == 3 ]]; then seed=$(absolute_compiler "$3"); fi
scratch=$(mktemp -d)
cleanup() {
    if [[ $BASH_SUBSHELL == 0 ]]; then
        rm -f -- "$scratch"/*
        rmdir -- "$scratch"
    fi
}
trap cleanup EXIT

run_timed() {
    local seconds=$1
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout "$seconds" "$@"
    elif command -v gtimeout >/dev/null 2>&1; then
        gtimeout "$seconds" "$@"
    else
        "$@" &
        local child=$! status=0
        (
            trap 'if [[ -n ${timer:-} ]]; then kill "$timer" 2>/dev/null || true; fi; exit' TERM
            timer=
            sleep "$seconds" & timer=$!
            wait "$timer"
            kill -KILL "$child" 2>/dev/null || true
        ) &
        local watchdog=$!
        wait "$child" || status=$?
        kill "$watchdog" 2>/dev/null || true
        wait "$watchdog" 2>/dev/null || true
        return "$status"
    fi
}

validate() {
    run_timed 120 "$compiler" run --path "$(dirname -- "$compiler")" "$tests/check_x64_memory_flags.tg" -- "$@"
}

build() {
    local tool=$1 fixture=$2 binary=$3 trace=$4
    shift 4
    if ! run_timed 120 "$tool" build --path "$(dirname -- "$tool")" "$tests/$fixture" \
        --strict --release --no-cache "$@" -o "$scratch/$binary$suffix" >"$scratch/$trace" 2>&1; then
        cat "$scratch/$trace" >&2
        return 1
    fi
}

record() {
    local binary=$1 mode=$2 status=0
    shift 2
    local sample="$scratch/$binary-$mode"
    run_timed 10 "$scratch/$binary$suffix" "$mode" "$@" >"$sample.out" 2>"$sample.err" || status=$?
    printf '%s\n' "$status" >"$sample.status"
}

validate plan-addresses "$depth" >"$scratch/address-plan"
validate plan-inline "$depth" >"$scratch/inline-plan"

build "$compiler" x64_memory_flags.tg candidate scale.trace --ssa-dump=small_scale
if [[ -n $seed ]]; then build "$seed" x64_memory_flags.tg seed seed.trace; fi
while IFS= read -r mode; do
    record candidate "$mode"
    if [[ -n $seed && $mode != valid ]]; then record seed "$mode"; fi
done < <(tr -d '\r' <"$scratch/address-plan")

for caller in probe_memory probe_arithmetic probe_depth; do
    build "$compiler" x64_inline_memory.tg inline "$caller.trace" "--ssa-dump=$caller" --ssa-live-check
done
build "$compiler" x64_inline_memory.tg inline-off inline-off.trace --ssa-no-inlining
while IFS= read -r mode; do
    record inline "$mode"
    record inline-off "$mode"
done < <(tr -d '\r' <"$scratch/inline-plan")

reference=none
if [[ -n $seed ]]; then reference=seed; fi
validate verify "$depth" "$scratch" "$reference"

# Heap statistics are available on the Windows and Linux x64 backends.
if [[ $host == Linux || $suffix == .exe ]]; then
    for variant in default escaping-item; do
        features=()
        if [[ $variant == escaping-item ]]; then features=(--features escaping-item); fi
        run_timed 120 "$compiler" build "$tests/fixtures/native_iter_object_matrix.tg" \
            --release --no-cache --mem-stats "${features[@]}" -o "$scratch/$variant$suffix"
        for mode in plain named rev sort exits; do
            record "$variant" "$mode" 1000
        done
    done
    validate verify-iterators "$scratch"

    run_timed 120 "$compiler" build "$tests/fixtures/native_wide_ownership.tg" \
        --release --no-cache --mem-stats -o "$scratch/wide$suffix"
    for mode in control local temporary alias unwind high; do
        record wide "$mode" 1000
    done
    run_timed 120 "$compiler" build "$tests/fixtures/native_wide_operand_unwind.tg" \
        --release --no-cache --mem-stats -o "$scratch/wide-unwind$suffix"
    record wide-unwind exceptions 1000
    run_timed 120 "$compiler" build "$tests/fixtures/native_wide_dict.tg" \
        --release --no-cache --mem-stats -o "$scratch/wide-dict$suffix"
    record wide-dict ownership
    validate verify-wide "$scratch"
fi
