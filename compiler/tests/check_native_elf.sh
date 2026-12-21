#!/usr/bin/env bash
# Run from the Tigr repository on Linux x86-64.
set -euo pipefail

tigr=${1:?usage: bash compiler/tests/check_native_elf.sh /path/to/tigr}
scratch=$(mktemp -d)
printf 'ELF test artifacts: %s\n' "$scratch"
sed -n '1,$p' compiler/native/linux_bootstrap_elf.tg compiler/tests/elf64_payload.tg |
    "$tigr" dev self-host-compile /dev/stdin -o "$scratch/writer"
chmod +x "$scratch/writer"
timeout 8 "$scratch/writer" > "$scratch/image"
chmod +x "$scratch/image"
readelf -W -h -l "$scratch/image"
timeout 8 "$scratch/image" > "$scratch/stdout"
diff -u <(printf '42\n') "$scratch/stdout"
printf 'emitted ELF stdout: '
sed -n '1p' "$scratch/stdout"

"$tigr" dev self-host-compile /dev/stdin -o "$scratch/invalid-byte" <<'TG'
bytes: list[int] = [1, 256]
__bootstrap_stdout_bytes(bytes)
TG
chmod +x "$scratch/invalid-byte"
status=0
timeout 8 "$scratch/invalid-byte" > "$scratch/invalid.out" 2> "$scratch/invalid.err" || status=$?
test "$status" -eq 70
test ! -s "$scratch/invalid.out"
diff -u <(printf 'bootstrap byte out of range\n') "$scratch/invalid.err"
printf 'invalid byte rejected before writing\n'
