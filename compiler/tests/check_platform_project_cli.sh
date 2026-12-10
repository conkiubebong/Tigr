#!/bin/bash
# Verify the normal project build driver and execute its artifacts on the host.
set -euo pipefail

if [[ $# != 4 ]]; then
  echo 'usage: check_platform_project_cli.sh DRIVER TARGET SUFFIX SCRATCH' >&2
  exit 2
fi
driver=$1
target=$2
suffix=$3
work=$(mktemp -d "$4/tigr-project-cli.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

printf 'print(6 * 7)\n' >"$work/first.tg"
printf 'print(43)\n' >"$work/second.tg"
mkdir "$work/implicit" "$work/explicit"
"$driver" build "$work/first.tg" --release --target-dir "$work/implicit"
"$driver" build "$work/first.tg" --release --target "$target" --target-dir "$work/explicit"
artifact="first.$target$suffix"
test -x "$work/implicit/$artifact"
test -x "$work/explicit/$artifact"
cmp "$work/implicit/$artifact" "$work/explicit/$artifact"
[[ $("$work/explicit/$artifact") == 42 ]]

cat >"$work/tigr.toml" <<'TOML'
[package]
name = "native-project-probe"
version = "0.1.0"

[[bin]]
name = "first"
path = "first.tg"

[[bin]]
name = "second"
path = "second.tg"
TOML
"$driver" build --manifest-path "$work/tigr.toml" --all-targets --jobs 2 --release \
  --message-format json >"$work/build.log"
test "$(grep -c '"reason":"build-worker-started"' "$work/build.log")" = 2
test "$(grep -c '"reason":"build-worker-finished".*"exit_code":0' "$work/build.log")" = 2
test -f "$work/tigr.lock"
[[ $("$work/$artifact") == 42 ]]
[[ $("$work/second.$target$suffix") == 43 ]]
[[ $("$driver" run --manifest-path "$work/tigr.toml" --bin first --locked) == 42 ]]
printf 'PASS %s default target, explicit target, parallel project build and locked VM run\n' "$target"
