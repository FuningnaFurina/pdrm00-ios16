#!/bin/bash
# root29 = root25 clean (no com.hakios.rectest launchd job): root25 + launchd-clean.plist
# (launchd-root23.plist minus /System/Library/LaunchDaemons/com.hakios.rectest.plist),
# remove /System/Library/LaunchDaemons/com.hakios.rectest.plist, /usr/bin/rectest, /usr/bin/rectest_ent.
# Why: the rectest_ent avw job ran every boot at ~150 s and looped recordForDuration tests,
# interrupting VoiceMemos recording (user: stops by itself after 1 s..95 s).
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/root/work/ios16/root25.img}
DST=${2:-/root/work/ios16/root29.img}
PLIST=/root/work/ios16/launchd-clean.plist
GUEST=$REPO/tools/wsl
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"

PLIST_SIZE=$(stat -c %s "$PLIST")
echo "clean plist: $PLIST_SIZE bytes md5=$(md5sum "$PLIST" | cut -d' ' -f1)"

step "initramfs"
rm -rf "$W/irdir-root29"; mkdir -p "$W/irdir-root29"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root29/bin/busybox"
for a in sh mount umount chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown stat find rm truncate cp; do ln -sf busybox "$W/irdir-root29/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root29/modules/"
cp "$GUEST/hfsvm-putroot29.sh" "$W/irdir-root29/init"
chmod +x "$W/irdir-root29/init"
(cd "$W/irdir-root29" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root29.gz")
ls -lh "$W/initrd-root29.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root29.gz" \
	-append "console=ttyS0 loglevel=4 panic=1 plistsize=$PLIST_SIZE" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$PLIST",format=raw,if=virtio,readonly=on \
	2>&1 | tail -45 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" /mnt/d/hackios-images/ios16-root29.img
sync
md5sum "$DST" /mnt/d/hackios-images/ios16-root29.img
ls -l /mnt/d/hackios-images/ios16-root29.img
echo "== PUTROOT29 DONE"
