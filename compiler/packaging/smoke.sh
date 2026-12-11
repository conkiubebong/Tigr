#!/bin/sh
# Smoke-test a packaged POSIX compiler (Linux, macOS, Android).
# usage: smoke.sh PACKAGE_DIR VERSION      run from an empty writable directory
set -e
home="$1"
version="$2"
"$home/daomai" --version | grep -F "$version"
"$home/daomai" target list >/dev/null
printf 'items: list[int] = [2, 3, 5]\nprint("smoke", sum(items))\n' > app.tg
out=$("$home/daomai" run --path "$home" app.tg)
echo "run: $out"
[ "$out" = "smoke 10" ]
"$home/daomai" build app.tg --path "$home" -o app >/dev/null
out=$(./app)
echo "built: $out"
[ "$out" = "smoke 10" ]
# A renamed compiler must refuse to run.
cp "$home/daomai" "$home/renamed"
status=0
"$home/renamed" --version >/dev/null 2>&1 || status=$?
rm -f "$home/renamed"
echo "renamed exit: $status"
[ "$status" = 2 ]
echo SMOKE-OK
