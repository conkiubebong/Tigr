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
  if [[ -d "$scratch/__tgcache__" ]]; then
    # `run` on Windows x64 also keeps the native image there.
    rm -f -- "$scratch/__tgcache__/"*.mir "$scratch/__tgcache__/"*.img
    rmdir -- "$scratch/__tgcache__"
  fi
  rmdir -- "$scratch/Tigr-Graph" "$scratch"
}
trap cleanup EXIT
cd "$scratch"
mkdir Tigr-Graph

printf 'import sys\nprint(sys.argv[len(sys.argv) - 1])\n' > entry.tg
test "$("$compiler" run entry.tg operand.tg)" = operand.tg
test "$("$compiler" entry.tg operand.tg)" = operand.tg
test "$("$compiler" entry.tg -- -o)" = -o

"$compiler" graph entry.tg
test -s Tigr-Graph/nodes.bin
"$compiler" build entry.tg --release --no-cache -o "default$suffix"
test "$("./default$suffix" native)" = native
"$compiler" entry.tg --output "legacy$suffix" --no-cache
test "$("./legacy$suffix" legacy)" = legacy

echo "CLI entry dispatch: OK"
