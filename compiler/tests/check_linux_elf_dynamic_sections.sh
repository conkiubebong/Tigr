#!/usr/bin/env bash
# Check a Linux x64 ET_EXEC emitted from linux_ffi_import_layout.tg.
set -euo pipefail
export LC_ALL=C

if [[ $# != 1 ]]; then
    echo 'usage: check_linux_elf_dynamic_sections.sh IMAGE' >&2
    exit 2
fi

headers=$(readelf -W -h -l -S -d -- "$1" 2>&1)
printf '%s\n' "$headers"
if grep -Eq '^(readelf:|Error:|Warning:)' <<<"$headers"; then
    exit 1
fi
grep -Eq '^[[:space:]]*Type:[[:space:]]+EXEC ' <<<"$headers"
needed=$(sed -n 's/.*(NEEDED).*Shared library: \[\([^]]*\)\].*/\1/p' <<<"$headers")
test "$needed" = 'libc.so.6
ld-linux-x86-64.so.2'

section() {
    awk -v name="$1" '
        sub(/^[[:space:]]*\[[[:space:]]*/, "") && $2 == name {
            sub(/]$/, "", $1)
            print
        }' <<<"$headers"
}

read -r strings_index _ strings_type strings_addr strings_offset strings_size strings_entry \
    strings_flags _ _ strings_align < <(section .dynstr)
read -r _ _ dynamic_type dynamic_addr dynamic_offset dynamic_size dynamic_entry \
    dynamic_flags dynamic_link _ dynamic_align < <(section .dynamic)
read -r _ segment_offset segment_addr _ segment_filesz segment_memsz segment_flags segment_align \
    < <(awk '$1 == "DYNAMIC" { print }' <<<"$headers")
read -r _ load_offset load_addr _ load_filesz _ _ _ _ \
    < <(awk '$1 == "LOAD" { print; exit }' <<<"$headers")

test "$strings_type $strings_flags $strings_entry $strings_align" = 'STRTAB A 00 1'
test "$dynamic_type $dynamic_flags $dynamic_link $dynamic_align $dynamic_entry" \
    = "DYNAMIC A $strings_index 8 10"
test "$segment_flags $segment_align" = 'R 0x8'
(( 16#$dynamic_addr == segment_addr && 16#$dynamic_offset == segment_offset ))
(( 16#$dynamic_size == segment_filesz && segment_filesz == segment_memsz ))
(( 16#$strings_addr == load_addr + 16#$strings_offset - load_offset ))
(( 16#$strings_offset >= load_offset && 16#$strings_size > 0 ))
(( 16#$strings_offset + 16#$strings_size <= load_offset + load_filesz ))
printf 'ELF DYNAMIC SECTIONS OK %s\n' "$1"
