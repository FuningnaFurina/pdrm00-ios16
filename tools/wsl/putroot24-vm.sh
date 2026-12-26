#!/bin/bash
# root24 = root23 + hal24 libvmhook.dylib (RCSavedRecordingsModel standardURL precreate hook).
# rectest/rectest_ent/launchd/TCC/containers/VoiceMemos binary are already right in root23.
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/root/work/ios16/root23.img}
DST=${2:-/root/work/ios16/root24.img}
TAR=/root/work/overlay24.tar
GUEST=$REPO/tools/wsl
HAL=$REPO/research/artifacts/hal/out
S=/root/work/root24stage
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"

step "stage overlay (libvmhook.dylib only)"
rm -rf "$S"
mkdir -p "$S/usr/lib"
cp "$HAL/libvmhook.dylib" "$S/usr/lib/libvmhook.dylib"
chmod 755 "$S/usr/lib/libvmhook.dylib"
md5sum "$S/usr/lib/libvmhook.dylib"
ls -l "$S/usr/lib"
(cd "$S" && tar --owner=0 --group=0 --numeric-owner -cf "$TAR" usr/lib/libvmhook.dylib)
tar -tvf "$TAR"

step "initramfs"
rm -rf "$W/irdir-root24"; mkdir -p "$W/irdir-root24"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root24/bin/busybox"
for a in sh mount umount tar chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown; do ln -sf busybox "$W/irdir-root24/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root24/modules/"
cp "$GUEST/hfsvm-putroot24.sh" "$W/irdir-root24/init"
chmod +x "$W/irdir-root24/init"
(cd "$W/irdir-root24" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root24.gz")
ls -lh "$W/initrd-root24.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root24.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$TAR",format=raw,if=virtio,readonly=on \
	2>&1 | tail -40 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" /mnt/d/hackios-images/ios16-root24.img
sync
md5sum "$DST" /mnt/d/hackios-images/ios16-root24.img
ls -l /mnt/d/hackios-images/ios16-root24.img
echo "== PUTROOT24 DONE"
