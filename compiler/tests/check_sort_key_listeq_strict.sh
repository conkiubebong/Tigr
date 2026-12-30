#!/usr/bin/env bash
set -euo pipefail

compiler=$1
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) compiler=$(cygpath -u "$compiler"); target=windows-x64; suffix=.exe ;;
  Linux) target=linux-x64; suffix= ;;
  *) echo 'This strict callback gate requires Windows or Linux x64.' >&2; exit 2 ;;
esac
test "$(uname -m)" = x86_64
compiler=$(cd "$(dirname "$compiler")" && pwd)/$(basename "$compiler")
tests="$(cd "$(dirname "$0")" && pwd)"
fixture="$tests/native_sort_key_listeq_strict.tg"
work=$(mktemp -d)
image="$work/probe$suffix"
stats="$work/memory.err"
trap 'rm -f -- "$image" "$stats"; rmdir -- "$work"' EXIT
pattern='^mem: alloc=([1-9][0-9]*) free=([0-9]+) live=0([[:space:]]|$)'
build_seconds=300
run_seconds=120
kill_after_seconds=2

run_bounded() {
    local label=$1 seconds=$2 status=0
    shift 2
    if [[ $target == windows-x64 ]]; then
        pwsh -NoProfile -File "$tests/invoke_windows_test_timeout.ps1" "$seconds" "$kill_after_seconds" "$@" || status=$?
    else
        timeout --kill-after="${kill_after_seconds}s" "${seconds}s" "$@" || status=$?
    fi
    if ((status == 124 || status == 137)); then
        printf '%s timed out after %ss (kill after %ss).\n' "$label" "$seconds" "$kill_after_seconds" >&2
    fi
    return "$status"
}

for mode in debug release; do
    run_bounded "Strict $mode build" "$build_seconds" "$compiler" build "$fixture" --target "$target" \
        "--$mode" --strict --no-cache --mem-stats --path "$tests/../native" -o "$image"
    for rounds in 1 1000 10000 40000; do
        status=0
        output=$(run_bounded "Strict $mode n=$rounds" "$run_seconds" "$image" "$rounds" 2>"$stats") || status=$?
        expected=$((177 * rounds + 54 * (rounds % 2)))
        counters=$(grep '^mem: alloc=' "$stats" || :)
        if ((status != 0)) || [[ $output != "$expected" || ! $counters =~ $pattern ]] ||
            [[ ${BASH_REMATCH[1]} != "${BASH_REMATCH[2]}" ]]; then
            printf 'Strict %s n=%s exited %s, output <%s>, expected <%s> and balanced allocations.\n' \
                "$mode" "$rounds" "$status" "$output" "$expected" >&2
            cat "$stats" >&2
            exit 1
        fi
        printf '%s strict %s n=%s output=%s alloc=%s free=%s live=0\n' \
            "$target" "$mode" "$rounds" "$output" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    done
done
