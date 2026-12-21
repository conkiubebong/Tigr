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
reported_version=$("$home/daomai" --version)
printf '%s\n' "$reported_version" | grep -Fx "DaoMai $version"
if [ -n "${SOURCE_COMMIT:-}" ]; then
    printf '%s\n' "$reported_version" | grep -Fx "Build commit: $SOURCE_COMMIT"
    printf '%s\n' "$reported_version" | grep -Fx 'Build source: clean'
fi
"$home/daomai" target list >/dev/null
printf 'items: list[int] = [2, 3, 5]\ntext: str = "Đạo Mai 😀"\nencoded: list[u8] = text.encode_utf8z()\nassert encoded.decode_utf8() == text\nprint("smoke", sum(items))\n' > app.tg
out=$("$home/daomai" run app.tg)
echo "run: $out"
if [ "$out" != "smoke 10" ]; then
    echo "SMOKE-ERROR: interpreter output mismatch: [$out]" >&2
    exit 2
fi
echo 'build: started'
build_status=0
"$home/daomai" build app.tg --emit-mir app.mir -o app >app.build.stdout 2>app.build.stderr || build_status=$?
cat app.build.stdout app.build.stderr
echo "build exit: $build_status"
if [ "$build_status" != 0 ]; then
    od -An -tx1 app.build.stdout app.build.stderr >&2
    exit "$build_status"
fi
echo 'native: started'
native_status=0
./app >app.native.stdout 2>app.native.stderr || native_status=$?
out=$(cat app.native.stdout)
cat app.native.stderr >&2
echo "built: $out"
echo "native exit: $native_status"
if [ "$native_status" != 0 ]; then
    od -An -tx1 app.native.stdout app.native.stderr >&2
    exit "$native_status"
fi
if [ "$out" != "smoke 10" ]; then
    echo "SMOKE-ERROR: native output mismatch: [$out]" >&2
    exit 2
fi
# A PATH invocation has no executable directory in argv[0]. Runtime discovery
# must still use the loader-resolved image, including for an unrelated project.
PATH="$home:$PATH" daomai build app.tg --no-cache -o app-path >app.path.stdout 2>app.path.stderr
out=$(./app-path)
test "$out" = 'smoke 10'
echo 'path build: smoke 10'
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
