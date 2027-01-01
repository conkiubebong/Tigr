#!/usr/bin/env bash
# Smoke-test the exact Android release archives on a real device or an
# ABI-matching emulator. Hosted GitHub runners do not provide this device.
set -euo pipefail
# Git Bash on Windows would rewrite device paths handed to adb.exe.
export MSYS2_ARG_CONV_EXCL=/data

if [[ $# -lt 5 || $# -gt 7 ]]; then
  echo 'usage: android_release_gate.sh SERIAL DIST VERSION TARGET SOURCE_COMMIT [ANDROID_API] [SCRATCH]' >&2
  exit 2
fi
serial=$1
dist=$2
version=$3
target=$4
source_commit=$5
expected_api=${6:-}
scratch=${7:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}
adb_bin=${ADB:-adb}
tests=$(cd "$(dirname "$0")/../tests" && pwd)

fail() { echo "android release gate: $*" >&2; exit 1; }
[[ $source_commit =~ ^[0-9a-f]{40}$ ]] || fail 'SOURCE_COMMIT must be a full lowercase Git SHA'
command -v "$adb_bin" >/dev/null 2>&1 || fail "adb not found; use a self-hosted Android runner"
[[ -d $dist ]] || fail "asset directory does not exist: $dist"

if command -v sha256sum >/dev/null 2>&1; then
  sha256=(sha256sum)
else
  sha256=(shasum -a 256)
fi
(cd "$dist" && "${sha256[@]}" -c SHA256SUMS)

adb=("$adb_bin")
if [[ -n ${ADB_PORT:-} ]]; then adb+=( -P "$ADB_PORT" ); fi
adb+=( -s "$serial" )
# DaoMai's adb copies with push-daomai; stock adb has only push. ADB_PUSH overrides.
push=${ADB_PUSH:-}
if [[ -z $push ]]; then
  case "$("$adb_bin" help 2>&1 || true)" in
    *push-daomai*) push=push-daomai ;;
    *) push=push ;;
  esac
fi
state=$("${adb[@]}" get-state 2>/dev/null | tr -d '\r\n')
[[ $state == device ]] || fail 'selected device is not online'
api=$("${adb[@]}" shell getprop ro.build.version.sdk | tr -d '\r\n')
[[ -z $expected_api || $api == "$expected_api" ]] || fail "device API $api does not match requested API $expected_api"
case "$target" in
  android-arm64) abi=arm64-v8a; elf_class=2; machine=183; ffi_probe=arm64_bionic_probe.tg ;;
  # ARMv7 rejects `int` in an @extern signature, so its probe declares i64.
  android-armv7) abi=armeabi-v7a; elf_class=1; machine=40; ffi_probe=armv7_android_ffi_probe.tg ;;
  *) fail "unsupported Android target: $target" ;;
esac
abis=$("${adb[@]}" shell getprop ro.product.cpu.abilist | tr -d '\r\n')
if [[ -z $abis ]]; then
  abis=$("${adb[@]}" shell getprop ro.product.cpu.abi | tr -d '\r\n')
fi
case ",$abis," in
  *",$abi,"*) ;;
  *) fail "$target requires $abi but the device supports: $abis" ;;
esac

work=$(mktemp -d "$scratch/tigr-release-android.XXXXXXXX")
remote=
cleanup() {
  if [[ -n $remote ]]; then "${adb[@]}" shell rm -rf "$remote" >/dev/null 2>&1 || true; fi
  rm -rf -- "$work"
}
trap cleanup EXIT

archive_name="tigr-v${version}-${target}.tar.gz"
archive="$dist/$archive_name"
[[ -f $archive ]] || fail "missing archive for device ABI: $archive"
archive_sha256=$("${sha256[@]}" < "$archive")
tar -xzf "$archive" -C "$work"
home="$work/tigr-v${version}-${target}"
# Read the mode from the archive: Git Bash does not report the execute bit.
[[ -f "$home/daomai" ]] || fail "$target archive has no daomai"
tar -tvzf "$archive" | grep -E "^-rwx[^ ]* .* tigr-v${version}-${target}/daomai\$" >/dev/null ||
  fail "$target archive has no executable daomai"
read -r magic1 magic2 magic3 magic4 class byte_order <<<"$(od -An -t u1 -N 6 "$home/daomai")"
read -r machine_low machine_high <<<"$(od -An -t u1 -j 18 -N 2 "$home/daomai")"
[[ "$magic1 $magic2 $magic3 $magic4 $class $byte_order" == "127 69 76 70 $elf_class 1" &&
   "$machine_low $machine_high" == "$machine 0" ]] || fail "$target archive contains an executable for the wrong ELF architecture"
