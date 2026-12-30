#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 4 ]]; then
    echo 'usage: check_linux_mem_stats.sh CANDIDATE BASELINE RUNTIME OUTPUT_DIR' >&2
    exit 2
fi
candidate=$(realpath "$1")
baseline=$(realpath "$2")
runtime=$(realpath "$3")
fixtures=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/linux_mem_stats
mkdir -p -- "$4"
work=$(realpath "$4")
export TMPDIR="$work" TMP="$work" TEMP="$work"
cd -- "$work"
ulimit -c 0

build() {
    local compiler=$1 fixture=$2 profile=$3 image=$4
    shift 4
    if ! "$compiler" build "$fixtures/$fixture.tg" --target linux-x64 "--$profile" \
        --path "$runtime" --no-cache "$@" -o "$image" >"$image.build.out" 2>"$image.build.err"; then
        cat "$image.build.out" "$image.build.err" >&2
        return 1
    fi
}

check_run() {
    local tag=$1 expected_status=$2 expected_out=$3 expected_err=$4 actual_status=0
    shift 4
    timeout -k 2s 20s "$@" >"$tag.out" 2>"$tag.err" || actual_status=$?
    if [[ "$actual_status" != "$expected_status" ]] ||
        ! cmp -s "$tag.out" <(printf '%s\n' "$expected_out") ||
        ! cmp -s "$tag.err" <(if [[ -n "$expected_err" ]]; then printf '%s\n' "$expected_err"; fi); then
        printf '%s failed (exit %s, expected %s)\n' "$tag" "$actual_status" "$expected_status" >&2
        cat "$tag.out" "$tag.err" >&2
        return 1
    fi
    printf '%s\t%s\t%s\t%s\n' "$tag" "$actual_status" "$expected_out" "$expected_err"
}

printf 'case\texit\tstdout\tstderr\n'
for profile in debug release; do
    while read -r fixture status stdout alloc free live; do
        stem="$fixture-$profile"
        build "$baseline" "$fixture" "$profile" "$stem.base"
        build "$candidate" "$fixture" "$profile" "$stem.default"
        if [[ "$fixture" == threads ]] && ! cmp -s "$stem.base" "$stem.default"; then
            # Older emitters described just the null and section-name sections.
            # Only accept the transition from that layout to four sections.
            read -r old_count old_names < <(od -An -tu2 -j 60 -N 4 "$stem.base")
            read -r new_count new_names < <(od -An -tu2 -j 60 -N 4 "$stem.default")
            [[ "$old_count $old_names" == '2 1' && "$new_count $new_names" == '4 3' ]]
            section_offset=$(od -An -tu8 -j 40 -N 8 "$stem.base")
            (( section_offset >= 64 ))
            cmp -n 60 "$stem.base" "$stem.default"
            cmp -i 64 -n "$((section_offset - 64))" "$stem.base" "$stem.default"
            readelf -W -h -l -S -d "$stem.default" >"$stem.headers" 2>"$stem.readelf.err"
            test ! -s "$stem.readelf.err"
        else
            cmp "$stem.base" "$stem.default"
        fi
        build "$candidate" "$fixture" "$profile" "$stem.stats" --mem-stats
        if cmp -s "$stem.default" "$stem.stats"; then
            echo "$stem --mem-stats did not change the image" >&2
            exit 1
        fi
        check_run "$stem.default" "$status" "$stdout" '' "./$stem.default"
        check_run "$stem.stats" "$status" "$stdout" \
            "mem: alloc=$alloc free=$free live=$live" "./$stem.stats"
    done <<'CASES'
exact 0 67 67 66 1
growth 0 40000 14 14 0
exit 37 37 1 1 0
threads 0 joined 514 514 0
CASES

    exact="exact-$profile.stats"
    check_run "$exact.unmap-error" 0 67 'mem: alloc=67 free=65 live=2' \
        strace -qq -e trace=mmap,munmap -e inject=munmap:error=ENOMEM:when=1 \
        -o "$exact.unmap-error.trace" "./$exact"
    grep -Eq 'mmap\(NULL, 65553,.* = 0x' "$exact.unmap-error.trace"
    if grep -q 'mmap(NULL, 65552,' "$exact.unmap-error.trace"; then
        echo 'the last pooled size used a dedicated mapping' >&2
        exit 1
    fi
    grep -Eq 'munmap\(0x[0-9a-f]+, 65553\).*ENOMEM.*INJECTED' "$exact.unmap-error.trace"

    growth="growth-$profile.stats"
    check_run "$growth.remap" 0 40000 'mem: alloc=14 free=14 live=0' \
        strace -qq -e trace=mremap -o "$growth.remap.trace" "./$growth"
    grep -Eq 'mremap\(.*MREMAP_MAYMOVE\).* = 0x' "$growth.remap.trace"
    check_run "$growth.remap-error" 0 40000 'mem: alloc=15 free=15 live=0' \
        strace -qq -e trace=mremap -e inject=mremap:error=ENOMEM:when=1 \
        -o "$growth.remap-error.trace" "./$growth"
    grep -Eq 'mremap\(.*\).*ENOMEM.*INJECTED' "$growth.remap-error.trace"

    thread="threads-$profile.stats"
    check_run "$thread.exit-trace" 0 joined 'mem: alloc=514 free=514 live=0' \
        strace -f -qq -e trace=exit,exit_group -o "$thread.exit.trace" "./$thread"
    test "$(grep -Ec '^[[:space:]]*[0-9]+[[:space:]]+exit\(17(\)|[[:space:]]+<unfinished \.\.\.>)' "$thread.exit.trace")" = 4
    test "$(grep -Ec '^[[:space:]]*[0-9]+[[:space:]]+exit\(0(\)|[[:space:]]+<unfinished \.\.\.>)' "$thread.exit.trace")" = 1
    if grep -q 'exit_group(' "$thread.exit.trace"; then
        echo 'the runtime used process-wide exit' >&2
        exit 1
    fi

    leader="exit-$profile.stats"
    status=0
    timeout -k 2s 20s "./$leader" >"$leader.closed.out" 2>&- || status=$?
    test "$status" = 37
    cmp "$leader.closed.out" <(printf '37\n')
    status=0
    (
        exec 3> >(exit 0)
        wait "$!"
        exec timeout -k 2s 20s "./$leader" 2>&3
    ) >"$leader.broken-pipe.out" || status=$?
    test "$status" = 37
    cmp "$leader.broken-pipe.out" <(printf '37\n')
    printf '%s.stderr-failures\t37\t37\tclosed and broken pipe\n' "$leader"
done
