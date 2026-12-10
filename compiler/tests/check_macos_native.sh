#!/bin/bash
# Run on the Mac with the same source checkout and architecture as the seed.
set -euo pipefail

if [[ ${1:-} == --intel ]]; then
  intel_only=true
  shift
else
  intel_only=false
fi
if [[ $# != 2 ]]; then
  echo 'usage: check_macos_native.sh MACHO_SEED SCRATCH_DIR' >&2
  exit 2
fi
if [[ $(uname -s) != Darwin || $(sysctl -n sysctl.proc_translated 2>/dev/null || true) == 1 ]]; then
  echo 'the macOS gate requires a native macOS process' >&2
  exit 2
fi
case $(uname -m) in
  x86_64) target=macos-x64 ;;
  arm64)
    if "$intel_only"; then
      echo 'the Intel gate requires an Intel Mac' >&2
      exit 2
    fi
    target=macos-arm64 ;;
  *) echo 'unsupported macOS architecture' >&2; exit 2 ;;
esac

source_root=$(cd "$(dirname "$0")/.." && pwd -P)
project_root=$(cd "$source_root/../../.." && pwd -P)
modules="$project_root/.scratch/new-repos"
mkdir -p -- "$2"
scratch=$(cd "$2" && pwd -P)
work=$(mktemp -d "$scratch/tigr-$target.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
install -m 700 -- "$1" "$work/stage1"
printf 'Native runner: %s %s, macOS %s\n' "$(uname -s)" "$(uname -m)" "$(sw_vers -productVersion)"

paths=("--path=$source_root")
for dir in pipeline native interp lexer parser rt; do
  if [[ -d "$source_root/$dir" ]]; then
    paths+=("--path=$source_root/$dir")
  fi
done
for module in tigr-pe tigr-bytesutil tigr-sha256 tigr-checksums Tigr-Graph; do
  if [[ -d "$modules/$module" ]]; then
    paths+=("--path=$modules/$module")
  fi
done
if command -v codesign >/dev/null 2>&1; then
  codesign --verify --strict "$work/stage1"
fi

"$work/stage1" "__bootstrap-$target" --host-compiler "${paths[@]}" "$source_root/tigrc.tg" "$work/stage2"
test -x "$work/stage2"
"$work/stage2" "__bootstrap-$target" --host-compiler "${paths[@]}" "$source_root/tigrc.tg" "$work/stage3"
test -x "$work/stage3"
cmp "$work/stage2" "$work/stage3"
shasum -a 256 "$work/stage3"
printf 'PASS native %s self-host fixed point\n' "$target"

build() {
  "$work/stage3" "__bootstrap-$target" "--path=$source_root" "--path=$source_root/native" "$source_root/tests/$1" "$work/$2"
  test -x "$work/$2"
}
run_42() {
  local status=0
  "$@" || status=$?
  [[ $status == 42 ]]
}

expect_trap() {
  local program=$1 reason=$2 status=0
  "$work/$program" >"$work/$program.log" 2>&1 || status=$?
  if [[ $status != 70 ]]; then
    printf '%s: expected exit 70, got %s\n' "$program" "$status" >&2
    cat "$work/$program.log" >&2
    return 1
  fi
  grep -F "$reason" "$work/$program.log"
}

build macos_x64_source_probe.tg application
app_output=$("$work/application" "$work/tệp thử.txt" 'Tiếng Việt')
[[ $app_output == $'Tiếng Việt\n523776' ]]
build arm64_list_slice_probe.tg owned-slice
run_42 "$work/owned-slice"
build win_test_coll_trap_index.tg list-bounds
expect_trap list-bounds 'index out of range'
grep -Fxq '1' "$work/list-bounds.log"
if grep -Fxq '99' "$work/list-bounds.log"; then
  echo 'list bounds fixture continued after a trap' >&2
  exit 1
fi

build macos_x64_host_probe.tg host
"$work/host" "$work/project thử.lock"
build arm64_worker_probe.tg worker
run_42 "$work/worker" native "$work/worker.log"
[[ $(/usr/bin/stat -f '%Lp' "$work/worker.log") == 600 ]]

if [[ $target == macos-arm64 ]]; then
  build arm64_argv_probe.tg argv
  run_42 "$work/argv" 'Tiếng Việt' '' '--literal'
  build arm64_files_probe.tg files
  printf 'Tiếng Việt\n' >"$work/input.txt"
  run_42 "$work/files" "$work/input.txt" "$work/output.txt" "$work/missing.txt"
  build arm64_class_probe.tg objects
  run_42 "$work/objects"
  build macos_arm64_double_ffi_probe.tg double
  run_42 "$work/double"
fi
build macos_x64_ffi_probe.tg ffi
[[ $("$work/ffi") == 4294967338 ]]
build corpus/repro/overflow_add.tg overflow
expect_trap overflow 'integer overflow'
printf 'print(6 * 7)\n' >"$work/answer.tg"
[[ $("$work/stage3" run "$work/answer.tg") == 42 ]]

bash "$source_root/tests/check_platform_project_cli.sh" "$work/stage3" "$target" .macho "$work"
printf 'PASS native %s argv, file I/O, workers, lockfiles, owned list slices, bounds, FFI, checked arithmetic and VM run\n' "$target"
