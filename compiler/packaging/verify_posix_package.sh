#!/usr/bin/env bash
# Verify the extracted compiler and its sibling runtime before native smoke.
set -euo pipefail

if [[ $# != 5 ]]; then
  echo 'usage: verify_posix_package.sh PACKAGE_DIR VERSION SOURCE_COMMIT SOURCE_REPO TARGET' >&2
  exit 2
fi
home=$1
version=$2
source_commit=$3
repo=$4
target=$5

fail() { echo "$target package verification: $*" >&2; exit 1; }
[[ $source_commit =~ ^[0-9a-f]{40}$ ]] || fail 'expected a full lowercase source SHA'
case "$target" in
  linux-x64|macos-x64) arch=x86_64 ;;
  macos-arm64) arch=arm64 ;;
  *) fail "unsupported target $target" ;;
esac
[[ $(uname -m) == "$arch" ]] || fail "runner is not $arch"
[[ -f "$home/daomai" && -x "$home/daomai" && ! -L "$home/daomai" ]] || fail 'missing packaged executable'
if [[ $target == linux-x64 ]]; then
  header=$(LC_ALL=C readelf -h "$home/daomai") || fail 'could not read packaged compiler ELF header'
  grep -Eq '^[[:space:]]*Class:[[:space:]]+ELF64$' <<<"$header" &&
    grep -Eq '^[[:space:]]*Machine:[[:space:]]+Advanced Micro Devices X86-64$' <<<"$header" ||
    fail 'packaged compiler is not x86-64 ELF64'
else
  [[ $(lipo -archs "$home/daomai") == "$arch" ]] || fail "packaged compiler is not $arch"
fi

output=$("$home/daomai" --version)
grep -Fxq "DaoMai $version" <<<"$output" || fail "expected DaoMai $version: $output"
reported_commit=$(sed -n 's/^Build commit: //p' <<<"$output")
[[ $reported_commit == "$source_commit" ]] || fail "expected Build commit: $source_commit; --version reported: $output"
grep -Exq 'Build source: (clean|dirty)' <<<"$output" || fail "missing build source state: $output"

[[ -d "$home/runtime" && ! -L "$home/runtime" ]] || fail 'missing packaged runtime directory'
work=$(mktemp -d "${TMPDIR:-/tmp}/tigr-posix-runtime.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
git -c core.autocrlf=false -C "$repo" archive "$source_commit" compiler/runtime | tar -xf - -C "$work"
shopt -s dotglob nullglob
expected=("$work/compiler/runtime/"*.tg)
packaged=("$home/runtime/"*)
[[ ${#expected[@]} -gt 0 && ${#packaged[@]} -eq ${#expected[@]} ]] || fail 'packaged runtime file count differs from source'
for module in "${expected[@]}"; do
  name=${module##*/}
  actual="$home/runtime/$name"
  [[ -f "$actual" && ! -L "$actual" ]] && cmp -s "$module" "$actual" || fail "packaged runtime differs: runtime/$name"
done
echo "POSIX-PACKAGE-OK target=$target version=$version commit=$source_commit runtime_files=${#expected[@]}"
