#!/bin/bash
# root20 = root19 with only /usr/lib/libvmhook.dylib replaced (hal run from commit dce34cff:
# no AVAudioSession sharedInstance in ctor + SIGABRT/SEGV backtrace handler with dladdr names).
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/root/work/ios16/root19.img}
DST=${2:-/root/work/ios16/root20.img}
TAR=/root/work/overlay20.tar
GUEST=$REPO/tools/wsl
HAL=$REPO/research/artifacts/hal/out
S=/root/work/root20stage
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
chown 0:0 "$S/usr/lib/libvmhook.dylib"
md5sum "$S/usr/lib/libvmhook.dylib" "$HAL/libvmhook.dylib"
ls -l "$S/usr/lib/libvmhook.dylib"
(cd "$S" && tar --numeric-owner -cf "$TAR" usr/lib/libvmhook.dylib)
tar -tvf "$TAR"

step "initramfs"
rm -rf "$W/irdir-root20"; mkdir -p "$W/irdir-root20"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root20/bin/busybox"
for a in sh mount umount tar chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown stat; do ln -sf busybox "$W/irdir-root20/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root20/modules/"
cp "$GUEST/hfsvm-putroot20.sh" "$W/irdir-root20/init"
chmod +x "$W/irdir-root20/init"
(cd "$W/irdir-root20" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root20.gz")
ls -lh "$W/initrd-root20.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root20.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$TAR",format=raw,if=virtio,readonly=on \
	2>&1 | tail -40 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" /mnt/d/hackios-images/ios16-root20.img
sync
md5sum "$DST" /mnt/d/hackios-images/ios16-root20.img
ls -l /mnt/d/hackios-images/ios16-root20.img
echo "== PUTROOT20 DONE"