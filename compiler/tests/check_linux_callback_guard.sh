#!/usr/bin/env bash
set -euo pipefail
native=$(realpath -- "${1:?provide the native Tigr guard fixture}")
source_root=$(cd "$(dirname "$0")" && pwd)
output=$(dirname "$native")
cc -Wall -Wextra -Werror -shared -fPIC -O2 \
  "$source_root/linux_callback_guard_driver.c" -o "$output/libcallback_guard.so"
ulimit -c 0
LD_LIBRARY_PATH="$output${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" timeout 20s "$native"
