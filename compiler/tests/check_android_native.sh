#!/bin/bash
# Run a cross-built compiler and application probes on the selected Android device.
set -euo pipefail

if [[ $# != 5 ]]; then
  echo 'usage: check_android_native.sh SERIAL TARGET SEED API:PAGE_BYTES SCRATCH' >&2
  exit 2
fi
serial=$1
target=$2
seed=$3
api=${4%:*}
page=${4#*:}
case "$target" in
  android-arm64) argv_probe=arm64_argv_probe; elf_class=2; elf_machine=183 ;;
  android-armv7) argv_probe=armv7_argv_probe; elf_class=1; elf_machine=40 ;;
  android-x86_64) argv_probe=arm64_argv_probe; elf_class=2; elf_machine=62 ;;
  *) echo 'expected target android-arm64, android-armv7 or android-x86_64' >&2; exit 2 ;;
esac
if [[ ! $api =~ ^[1-9][0-9]*$ || ! $page =~ ^[1-9][0-9]*$ || $4 != *:* ]]; then
  echo 'expected numeric API:PAGE_BYTES' >&2
  exit 2
fi

if [[ ! -f $seed || $(head -c 4 "$seed") != $'\x7fELF' ]]; then
  echo 'expected an ELF compiler seed' >&2
  exit 2
fi
read -r seed_class seed_encoding < <(od -An -t u1 -j 4 -N 2 "$seed")
read -r machine_low machine_high < <(od -An -t u1 -j 18 -N 2 "$seed")
if [[ $seed_class != "$elf_class" || $seed_encoding != 1 ||
      $machine_low != "$elf_machine" || $machine_high != 0 ]]; then
  echo "compiler seed ELF does not match $target" >&2
  exit 2
fi

adb=("${ADB:-adb}" -P "${ADB_PORT:-5037}" -s "$serial")
export MSYS_NO_PATHCONV=1
local_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$1"
  elif [[ ${ADB:-} == *.exe ]] && command -v wslpath >/dev/null 2>&1; then
    wslpath -w "$1"
  else
    printf '%s\n' "$1"
  fi
}
actual_api=$("${adb[@]}" shell -n 'getprop ro.build.version.sdk' | tr -d '\r')
[[ $actual_api == "$api" ]]
primary_abi=$("${adb[@]}" shell -n 'getprop ro.product.cpu.abi' | tr -d '\r')
case "$target:$primary_abi" in
  android-arm64:arm64-v8a|android-armv7:arm64-v8a|android-armv7:armeabi-v7a) ;;
  android-x86_64:x86_64) ;;
  *) echo "Android ABI $primary_abi does not match $target" >&2; exit 2 ;;
esac
echo "Android API $actual_api, primary ABI $primary_abi"

