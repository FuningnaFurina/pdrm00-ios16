#!/bin/bash
# root32 = root31 + Safari/WebKit software-render prefs (2 plists).
#   .GlobalPreferences.plist  adds WebKit2GPUProcessForDOMRendering=false, WebKitDebugAcceleratedDrawingEnabled=false (keeps locale keys)
#   com.apple.mobilesafari.plist  same two keys for the MobileSafari container
# Source root31 stays untouched; result also copied to D:\hackios-images\ios16-root32.img.
# Usage: putroot32-vm.sh [SRC] [DST-in-WSL] [DST-on-D]
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/mnt/d/hackios-images/ios16-root31.img}
DST=${2:-/root/work/ios16/root32.img}
OUT=${3:-/mnt/d/hackios-images/ios16-root32.img}
GLOBAL=$REPO/tools/wsl/root32-prefs/.GlobalPreferences.plist
APP=$REPO/tools/wsl/root32-prefs/com.apple.mobilesafari.plist
GUEST=$REPO/tools/wsl
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "check inputs"
ls -l "$SRC" "$GLOBAL" "$APP"
echo "global $(stat -c %s "$GLOBAL") md5=$(md5sum "$GLOBAL" | cut -d' ' -f1)"
echo "app    $(stat -c %s "$APP") md5=$(md5sum "$APP" | cut -d' ' -f1)"
[ "$(md5sum "$GLOBAL" | cut -d' ' -f1)" = "a967b14ac9da5da35c67acfb69f9883d" ] || { echo "!! global md5 mismatch"; exit 1; }
[ "$(md5sum "$APP" | cut -d' ' -f1)" = "d6ba95d881352b5a02722cac848c38ce" ] || { echo "!! app md5 mismatch"; exit 1; }

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"
df -h /root/work /mnt/d | cat

step "initramfs"
rm -rf "$W/irdir-root32"; mkdir -p "$W/irdir-root32"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root32/bin/busybox"
for a in sh mount umount chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown stat find rm truncate cp cat; do ln -sf busybox "$W/irdir-root32/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root32/modules/"
cp "$GUEST/hfsvm-putroot32.sh" "$W/irdir-root32/init"
chmod +x "$W/irdir-root32/init"
(cd "$W/irdir-root32" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root32.gz")
ls -lh "$W/initrd-root32.gz"

step "qemu"
timeout 900 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root32.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$GLOBAL",format=raw,if=virtio,readonly=on \
	-drive file="$APP",format=raw,if=virtio,readonly=on \
	2>&1 | tail -60 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" "$OUT"
sync
md5sum "$DST" "$OUT"
ls -l "$OUT"
echo "== PUTROOT32 DONE"
