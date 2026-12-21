#!/usr/bin/env bash
# Run from the Tigr repository on Linux x86-64.
set -euo pipefail

tigr=$(realpath -- "${1:?usage: bash compiler/tests/check_native_x64.sh /path/to/daomai}")
scratch=$(mktemp -d)
printf 'x64 test artifacts: %s\n' "$scratch"

compiler_paths=(
    --path cli --path compiler --path compiler/pipeline --path compiler/native
    --path compiler/interp --path compiler/wasm --path vendor/tigr_pe
    --path vendor/tigr_bytesutil --path vendor/tigr_sha256 --path vendor/tigr_checksums
)
# Build the current standalone frontend and the unchanged legacy implementation.
timeout 120 "$tigr" build compiler/tests/x64_bootstrap_frontend.tg --target linux-x64 \
    --release --no-cache "${compiler_paths[@]}" -o "$scratch/frontend"
sed -n '1,$p' compiler/native/linux_bootstrap_elf.tg compiler/native/linux_bootstrap_runtime.tg compiler/native/linux_x64.tg \
    compiler/tests/x64_backend_driver.tg > "$scratch/backend.tg"
timeout 120 "$tigr" build "$scratch/backend.tg" --target linux-x64 \
    --release --no-cache "${compiler_paths[@]}" -o "$scratch/backend"
chmod +x "$scratch/frontend" "$scratch/backend"

emit_ir() {
    local ir=$1 output=$2
    printf '%s' "$ir" > "$output.ir"
    timeout 8 "$scratch/backend" "$output.ir" "$output"
    test -f "$output"
}

