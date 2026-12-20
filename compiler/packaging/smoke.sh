#!/bin/sh
# Smoke-test a packaged POSIX compiler (Linux, macOS, Android).
# usage: smoke.sh PACKAGE_DIR VERSION      run from an empty writable directory
set -eu
home="$1"
version="$2"
smoke_rc=0
smoke_diag() {
    smoke_rc=$?
    if [ "$smoke_rc" -ne 0 ]; then
        echo "SMOKE-DIAGNOSTIC: rc=$smoke_rc" >&2
        uname -a >&2 || true
        echo "SMOKE-DIAGNOSTIC: home=$home version=$version" >&2
        ls -la "$home" >&2 || true
        "$home/daomai" --version >&2 || true
        file "$home/daomai" >&2 || true
    fi
    exit "$smoke_rc"
}
trap smoke_diag EXIT
"$home/daomai" --version | grep -F "$version"
"$home/daomai" target list >/dev/null
printf 'items: list[int] = [2, 3, 5]\nprint("smoke", sum(items))\n' > app.tg
out=$("$home/daomai" run --path "$home" app.tg)
echo "run: $out"
if [ "$out" != "smoke 10" ]; then
    echo "SMOKE-ERROR: interpreter output mismatch: [$out]" >&2
    exit 2
fi
"$home/daomai" build --path "$home" app.tg -o app >/dev/null
out=$(./app)
echo "built: $out"
if [ "$out" != "smoke 10" ]; then
    echo "SMOKE-ERROR: native output mismatch: [$out]" >&2
    exit 2
fi
# A renamed compiler must refuse to run.
cp "$home/daomai" "$home/renamed"
status=0
"$home/renamed" --version >/dev/null 2>&1 || status=$?
rm -f "$home/renamed"
echo "renamed exit: $status"
if [ "$status" != 2 ]; then
    echo "SMOKE-ERROR: renamed compiler exit mismatch: [$status]" >&2
    exit 2
fi
echo SMOKE-OK
trap - EXIT
