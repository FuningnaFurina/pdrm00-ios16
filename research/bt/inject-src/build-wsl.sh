#!/bin/bash
# Build libsweet-bt.dylib on Linux/WSL without the iOS SDK.
#
#   clang 18 (target arm64-apple-ios16.0, -nostdinc + bundled compat/ headers)
#   -> ld64.lld-18 (Mach-O link, dynamic lookup, embedded ad-hoc signature)
#
# Usage: ./build-wsl.sh [output.dylib]
# The produced dylib is meant to be installed at /usr/local/lib/libsweet-bt.dylib.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:-"$HERE/../../dist/libsweet-bt.dylib"}
OBJ_DIR=$(mktemp -d "${TMPDIR:-/tmp}/sweet-bt-build.XXXXXX")
trap 'rm -rf "$OBJ_DIR"' EXIT
mkdir -p "$(dirname "$OUT")"

CC=${CC:-clang}
LD=${LD:-/usr/bin/ld64.lld-18}
RES=$("$CC" -print-resource-dir)

echo "[*] cc: $($CC --version | head -1)"
echo "[*] ld: $LD"
"$LD" --version 2>&1 | head -1 || true

CFLAGS=(
    --target=arm64-apple-ios16.0
    -nostdinc
    -isystem "$RES/include"
    -I "$HERE/compat"
    -O2 -fPIC -fblocks
    -Wall -Wextra -Werror
    -fno-ident
)
"$CC" "${CFLAGS[@]}" -c "$HERE/sweet_bt_inject.c" -o "$OBJ_DIR/sweet_bt_inject.o"

# -undefined dynamic_lookup: libSystem, libxpc, CoreFoundation and IOKit are
# already loaded by bluetoothd / BlueTool; the linker records no fixed library
# ordinals (this is the SDK-less counterpart of Apollo's -framework flags).
# -adhoc_codesign embeds LC_CODE_SIGNATURE (equivalent of `codesign -s - -f`).
"$LD" -dylib -arch arm64 \
    -platform_version ios 16.0 16.0 \
    -install_name /usr/local/lib/libsweet-bt.dylib \
    -undefined dynamic_lookup \
    -adhoc_codesign \
    -o "$OUT" "$OBJ_DIR/sweet_bt_inject.o"

# Root30: read-only data, dyld only needs read access (plan 3.3: 0644).
chmod 0644 "$OUT"
echo "[+] built $OUT ($(stat -c %s "$OUT") bytes)"
shasum -a 256 "$OUT"
echo "[i] lld generates a random LC_UUID on every link: a rebuild changes this hash."
echo "[i] Ship/install the artifact whose sha256 is recorded in README.md, or record the new one."
