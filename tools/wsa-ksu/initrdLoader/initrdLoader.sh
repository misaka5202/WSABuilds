#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
if [[ $# -lt 1 ]]; then
    printf 'Usage: %s INITRD_IMG_OR_WSA_DIR [MODULE...]\n' "$0" >&2
    exit 2
fi
original=$1
shift
modules=("$@")
if [[ ${#modules[@]} -eq 0 ]]; then
    modules=("$here/kernel.ko")
fi
for module in "${modules[@]}"; do
    [[ -f $module ]] || { printf 'Missing module: %s\n' "$module" >&2; exit 1; }
done
export PATH="$HOME/clang+llvm-12.0.1-x86_64-linux-gnu-ubuntu-/bin:$PATH"
for tool in clang ld.lld python3 readelf mktemp; do
    command -v "$tool" >/dev/null || { printf 'Missing tool: %s\n' "$tool" >&2; exit 1; }
done
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
clang --target=x86_64-linux-gnu -fuse-ld=lld -std=c11 -Os \
    -Wall -Wextra -Werror -ffreestanding -fno-builtin -fno-stack-protector \
    -fno-pic -fno-pie -fno-unwind-tables -fno-asynchronous-unwind-tables \
    -nostdlib -static -Wl,--build-id=none,-z,noexecstack,-e,_start \
    "$here/wsa-ksu-init.c" -o "$tmp/init"
readelf -h "$tmp/init"
guard_status=0
"$tmp/init" >"$tmp/guard.log" 2>&1 || guard_status=$?
if [[ $guard_status != 64 ]] || [[ $(cat "$tmp/guard.log") != 'wsa_ksu_init: PID 1 only; no module loaded' ]]; then
    printf 'FAIL: loader PID guard returned %s\n' "$guard_status" >&2
    cat "$tmp/guard.log" >&2
    exit 1
fi
printf 'PASS: non-PID-1 loader guard; no module loaded during this check.\n'
python3 "$here/initrdLoader.py" "$original" "$tmp/init" \
    "$here/initrd-wsa-ksu.img" "${modules[@]}"
printf '\nPrepared only. No WSA installation or active files changed.\n'
