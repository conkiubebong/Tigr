#!/bin/bash
# Preserve the Intel-specific acceptance command.
set -euo pipefail
exec /bin/bash "$(dirname "$0")/check_macos_native.sh" --intel "$@"
