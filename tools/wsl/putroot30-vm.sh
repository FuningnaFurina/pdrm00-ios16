#!/bin/bash
# root30 = root29 + wifid launchd enable (remove _LimitLoadToDeviceTree from the launchd DB
# job and the on-disk com.apple.wifid.plist). No other change; root29 = root25 clean.
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/root/work/ios16/root29.img}
DST=${2:-/root/work/ios16/root30.img}
PLIST=/root/work/ios16/launchd-wifi.plist
WPLIST=/root/work/ios16/wifid-wifi.plist
GUEST=$REPO/tools/wsl
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"

DB_SIZE=$(stat -c %s "$PLIST")
WP_SIZE=$(stat -c %s "$WPLIST")
echo "db $DB_SIZE bytes md5=$(md5sum "$PLIST" | cut -d' ' -f1); wifid $WP_SIZE bytes md5=$(md5sum "$WPLIST" | cut -d' ' -f1)"

step "initramfs"
rm -rf "$W/irdir-root30"; mkdir -p "$W/irdir-root30"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root30/bin/busybox"
for a in sh mount umount chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown stat find rm truncate cp; do ln -sf busybox "$W/irdir-root30/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root30/modules/"
cp "$GUEST/hfsvm-putroot30.sh" "$W/irdir-root30/init"
chmod +x "$W/irdir-root30/init"
(cd "$W/irdir-root30" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root30.gz")
ls -lh "$W/initrd-root30.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root30.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$PLIST",format=raw,if=virtio,readonly=on \
	-drive file="$WPLIST",format=raw,if=virtio,readonly=on \
	2>&1 | tail -45 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" /mnt/d/hackios-images/ios16-root30.img
sync
md5sum "$DST" /mnt/d/hackios-images/ios16-root30.img
ls -l /mnt/d/hackios-images/ios16-root30.img
echo "== PUTROOT30 DONE"
