#!/bin/bash
# Linux-only check. The native macOS gate is check_macos_native.sh.
set -euo pipefail

if [[ $# -lt 3 || $(uname -s) != Linux ]]; then
  echo 'usage on Linux: check_macos_arm64_shim.sh SEED SCRATCH LOADER [RUNNER [ARG ...]]' >&2
  exit 2
fi
seed=$1
scratch=$2
loader=$3
shift 3
launcher=("$@" "$loader")
source_root=$(cd "$(dirname "$0")/.." && pwd -P)
project_root=$(cd "$source_root/../../.." && pwd -P)
mkdir -p -- "$scratch"
work=$(mktemp -d "$scratch/tigr-macho-arm64-shim.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

paths=("--path=$source_root")
for dir in pipeline native interp lexer parser rt; do
  path="$source_root/$dir"
  if [[ -d $path ]]; then paths+=("--path=$path"); fi
done
for name in tigr-pe tigr-bytesutil tigr-sha256 tigr-checksums Tigr-Graph; do
  path="$project_root/.scratch/new-repos/$name"
  if [[ -d $path ]]; then paths+=("--path=$path"); fi
done

printf 'print(6 * 7)\n' >"$work/answer.tg"
[[ $("${launcher[@]}" "$seed" run "$work/answer.tg") == 42 ]]
input=$seed
for stage in stage2 stage3; do
  output="$work/$stage"
  printf 'Rebuilding %s with the ARM64 Mach-O compiler\n' "$stage"
  "${launcher[@]}" "$input" __bootstrap-macos-arm64 --host-compiler \
    "${paths[@]}" "$source_root/tigrc.tg" "$output"
  test -x "$output"
  cmp "$input" "$output"
  input=$output
done
sha256sum "$input"
echo 'PASS ARM64 Mach-O compiler with Linux C shims'
