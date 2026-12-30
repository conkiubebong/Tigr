#!/usr/bin/env bash
set -euo pipefail

compiler=$1
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) compiler=$(cygpath -u "$compiler"); suffix=.exe ;;
  *) suffix= ;;
esac
compiler=$(cd "$(dirname "$compiler")" && pwd)/$(basename "$compiler")
scratch=$(mktemp -d)
origin=$PWD
cleanup() {
  cd "$origin"
  rm -f -- "$scratch/entry.tg" "$scratch/default$suffix" "$scratch/legacy$suffix" \
    "$scratch/Tigr-Graph/"{nodes.bin,edges.bin,strings.bin,graph.md}
  rm -f -- "$scratch/lam_viec" "$scratch/lam_viec.tg" "$scratch/run" "$scratch/main.tg" "$scratch/a.b/task name.tg"
  if [[ -d "$scratch/a.b/__tgcache__" ]]; then
    rm -f -- "$scratch/a.b/__tgcache__/"*.mir "$scratch/a.b/__tgcache__/"*.img
    rmdir -- "$scratch/a.b/__tgcache__"
  fi
  rmdir -- "$scratch/a.b"
  if [[ -d "$scratch/__tgcache__" ]]; then
    # `run` on Windows x64 also keeps the native image there.
    rm -f -- "$scratch/__tgcache__/"*.mir "$scratch/__tgcache__/"*.img
    rmdir -- "$scratch/__tgcache__"
  fi
  rmdir -- "$scratch/Tigr-Graph" "$scratch"
}
trap cleanup EXIT
cd "$scratch"
mkdir Tigr-Graph a.b

printf 'import sys\nprint(sys.argv[len(sys.argv) - 1])\n' > entry.tg
test "$("$compiler" run entry.tg operand.tg)" = operand.tg
test "$("$compiler" entry.tg operand.tg)" = operand.tg
test "$("$compiler" entry.tg -- -o)" = -o
cp entry.tg lam_viec.tg
cp entry.tg main.tg
cp entry.tg 'a.b/task name.tg'
printf 'print("reserved")\n' > run
for command in direct explicit; do
  prefix=()
  if [[ "$command" == explicit ]]; then prefix=(run); fi
  test "$("$compiler" "${prefix[@]}" main fallback)" = fallback
  test "$("$compiler" "${prefix[@]}" lam_viec operand.tg)" = operand.tg
  test "$("$compiler" "${prefix[@]}" 'a.b/task name' 'two words')" = 'two words'
done
printf 'print("exact")\n' > lam_viec
test "$("$compiler" lam_viec)" = exact
test "$("$compiler" run lam_viec)" = exact
test "$("$compiler" lam_viec.tg explicit)" = explicit
rm -- lam_viec.tg
test "$("$compiler" lam_viec)" = exact
test "$("$compiler" run lam_viec)" = exact
test "$("$compiler" run ./run)" = reserved

"$compiler" graph entry.tg
test -s Tigr-Graph/nodes.bin
"$compiler" build entry.tg --release --no-cache -o "default$suffix"
test "$("./default$suffix" native)" = native
"$compiler" entry.tg --output "legacy$suffix" --no-cache
test "$("./legacy$suffix" legacy)" = legacy

if [[ "$(uname -s)" == Linux ]]; then
  "$compiler" bootstrap.tg entry.tg --output legacy --no-cache
  test "$("./legacy" second)" = second
fi

echo "CLI entry dispatch: OK"
