#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
set -euo pipefail

if (( $# < 1 || $# > 2 )) || [[ ${2:-} != "" && ${2:-} != --allow-uncached ]]; then
    echo 'usage: check_interp_finalizers.sh DAOMAI [--allow-uncached]' >&2
    exit 2
fi

compiler=$1
tests=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
runner=(timeout --kill-after=2s 120s)
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        compiler=$(cygpath -u "$compiler")
        runner=(pwsh -NoProfile -File "$tests/invoke_windows_test_timeout.ps1" 120 2)
        ;;
esac
compiler=$(cd "$(dirname "$compiler")" && pwd)/$(basename "$compiler")
compiler_dir=$(dirname "$tests")
scratch=$(mktemp -d)
origin=$PWD
cleanup() {
    cd "$origin"
    rm -f -- "$scratch/"*.out "$scratch/"*.err "$scratch/"*.status \
        "$scratch/cache.tg" "$scratch/cache-cold.mir" "$scratch/cache-edited.mir" "$scratch/cache-hit"
    if [[ -d "$scratch/__tgcache__" ]]; then
        rm -f -- "$scratch/__tgcache__/"*.mir
        rmdir -- "$scratch/__tgcache__"
    fi
    rmdir -- "$scratch"
}
trap cleanup EXIT
cd "$scratch"

record() {
    local name=$1 status=0
    shift
    "${runner[@]}" "$compiler" run --interpret --path "$compiler_dir" "$@" > "$name.out" 2> "$name.err" || status=$?
    printf '%s\n' "$status" > "$name.status"
}

for mode in ordinary strict; do
    strict=()
    if [[ $mode == strict ]]; then
        strict=(--strict)
    fi
    record "return-$mode" --no-cache --mem-stats --mem-debug "${strict[@]}" "$tests/fixtures/interp_return_drop.tg" 10000
    record "explicit-$mode" --no-cache --mem-stats --mem-debug "${strict[@]}" "$tests/fixtures/interp_explicit_destructor.tg" 1000
    record "sort-$mode" --no-cache --mem-stats --mem-debug "${strict[@]}" "$tests/fixtures/interp_keyed_sort_finalizers.tg" 1000
    record "raising-$mode" --no-cache --mem-stats --mem-debug "${strict[@]}" "$tests/fixtures/interp_checked_finalizers.tg"
    record "plain-$mode" --no-cache "${strict[@]}" "$tests/fixtures/interp_checked_finalizers.tg"
done

record containers --no-cache --mem-stats --mem-debug "$tests/fixtures/interp_checked_containers.tg"
record aliases --no-cache --mem-stats --mem-debug "$tests/fixtures/interp_moved_alias_finalizers.tg"
record shared-element --no-cache --mem-stats --mem-debug "$tests/fixtures/interp_alias_shared_element.tg"
record temporaries --no-cache --mem-stats --mem-debug "$tests/fixtures/interp_temporaries_finalizers.tg"
record borrowed-strings --no-cache --mem-debug "$tests/fixtures/interp_borrowed_string_owners.tg"
record dict-copies --no-cache --mem-debug "$tests/fixtures/interp_checked_dict_copies.tg"
record text-containers --no-cache --mem-stats --mem-debug "$tests/fixtures/interp_checked_text_containers.tg"
record scalar-items --no-cache --mem-debug "$tests/fixtures/interp_checked_scalar_items.tg"

for mode in factory alias field; do
    record "scalar-dict-$mode" --no-cache --mem-stats --mem-debug "$tests/fixtures/interp_scalar_dict_factory_arena.tg" -- "$mode" 1000
done
record sorted-dict --no-cache --mem-stats --mem-debug "$tests/interp_sorted_dict_keys_lifetime.tg" -- 1000

ordinary_dict=$tests/fixtures/interp_ordinary_scalar_dict_factory.tg
record ordinary-dict --no-cache --mem-stats --mem-debug "$ordinary_dict" -- churn 1000
record ordinary-dict-plain --no-cache "$ordinary_dict" -- churn 1000
record ordinary-dict-borrow --no-cache --mem-debug "$ordinary_dict" -- borrow 100
record checked-string-snapshots --no-cache --mem-debug "$tests/fixtures/interp_checked_string_snapshots.tg" -- 100
for mode in tables items erased; do
    flags=(--mem-debug)
    if [[ $mode == tables ]]; then flags+=(--mem-stats); fi
    record "checked-string-table-$mode" --no-cache "${flags[@]}" "$tests/fixtures/interp_checked_string_table.tg" -- "$mode"
done

fallback=$tests/fixtures/interp_rejected_finalizer_plan.tg
record fallback --no-cache "$fallback"
record strict-fallback --no-cache --strict "$fallback"

cp -- "$tests/fixtures/interp_return_drop.tg" cache.tg
record cache-cold --mem-stats cache.tg 10000
shopt -s nullglob
entries=(__tgcache__/cache.tg.interp.mi[r])
if (( ${#entries[@]} == 1 )); then
    entry=${entries[0]}
    cp -- "$entry" cache-cold.mir
    # Older mtime proves the warm run didn't rewrite a byte-identical entry.
    touch -t 200101010000 "$entry"
    record cache-warm --mem-stats --strict cache.tg 10000
    if [[ "$entry" -ot cache.tg ]]; then
        touch cache-hit
    fi
else
    record cache-warm --mem-stats --strict cache.tg 10000
fi

cp -- "$fallback" cache.tg
record cache-edited cache.tg
if (( ${#entries[@]} == 1 )); then
    cp -- "${entries[0]}" cache-edited.mir
fi

cache_mode=require-cache
if [[ ${2:-} == --allow-uncached ]]; then
    cache_mode=allow-uncached
fi
"${runner[@]}" "$compiler" run --interpret --no-cache --path "$compiler_dir" "$tests/check_interp_finalizers.tg" -- "$cache_mode"
