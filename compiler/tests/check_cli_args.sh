#!/bin/sh
# Exercise actual source arguments on a POSIX compiler, including shorthand.
set -eu
compiler="$1"
fixture="$2"
work="$3"
mkdir -p "$work/Tigr-Graph"
cp "$fixture" "$work/app.tg"
cd "$work"
want=$(printf 'ARG first argument\nARG second.tg')
test "$("$compiler" run app.tg 'first argument' second.tg)" = "$want"
test "$("$compiler" app.tg 'first argument' second.tg)" = "$want"
"$compiler" build app.tg --no-cache -o app
test "$(./app 'first argument' second.tg)" = "$want"
"$compiler" graph app.tg
for name in nodes.bin edges.bin strings.bin graph.md; do
    test -s "Tigr-Graph/$name"
done
status=0
"$compiler" module app.tg >module.out 2>&1 || status=$?
test "$status" = 2
grep -F 'expected a version suffix' module.out
! grep -F 'ARG ' module.out
echo CLI-ARGS-OK
