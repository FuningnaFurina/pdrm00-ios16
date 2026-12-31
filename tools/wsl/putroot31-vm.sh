#!/bin/bash
# root31 = root30 + /usr/local/lib/libsweet-bt.dylib (BT W2 injection) + /fw/aw8697_haptic.bin (haptic H2/H3).
# No other change. Source root30 stays untouched; result also copied to D:\hackios-images\ios16-root31.img.
# Usage: putroot31-vm.sh [SRC] [DST-in-WSL] [DST-on-D]
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/mnt/d/hackios-images/ios16-root30.img}
DST=${2:-/root/work/ios16/root31.img}
OUT=${3:-/mnt/d/hackios-images/ios16-root31.img}
DY=$REPO/research/bt/libsweet-bt.dylib
FW=$REPO/research/fw-pdrm00/haptic/aw8697_haptic.bin
GUEST=$REPO/tools/wsl
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "check inputs"
ls -l "$SRC" "$DY" "$FW"
echo "dylib $(stat -c %s "$DY") md5=$(md5sum "$DY" | cut -d' ' -f1)"
echo "fw    $(stat -c %s "$FW") md5=$(md5sum "$FW" | cut -d' ' -f1)"

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"
df -h /root/work /mnt/d | cat

step "initramfs"
rm -rf "$W/irdir-root31"; mkdir -p "$W/irdir-root31"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root31/bin/busybox"
for a in sh mount umount chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown stat find rm truncate cp; do ln -sf busybox "$W/irdir-root31/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root31/modules/"
cp "$GUEST/hfsvm-putroot31.sh" "$W/irdir-root31/init"
chmod +x "$W/irdir-root31/init"
(cd "$W/irdir-root31" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root31.gz")
ls -lh "$W/initrd-root31.gz"

step "qemu"
timeout 900 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root31.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$DY",format=raw,if=virtio,readonly=on \
	-drive file="$FW",format=raw,if=virtio,readonly=on \
	2>&1 | tail -50 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" "$OUT"
sync
md5sum "$DST" "$OUT"
ls -l "$OUT"
echo "== PUTROOT31 DONE"