check_source() {
    local name=$1 source=$2 expected=$3 ir
    shift 3
    # Restoring a final newline also preserves CRLF in file-backed fixtures.
    printf '%s\n' "$source" > "$scratch/$name.tg"
    timeout 8 "$scratch/frontend" "$scratch/$name.tg" > "$scratch/$name.json"
    # The legacy display prints bools as words 0/1, dictionaries share the
    # collection length slot, and a maximal endpoint clamps to the string end.
    # Direct IR below bypasses these opcode translations.
    if ! ir=$(jq -er '
        select(.error == null) | .cranelift_ir.functions
        | select(length == 1) | .[0].blocks | select(length == 1)
        | .[0].instrs[]
        | if startswith("sconst ") then "sconst64 " + (.[7:] | @base64)
          elif . == "print_bool" then "call print 1"
          elif . == "dict_len" then "list_len"
          elif . == "str_slice_from" then ("iconst 9223372036854775807", "str_slice")
          else . end' "$scratch/$name.json"); then
        printf 'Frontend IR failed for %s; see %s\n' "$name" "$scratch/$name.json" >&2
        return 1
    fi
    emit_ir "$ir" "$scratch/$name"
    test -s "$scratch/$name"
    chmod +x "$scratch/$name"
    timeout 8 "$scratch/$name" "$@" > "$scratch/$name.out"
    diff -u <(printf '%s\n' "$expected") "$scratch/$name.out"
    printf '%s: %s\n' "$name" "$expected"
}

check_source constant 'print(42)' '42'
check_source locals $'x = 43\ny = x - 1\nprint(y)\n' '42'
check_source arithmetic 'print(-(6 * 7))' '-42'
check_source division $'print(7 // 2)\nprint(7 % 2)\nprint(not True)\n' $'3\n1\n0'
check_source branch $'value = -3\nif value >= 0:\n    print(99)\nelse:\n    print(42)\n' '42'
check_source loop $'i = 0\ntotal = 0\nwhile i < 7:\n    total += 6\n    i += 1\nprint(total)\n' '42'
check_source function $'def pack(left: int, right: int) -> int:\n    return left * 10 + right\nprint(1 + pack(4, 1))\n' '42'
check_source recursive $'def fact(n: int) -> int:\n    if n <= 1:\n        return 1\n    return n * fact(n - 1)\nprint(fact(5))\n' '120'
check_source string $'def identity(text: str) -> str:\n    return text\nmessage: str = identity("Việt🙂\\nTigr")\nprint(message)\nprint(len(message))\nprint("")\n' $'Việt🙂\nTigr\n10\n'
check_source dynamic_strings $'left: str = "Việt"\nright: str = "🙂"\ncombined: str = left + right\nprint(combined)\nprint(len(combined))\nif combined == "Việt🙂":\n    print(1)\nif combined != "Việt":\n    print(2)\nif combined < "Việt🙂Z":\n    print(3)\nif "" <= "":\n    print(4)\nif "é" > "z":\n    print(5)\nif "" + "x" >= "x":\n    print(6)\nif combined != "Việt🙂":\n    print(99)\nif "" > "x":\n    print(99)\n' $'Việt🙂\n5\n1\n2\n3\n4\n5\n6'
check_source string_spans $'text: str = "aé你🙂z"\nprint(text[1])\nprint(text[-2])\nprint(text[1:4])\nprint(text[-3:-1])\nprint(text[:2])\nprint(text[3:])\nprint(text[:])\nprint(text[4:1])\nprint("abc"[1:2])\nprint(len(text[-99:99]))\n' $'é\n🙂\né你🙂\n你🙂\naé\n🙂z\naé你🙂z\n\nb\n5'
heap_fixture=compiler/tests/test_native_heap.tg
timeout 8 "$tigr" run --path compiler "$heap_fixture" > "$scratch/lists.interpreted"
diff -u <(printf '%s\n' 65 289 4096 4096 3969 63 99) "$scratch/lists.interpreted"
check_source lists "$(<"$heap_fixture")" "$(<"$scratch/lists.interpreted")"
check_source argv "$(<compiler/tests/test_native_argv.tg)" $'3\nViệt 🙂\n' 'Việt 🙂' ''
check_source argv_repeated $'import sys\nargs: list[str] = sys.argv\nargs.append("done")\nprint(args[1][1:])\nprint(len(sys.argv))\nprint(sys.argv[-1])\n' $'🙂\n3\ndone' 'é🙂'
cat > "$scratch/dictionaries.tg" <<'TIGR'
table = {"é": "one", "ø": "two", "": "empty key"}
alias = table
empty = {}
key: str = ""
i = 0
while i < 17:
    key = key + "x"
    alias[key] = key
    i += 1
table["" + "ø"] = "updated"
print(len(table))
print(table["é"])
print(alias["ø"])
print(table[""])
print(table[key])
empty["first"] = "first value"
print(empty["first"])
TIGR
timeout 8 "$tigr" run --path compiler "$scratch/dictionaries.tg" > "$scratch/dictionaries.interpreted"
diff -u <(printf '%s\n' 20 one updated 'empty key' xxxxxxxxxxxxxxxxx 'first value') "$scratch/dictionaries.interpreted"
check_source dictionaries "$(<"$scratch/dictionaries.tg")" "$(<"$scratch/dictionaries.interpreted")"

class_ir=$'func_begin Counter.__init__ self start\nload start\nload self\nset_attr value\nnone\nreturn\nfunc_end Counter.__init__\nclass_def Counter value __init__\niconst 42\ncall Counter 1\nstore counter\nload counter\nget_attr value\ncall print 1\npop'
emit_ir "$class_ir" "$scratch/class_fields"
test -s "$scratch/class_fields"
chmod +x "$scratch/class_fields"
timeout 8 "$scratch/class_fields" > "$scratch/class_fields.out"
diff -u <(printf '42\n') "$scratch/class_fields.out"
printf 'single-field object constructor and access: 42\n'

pair_ir=$'func_begin Pair.__init__ self offset start\nload offset\nload self\nset_attr offset\nload start\nload self\nset_attr value\nnone\nreturn\nfunc_end Pair.__init__\nclass_def Pair offset,value __init__\niconst 20\niconst 22\ncall Pair 2\nstore pair\nload pair\nget_attr offset\ncall print 1\npop\nload pair\nget_attr value\ncall print 1\npop'
emit_ir "$pair_ir" "$scratch/class_fields_two"
test -s "$scratch/class_fields_two"
chmod +x "$scratch/class_fields_two"
timeout 8 "$scratch/class_fields_two" > "$scratch/class_fields_two.out"
diff -u <(printf '20\n22\n') "$scratch/class_fields_two.out"
printf 'two-field object constructor and access: 20, 22\n'

dict_words=$'sconst64 a2V5\niconst 42\nnew_dict 1\nstore map\nload map\nsconst64 a2V5\ndict_get\ncall print 1\npop\nload map\nsconst64 bWlzc2luZw==\ndict_get\ncall print 1\npop'
emit_ir "$dict_words" "$scratch/dict-words"
test -s "$scratch/dict-words"
chmod +x "$scratch/dict-words"
timeout 8 "$scratch/dict-words" > "$scratch/dict-words.out"
diff -u <(printf '42\n0\n') "$scratch/dict-words.out"
printf 'bootstrap dictionary integer and absent key: 42, 0\n'

emit_ir $'call later 0\ncall print 1\npop\nfunc_begin later\niconst 42\nreturn\nfunc_end later' "$scratch/forward"
test -s "$scratch/forward"
chmod +x "$scratch/forward"
timeout 8 "$scratch/forward" > "$scratch/forward.out"
diff -u <(printf '42\n') "$scratch/forward.out"
printf 'forward call: 42\n'

emit_ir $'bconst true\nbranch_true taken\niconst 99\ncall print 1\npop\nlabel taken\niconst 42\ncall print 1\npop' "$scratch/branch-true"
chmod +x "$scratch/branch-true"
timeout 8 "$scratch/branch-true" > "$scratch/branch-true.out"
diff -u <(printf '42\n') "$scratch/branch-true.out"
printf 'branch true: 42\n'

emit_ir $'iconst -9223372036854775808\ncall print 1\npop\niconst 9223372036854775807\ncall print 1\npop' "$scratch/signed"
chmod +x "$scratch/signed"
timeout 8 "$scratch/signed" > "$scratch/signed.out"
diff -u <(printf '%s\n' -9223372036854775808 9223372036854775807) "$scratch/signed.out"
printf 'signed limits: exact\n'

emit_ir $'iconst 9223372036854775807\niconst 1\niadd\npop' "$scratch/overflow"
chmod +x "$scratch/overflow"
status=0
timeout 8 "$scratch/overflow" || status=$?
test "$status" -eq 70
printf 'integer overflow: exit %s\n' "$status"

for index in 1 -2; do
    bounds_ir=$(printf 'sconst64 w6k=\niconst %s\nstr_index\nprint_str\npop' "$index")
    emit_ir "$bounds_ir" "$scratch/bounds"
    test -s "$scratch/bounds"
    chmod +x "$scratch/bounds"
    status=0
    timeout 8 "$scratch/bounds" > "$scratch/bounds.out" || status=$?
    test "$status" -eq 70
    test ! -s "$scratch/bounds.out"
done
printf 'out-of-range string index: exit 70\n'

for bounds_ir in $'list_new 0\nlist_pop\npop' \
    $'iconst 1\nlist_new 1\niconst -2\nlist_index\npop'; do
    emit_ir "$bounds_ir" "$scratch/list-bounds"
    test -s "$scratch/list-bounds"
    chmod +x "$scratch/list-bounds"
    status=0
    timeout 8 "$scratch/list-bounds" > "$scratch/list-bounds.out" || status=$?
    test "$status" -eq 70
    test ! -s "$scratch/list-bounds.out"
done
printf 'empty list pop and out-of-range list index: exit 70\n'

emit_ir $'iconst 1\niconst 0\nifloordiv\npop' "$scratch/div-zero"
test -s "$scratch/div-zero"
chmod +x "$scratch/div-zero"
status=0
timeout 8 "$scratch/div-zero" > "$scratch/div-zero.out" || status=$?
test "$status" -eq 70
test ! -s "$scratch/div-zero.out"
printf 'division by zero: exit 70\n'

for invalid in 'load absent' 'iconst 9223372036854775808' 'jump nowhere' \
    $'label duplicate\nlabel duplicate' \
    $'iconst 1\niconst 0\nbranch_false done\nlabel done' \
    $'jump done\niconst 1\nstore x\nlabel done\nload x\npop' \
    'call absent 0' \
    $'call needs_arg 0\npop\nfunc_begin needs_arg x\nload x\nreturn\nfunc_end needs_arg' \
    $'func_begin mismatched\nfunc_end other' \
    $'sconst64 YR==\npop' $'sconst64 /w==\npop' $'sconst64 wIA=\npop' \
    $'sconst64 7aCA\npop' $'sconst64 8J+Z\npop' 'str_index' 'str_slice' \
    $'iconst 1\nlist_new 2' 'list_new -1' $'sconst64 YQ==\nnew_dict 1' \
    'new_dict -1' 'dict_get' 'dict_set'; do
    emit_ir "$invalid" "$scratch/invalid"
    test ! -s "$scratch/invalid"
done
printf 'invalid IR: no image\n'
