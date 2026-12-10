#!/usr/bin/env bash
# Run from the Tigr repository with a built Tigr CLI and jq available.
# The stage-1 executable emits IR using Tigr code. The Rust bootstrap CLI
# still turns that IR into the test executables.
set -eu

tigr=${1:?usage: bash compiler/tests/check_native_ir.sh /path/to/tigr}
scratch=$(mktemp -d)
printf 'Bootstrap artifacts: %s\n' "$scratch"

timeout 120 "$tigr" dev self-host-compile compiler/pipeline/pipeline_v2.tg -o "$scratch/stage1"
chmod +x "$scratch/stage1"
compiler="$scratch/stage1"

check() {
    local name=$1 source=$2 expected=$3 instruction=$4
    timeout 8 "$compiler" "$source" > "$scratch/$name.json"
    jq -e --arg instruction "$instruction" '
        select(.error == null)
        | .cranelift_ir
        | select(any(.functions[].blocks[].instrs[]; . == $instruction))
    ' "$scratch/$name.json" > "$scratch/$name.ir"
    "$tigr" dev self-host-compile --ir "$scratch/$name.ir" -o "$scratch/$name"
    chmod +x "$scratch/$name"
    timeout 8 "$scratch/$name" > "$scratch/$name.out"
    diff -u <(printf '%s\n' "$expected") "$scratch/$name.out"
    printf '%s: %s\n' "$name" "$expected"
}

check constant42 'print(42)' '42' 'iconst 42'
check constant99 'print(99)' '99' 'iconst 99'
check assignment $'x = 40\nprint(x + 2)\n' '42' 'iadd'
check string 'print("Tigr")' 'Tigr' 'print_str'
check function $'def twice(n: int) -> int:\n    return n + n\nprint(twice(21))\n' '42' 'func_begin twice n'
check floor_division 'print(85 // 2)' '42' 'ifloordiv'
check slice 'print("abc"[0:2])' 'ab' 'str_slice'
check method $'class Counter:\n    base: int\n    def __init__(self, base: int) -> None:\n        self.base = base\n    def update(self, left: int, right: int) -> int:\n        self.base += left - right\n        return self.base\ncounter = Counter(40)\nprint(counter.update(3, 1))\n' '42' 'method_call update 2'
check dict_parameter $'def show(doc: dict) -> None:\n    text: str = doc["kind"]\n    print(text)\ndata = {"kind": "Tigr"}\nshow(data)\n' 'Tigr' 'dict_get'

# Exercise serialization under the same limit used for native self-source tests.
line_count=3000
source=$(awk -v lines="$line_count" 'BEGIN {for (i = 0; i < lines; i++) print "print(42)"}')
(
    ulimit -v 524288
    timeout 15 "$scratch/stage1" "$source" > "$scratch/stress.json"
)
jq -e --argjson lines "$line_count" '
    .cranelift_ir.functions[0].blocks[0].instrs as $code
    | .error == null and ($code | length) == 3 * $lines
      and all(range(0; $lines); (. * 3) as $i |
          $code[$i:$i + 3] == ["iconst 42", "call print 1", "pop"])
' "$scratch/stress.json" > /dev/null
printf 'large IR: %s instructions\n' "$((line_count * 3))"

if [[ ${TIGR_CHECK_SECOND_GENERATION:-0} == 1 ]]; then
    compiler_source=$(<compiler/pipeline/pipeline_v2.tg)
    (ulimit -v 524288; timeout 35 "$compiler" "$compiler_source") > "$scratch/self.json"
    jq -e 'select(.error == null) | .cranelift_ir' "$scratch/self.json" > "$scratch/self.ir"
    "$tigr" dev self-host-compile --ir "$scratch/self.ir" -o "$scratch/stage2"
    compiler="$scratch/stage2"
    chmod +x "$compiler"
    check stage2_constant42 'print(42)' '42' 'iconst 42'
    check stage2_constant99 'print(99)' '99' 'iconst 99'
    (ulimit -v 524288; timeout 35 "$compiler" "$compiler_source") > "$scratch/stage2-self.json"
    cmp "$scratch/self.json" "$scratch/stage2-self.json"
    printf 'two generations emit identical self-source IR\n'
fi