source_root=$(cd "$(dirname "$0")/.." && pwd -P)
project_root=$(cd "$source_root/.." && pwd -P)
scratch=$(cd "$5" && pwd -P)
work=$(mktemp -d "$scratch/tigr-android-native.XXXXXXXX")
remote=/data/local/tmp/${work##*/}
created=false
cleanup() {
  if "$created"; then
    "${adb[@]}" shell -n "rm -rf '$remote'" >/dev/null || true
  fi
  if [[ ${KEEP_ANDROID_SCRATCH:-0} != 1 ]]; then
    rm -rf -- "$work"
  else
    echo "ANDROID_SCRATCH_KEPT=$work" >&2
  fi
}
trap cleanup EXIT
made=$("${adb[@]}" shell -n "mkdir '$remote' && echo TIGR_SCRATCH_READY" | tr -d '\r')
[[ $made == TIGR_SCRATCH_READY ]]
created=true
inputs=(compiler cli)
for folder in compiler/modules/tigr_pe compiler/modules/tigr_bytesutil compiler/modules/tigr_sha256 compiler/modules/tigr_checksums; do
  if [[ -d "$project_root/$folder" ]]; then
    inputs+=("$folder")
  fi
done
for module in tigr-pe tigr-bytesutil tigr-sha256 tigr-checksums Tigr-Graph; do
  path=".scratch/new-repos/$module"
  if [[ -d "$project_root/$path" ]]; then
    inputs+=("$path")
  fi
done
# Build the bundle from a staged snapshot. In particular, never let tar walk
# the live compiler checkout while another build/test process can update it.
snapshot="$work/source-tree"
mkdir "$snapshot"
for path in "${inputs[@]}"; do
  mkdir -p "$snapshot/$(dirname "$path")"
  cp -a "$project_root/$path" "$snapshot/$path"
done
tar -C "$snapshot" --exclude=.git --exclude=target --exclude=__pycache__ -cf "$work/source.tar" "${inputs[@]}"
"${adb[@]}" push "$(local_path "$seed")" "$remote/stage1"
guest_tar=$("${adb[@]}" shell -n 'if command -v tar >/dev/null 2>&1; then echo TAR_READY; fi' | tr -d '\r')
if [[ $guest_tar == TAR_READY ]]; then
  "${adb[@]}" push "$(local_path "$work/source.tar")" "$remote/source.tar"
  unpacked=$("${adb[@]}" shell -n "cd '$remote' && tar xf source.tar && rm source.tar && echo TIGR_SOURCE_READY" | tr -d '\r')
  [[ $unpacked == TIGR_SOURCE_READY ]]
else
  mkdir "$work/tree"
  tar -xf "$work/source.tar" -C "$work/tree"
  "${adb[@]}" push "$(local_path "$work/tree/repos")" "$remote"
  if [[ -d "$work/tree/.scratch" ]]; then
    "${adb[@]}" push "$(local_path "$work/tree/.scratch")" "$remote"
  fi
fi

cat >"$work/gate.sh" <<'GUEST'
set -eu
cd "$1"
target=$2
page=$3
argv_probe=$4
src="$PWD/compiler"
set -- "--path=$PWD" "--path=$src"
for dir in pipeline native interp wasm lexer parser rt; do
  if [ -d "$src/$dir" ]; then
    set -- "$@" "--path=$src/$dir"
  fi
done
for dir in tigr_pe tigr_bytesutil tigr_sha256 tigr_checksums; do
  if [ -d "$PWD/compiler/modules/$dir" ]; then
    set -- "$@" "--path=$PWD/compiler/modules/$dir"
  fi
done
for module in tigr-pe tigr-bytesutil tigr-sha256 tigr-checksums Tigr-Graph; do
  dir="$PWD/.scratch/new-repos/$module"
  if [ -d "$dir" ]; then
    set -- "$@" "--path=$dir"
  fi
done
chmod 700 stage1
echo 'Stage 2'
./stage1 "__bootstrap-$target" --host-compiler "$@" "$src/main.tg" stage2
test -x stage2
echo 'Stage 3'
./stage2 "__bootstrap-$target" --host-compiler "$@" "$src/main.tg" stage3
test -x stage3
echo 'print(6 * 7)' > answer.tg
test "$(./stage3 run answer.tg)" = 42

build_probe() {
  ./stage3 build "$src/tests/$1.tg" --path "$src" --release -o probe
  test -x probe
}

expect_status() {
  expected=$1
  shift
  status=0
  "$@" || status=$?
  if [ "$status" != "$expected" ]; then
    echo "Unexpected exit $status, expected $expected" >&2
    exit 1
  fi
}

build_probe android_random_probe
expect_status 0 ./probe >random.out
grep -Fxq 'random and time: PASS' random.out
grep '^seed ' random.out >random-seeds.out
tr -d '\r' <"$src/tests/android_random_probe.expected.txt" >random-seeds.expected
cmp random-seeds.expected random-seeds.out
echo 'Android random clock and seeded vectors: PASS'

if [ "$target" = android-armv7 ]; then
  build_probe armv7_unsigned_remainder_probe
  expect_status 0 ./probe >remainder.out 2>remainder.err
  test "$(cat remainder.out)" = 'ARMv7 unsigned remainder: PASS'
  test ! -s remainder.err
  for mode in unsigned-zero signed-zero; do
    expect_status 1 ./probe "$mode" >"remainder-$mode.out" 2>"remainder-$mode.err"
    test ! -s "remainder-$mode.out"
    test "$(cat "remainder-$mode.err")" = 'ZeroDivisionError: integer modulo by zero'
  done
  echo 'ARMv7 unsigned remainder and modulo-zero controls: PASS'
fi

test "$(./stage3 run --no-cache --mem-stats --mem-debug "$src/tests/mir_interp_pop_nested_list.tg" 2>nested-pop.err)" = 'pop ownership: PASS'
grep -E '^mem: alloc=[0-9]+ free=[0-9]+ live=[0-9]+ ' nested-pop.err
expect_status 1 ./stage3 run --no-cache --timings "$src/tests/arm64_bionic_probe.tg" >guest-ffi.out 2>guest-ffi.err
test ! -s guest-ffi.out
grep -Fx 'daomai run: native FFI is unavailable on this Android interpreter' guest-ffi.err
grep -E '^interp timing phase=reset elapsed_ms=([0-9]+|unavailable)$' guest-ffi.err

./stage3 build "$src/tests/android_page_size_probe.tg" --path "$src" --release -o page-default
./stage3 build "$src/tests/android_page_size_probe.tg" --path "$src" --release --target "$target" -o page-explicit
test -x page-default
test -x page-explicit
measured=$(./page-default)
test "$measured" = "$page"
echo "Bionic page size: $measured"
for name in android_double_ffi_probe arm_ssa_portable_probe arm64_class_probe arm64_list_slice_probe; do
  build_probe "$name"
  expect_status 42 ./probe
done
./stage3 build "$src/tests/arm_ssa_portable_probe.tg" --path "$src" --debug -o debug-probe
test -x debug-probe
expect_status 42 ./debug-probe
build_probe "$argv_probe"
expect_status 42 ./probe 'Tiếng Việt' '' '--literal'
build_probe arm64_files_probe
echo 'Tiếng Việt' > input.txt
expect_status 42 ./probe input.txt output.txt missing.txt
build_probe corpus/repro/overflow_add
expect_status 70 ./probe

mkdir project
echo 'print(42)' > project/hello.tg
cat > project/tigr.toml <<'MANIFEST'
[package]
name = "runtime-probe"
version = "0.1.0"
[[bin]]
name = "hello"
path = "hello.tg"
MANIFEST
./stage3 build --manifest-path project/tigr.toml --release
test -f project/tigr.lock
test "$(./project/hello.$target.elf)" = 42
test "$(./stage3 run --manifest-path project/tigr.toml --locked)" = 42
echo TIGR_GATE_PASS
GUEST
# Git checkouts on Windows may materialize this file with CRLF. Normalize the
# guest script before pushing it so Android always executes an LF script.
tr -d '\r' < "$work/gate.sh" > "$work/gate.lf"
mv "$work/gate.lf" "$work/gate.sh"
"${adb[@]}" push "$(local_path "$work/gate.sh")" "$remote/gate.sh"
"${adb[@]}" shell -n "sh '$remote/gate.sh' '$remote' '$target' '$page' '$argv_probe'" | tr -d '\r' | tee "$work/gate.log"
grep -qx TIGR_GATE_PASS "$work/gate.log"
"${adb[@]}" pull "$remote/stage2" "$(local_path "$work/stage2")"
"${adb[@]}" pull "$remote/stage3" "$(local_path "$work/stage3")"
"${adb[@]}" pull "$remote/page-default" "$(local_path "$work/page-default")"
"${adb[@]}" pull "$remote/page-explicit" "$(local_path "$work/page-explicit")"
cmp "$seed" "$work/stage2"
cmp "$work/stage2" "$work/stage3"
cmp "$work/page-default" "$work/page-explicit"
if command -v shasum >/dev/null 2>&1; then
  shasum -a 256 "$work/stage3"
else
  sha256sum "$work/stage3"
fi
echo "PASS $target on Android API $api, $page-byte pages"
