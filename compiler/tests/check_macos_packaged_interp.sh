#!/usr/bin/env bash
# Run against the exact extracted archive after verifying SHA256SUMS.
set -euo pipefail

if [[ $# != 3 ]]; then
    echo 'usage: check_macos_packaged_interp.sh DAOMAI TARGET SOURCE_COMMIT' >&2
    exit 2
fi
case "$2" in
    macos-x64) arch=x86_64 ;;
    macos-arm64) arch=arm64 ;;
    *) echo "unsupported macOS target: $2" >&2; exit 2 ;;
esac
if [[ $(uname -s) != Darwin || $(uname -m) != "$arch" ||
      $(sysctl -n sysctl.proc_translated 2>/dev/null || true) == 1 ]]; then
    echo "this gate requires a native $arch macOS runner" >&2
    exit 2
fi

compiler="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"
tests=$(cd "$(dirname "$0")" && pwd -P)
test -x "$compiler"
test "$(lipo -archs "$compiler")" = "$arch"
codesign --verify --strict "$compiler"

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/tigr-macos-interp.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"
unset TIGR_PATH
"$compiler" --version | grep -Fx "Build commit: $3"
printf 'print(6 * 7)\n' >answer.tg
test "$("$compiler" run --no-cache answer.tg)" = 42
"$compiler" build answer.tg --release --no-cache -o answer
test "$(lipo -archs answer)" = "$arch"
codesign --verify --strict answer
test "$(./answer)" = 42

# Exercise reference-mask words above bit31 with the exact packaged compiler.
# Native execution is the oracle here; no Darwin heap-counter claim is made.
for fixture in win_mem9_class_mask_words win_mem9_wide_text_list; do
    flags=(--release --no-cache)
    if [[ $fixture == win_mem9_class_mask_words ]]; then flags+=(--strict); fi
    "$compiler" build "$tests/$fixture.tg" "${flags[@]}" -o "$fixture"
    test "$(lipo -archs "$fixture")" = "$arch"
    codesign --verify --strict "$fixture"
    test "$(./"$fixture")" = 1
done
echo "PASS $2 native high-mask words and counted text lists"

nested=$("$compiler" run --no-cache --mem-stats --mem-debug --timings \
    "$tests/mir_interp_pop_nested_list.tg" 2>nested.err)
test "$nested" = 'pop ownership: PASS'
grep -E '^mem: alloc=[0-9]+ free=[0-9]+ live=[0-9]+ ' nested.err
grep -E '^interp timing phase=reset elapsed_ms=[0-9]+$' nested.err

host=$("$compiler" run --no-cache --path "$tests/.." --path "$tests/../native" \
    "$tests/macos_x64_host_probe.tg" -- 'project thử.lock')
grep -Fx 'PASS cwd, clock, process staging, atomic replace and unlink' <<<"$host"

reject() {
    local input=$1 reason=$2 status=0
    "$compiler" run --no-cache --timings "$input" >reject.out 2>reject.err || status=$?
    test "$status" = 1
    test ! -s reject.out
    grep -Fx "daomai run: native $reason is unavailable on this macOS interpreter" reject.err
    grep -E '^interp timing phase=reset elapsed_ms=[0-9]+$' reject.err
    if grep -q '^interp timing phase=execute ' reject.err; then
        echo "unsupported guest reached execution: $input" >&2
        exit 1
    fi
}

reject "$tests/macos_x64_ffi_probe.tg" FFI
cat >memory.tg <<'TG'
import mem

address: int = mem.alloc(8)
mem.free(address)
TG
reject memory.tg memory

"$compiler" build "$tests/macos_x64_ffi_probe.tg" --release --no-cache -o native-ffi
test "$(./native-ffi)" = 4294967338
echo "PASS $2 staged interpreter and native build"
