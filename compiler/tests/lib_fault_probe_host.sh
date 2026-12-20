#!/bin/sh
# Usage: sh lib_fault_probe_host.sh DAOMAI SCRATCH_DIR [--path DIR]...
set -eu

daomai=$(realpath "$1")
mkdir -p "$2"
scratch=$(realpath "$2")
source_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
shift 2

cd "$scratch"
cp "$source_dir/lib_fault_probe.tg" probe.tg
cp "$source_dir/lib_fault_probe_host.tg" "$source_dir/lib_fault_probe_oracle.tg" .
cat >tigr.toml <<'EOF'
[package]
name = "probe"
version = "0.1.0"

[[lib]]
name = "probe"
path = "probe.tg"
EOF

"$daomai" build --lib=probe --release "$@"
# Linux's packaged interpreter has no native FFI runner. Compile the same Tigr
# driver to ELF, with a C adapter for the two indirect calls.
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror -fPIC -shared "$source_dir/lib_fault_probe_call.c" -o libfault_probe_call.so
"$daomai" build lib_fault_probe_host.tg --target linux-x64 --no-cache "$@" -o fault-host
LD_LIBRARY_PATH="$scratch${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" exec ./fault-host "$scratch/probe.linux-x64.so"
