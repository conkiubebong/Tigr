#!/usr/bin/env bash
# Verify the extracted compiler and its sibling runtime before native smoke.
set -euo pipefail

if [[ $# != 5 ]]; then
  echo 'usage: verify_macos_package.sh PACKAGE_DIR VERSION SOURCE_COMMIT SOURCE_REPO TARGET' >&2
  exit 2
fi
home=$1
version=$2
source_commit=$3
repo=$4
target=$5

fail() { echo "macOS package verification: $*" >&2; exit 1; }
[[ $source_commit =~ ^[0-9a-f]{40}$ ]] || fail 'expected a full lowercase source SHA'
case "$target" in
  macos-x64) arch=x86_64 ;;
  macos-arm64) arch=arm64 ;;
  *) fail "unsupported target $target" ;;
esac
[[ $(uname -m) == "$arch" ]] || fail "runner is not $arch"
[[ -f "$home/daomai" && -x "$home/daomai" && ! -L "$home/daomai" ]] || fail 'missing packaged executable'
[[ $(lipo -archs "$home/daomai") == "$arch" ]] || fail "packaged compiler is not $arch"

output=$("$home/daomai" --version)
grep -Fxq "DaoMai $version" <<<"$output" || fail "expected DaoMai $version: $output"
reported_commit=$(sed -n 's/^Build commit: //p' <<<"$output")
[[ $reported_commit == "$source_commit" ]] || fail "expected Build commit: $source_commit; --version reported: $output"
grep -Exq 'Build source: (clean|dirty)' <<<"$output" || fail "missing build source state: $output"

[[ -d "$home/rt" && ! -L "$home/rt" ]] || fail 'missing packaged runtime directory'
work=$(mktemp -d "${TMPDIR:-/tmp}/tigr-macos-runtime.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
git -C "$repo" archive "$source_commit" compiler/rt | tar -xf - -C "$work"
shopt -s dotglob nullglob
expected=("$work/compiler/rt/"*.tg)
packaged=("$home/rt/"*)
[[ ${#expected[@]} -gt 0 && ${#packaged[@]} -eq ${#expected[@]} ]] || fail 'packaged runtime file count differs from source'
for module in "${expected[@]}"; do
  name=${module##*/}
  actual="$home/rt/$name"
  [[ -f "$actual" && ! -L "$actual" ]] && cmp -s "$module" "$actual" || fail "packaged runtime differs: rt/$name"
done
echo "MACOS-PACKAGE-OK target=$target version=$version commit=$source_commit runtime_files=${#expected[@]}"
