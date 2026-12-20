#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 4 && $# != 5 ]]; then
    echo "Usage: bash $0 {arm64-v8a|armeabi-v7a|x86_64} BIONIC_ROOT LOADER LIBRARY [EXPECTED_OUTPUT]" >&2
    exit 2
fi

abi=$1
expected_output=${5-'ANDROID-SHARED-DLOPEN OK sum_six=21 adjust=42'}
namespace=()
case "$abi" in
    arm64-v8a)
        runner=(qemu-aarch64)
        linker=linker64
        libdir=lib64
        ;;
    armeabi-v7a)
        # Recent 32-bit Bionic mutexes require process IDs below 65536.
        namespace=(unshare --user --map-current-user --pid --fork --kill-child --)
        runner=(qemu-arm -cpu max)
        linker=linker
        libdir=lib
        ;;
    x86_64)
        runner=(qemu-x86_64)
        linker=linker64
        libdir=lib64
        ;;
    *)
        echo "Unsupported Android ABI: $abi" >&2
        exit 2
        ;;
esac

root=$(realpath -e -- "$2")
loader=$(realpath -e -- "$3")
library=$(realpath -e -- "$4")
libdir="$root/system/$libdir"
for file in "$root/system/bin/$linker" "$libdir/libc.so" "$libdir/libdl.so" "$loader" "$library"; do
    if [[ ! -f "$file" ]]; then
        echo "Missing regular file: $file" >&2
        exit 2
    fi
done

if output=$("${namespace[@]}" timeout --foreground --kill-after=2s 15s \
    "${runner[@]}" -L "$root" -E "LD_LIBRARY_PATH=$libdir" "$loader" "$library" 2>&1); then
    printf '%s\n' "$output"
else
    status=$?
    printf '%s\n' "$output" >&2
    echo "Android Bionic probe under QEMU ($abi) exited with status $status" >&2
    exit "$status"
fi

if ! grep -Fxq -- "$expected_output" <<< "$output"; then
    echo "Android Bionic probe under QEMU ($abi) did not report success" >&2
    exit 1
fi
echo "ANDROID-SHARED-QEMU OK $abi"