source_runtime="tigr-v${version}/compiler/runtime"
tar -xzf "$dist/tigr-v${version}-source.tar.gz" -C "$work" "$source_runtime"
(cd "$work/$source_runtime" && "${sha256[@]}" ./*.tg) | LC_ALL=C sort >"$work/source-runtime.sha256"
(cd "$home/runtime" && find . -type f -exec "${sha256[@]}" {} +) | LC_ALL=C sort >"$work/package-runtime.sha256"
diff -u "$work/source-runtime.sha256" "$work/package-runtime.sha256" ||
  fail "$target packaged runtime differs from its source archive"
daomai_sha256=$("${sha256[@]}" < "$home/daomai")
remote=/data/local/tmp/tigr-release-${RANDOM}-${RANDOM}
"${adb[@]}" shell mkdir -p "$remote"
"${adb[@]}" "$push" "$home/daomai" "$remote/daomai" >/dev/null
"${adb[@]}" shell mkdir -p "$remote/runtime"
for file in "$home"/runtime/*; do
  "${adb[@]}" "$push" "$file" "$remote/runtime/${file##*/}" >/dev/null
done
# Compare the installed payload before using the transferred compiler for smoke.
# Git Bash marks binary mode with an asterisk before the file name.
(cd "$home" && find ./daomai ./runtime -type f -exec "${sha256[@]}" {} + | sed 's/ \*/  /') |
  LC_ALL=C sort >"$work/archive-payload.sha256"
"${adb[@]}" shell "cd '$remote' && find ./daomai ./runtime -type f -exec sha256sum {} +" |
  tr -d '\r' | LC_ALL=C sort >"$work/device-payload.sha256"
diff -u "$work/archive-payload.sha256" "$work/device-payload.sha256" ||
  fail "$target device compiler or runtime differs from the archive"
"${adb[@]}" shell chmod 700 "$remote/daomai"
version_text=$("${adb[@]}" shell "$remote/daomai --version" | tr -d '\r')
grep -Fxq "DaoMai $version" <<<"$version_text" || fail "$target archive reports wrong version: $version_text"
reported_commit=$(sed -n 's/^Build commit: //p' <<<"$version_text")
[[ $reported_commit == "$source_commit" ]] || fail "$target archive expected Build commit: $source_commit; --version reported: $version_text"
"${adb[@]}" shell "printf 'print(42)\\n' > '$remote/hello.tg'"
result=$("${adb[@]}" shell "cd '$remote' && ./daomai run hello.tg" | tr -d '\r')
[[ $result == 42 ]] || fail "$target archive run probe returned: $result"
"${adb[@]}" shell "cd '$remote' && ./daomai build hello.tg --release -o hello"
result=$("${adb[@]}" shell "cd '$remote' && ./hello" | tr -d '\r')
[[ $result == 42 ]] || fail "$target archive build probe returned: $result"

"${adb[@]}" "$push" "$tests/leakmatrix/cases/s_closure_clear_retained.tg" "$remote/clear.tg" >/dev/null
"${adb[@]}" shell "cd '$remote' && ./daomai build clear.tg --release --no-cache -o clear-probe"
result=$("${adb[@]}" shell "cd '$remote' && ./clear-probe 1000" | tr -d '\r')
[[ $result == 12000 ]] || fail "$target counted list clear probe returned: $result"

"${adb[@]}" "$push" "$tests/mir_interp_pop_nested_list.tg" "$remote/nested.tg" >/dev/null
result=$("${adb[@]}" shell "cd '$remote' && ./daomai run --no-cache --timings --mem-stats --mem-debug nested.tg" 2>"$work/nested.err" | tr -d '\r')
[[ $result == 'pop ownership: PASS' ]] || fail "$target nested-list interpreter probe returned: $result"
tr -d '\r' <"$work/nested.err" >"$work/nested.normalized"
grep -E '^mem: alloc=[0-9]+ free=[0-9]+ live=[0-9]+ ' "$work/nested.normalized"
grep -E '^interp timing phase=reset elapsed_ms=([0-9]+|unavailable)$' "$work/nested.normalized"

"${adb[@]}" "$push" "$tests/$ffi_probe" "$remote/bionic.tg" >/dev/null
status=0
"${adb[@]}" shell "cd '$remote' && ./daomai run --no-cache --timings bionic.tg" >"$work/ffi.out" 2>"$work/ffi.err" || status=$?
[[ $status == 1 && ! -s "$work/ffi.out" ]] || fail "$target must reject interpreted native FFI before running guest code"
tr -d '\r' <"$work/ffi.err" >"$work/ffi.normalized"
grep -Fx 'daomai run: native FFI is unavailable on this Android interpreter' "$work/ffi.normalized"
grep -E '^interp timing phase=reset elapsed_ms=([0-9]+|unavailable)$' "$work/ffi.normalized"
"${adb[@]}" shell "cd '$remote' && ./daomai build bionic.tg --release --no-cache -o bionic"
result=$("${adb[@]}" shell "cd '$remote' && ./bionic" | tr -d '\r')
[[ $result == $'4294967338\n-1' ]] || fail "$target native Bionic FFI probe returned: $result"
echo "ANDROID-ARCHIVE-PASS target=$target api=$api abi=$abi"

printf 'ANDROID-RELEASE-GATE-PASS target=%s api=%s abi=%s commit=%s archive=%s archive_sha256=%s daomai_sha256=%s\n' \
  "$target" "$api" "$abi" "$source_commit" "$archive_name" "${archive_sha256%% *}" "${daomai_sha256%% *}"
