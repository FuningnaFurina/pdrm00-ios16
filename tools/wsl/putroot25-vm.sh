#!/bin/bash
# root25 = root24 + hal25 (rectest/rectest_ent/libvmhook.dylib):
#   * vmhook stdURL precreate hook removed (it made AVAssetWriter fail -12412/-11823)
#   * rectest avw probe now builds the writer input with the Float32 PCM
#     processingFormat's formatDescription as sourceFormatHint (like RCAssetWriter)
# containers / voicememod patched binary / launchd / TCC already in root24.
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/root/work/ios16/root24.img}
DST=${2:-/root/work/ios16/root25.img}
TAR=/root/work/overlay25.tar
GUEST=$REPO/tools/wsl
HAL=$REPO/research/artifacts/hal/out
S=/root/work/root25stage
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"

step "stage overlay (rectest, rectest_ent, libvmhook.dylib)"
rm -rf "$S"
mkdir -p "$S/usr/lib" "$S/usr/bin"
cp "$HAL/libvmhook.dylib" "$S/usr/lib/libvmhook.dylib"
cp "$HAL/rectest" "$S/usr/bin/rectest"
cp "$HAL/rectest_ent" "$S/usr/bin/rectest_ent"
chmod 755 "$S/usr/lib/libvmhook.dylib" "$S/usr/bin/rectest" "$S/usr/bin/rectest_ent"
md5sum "$S/usr/lib/libvmhook.dylib" "$S/usr/bin/rectest" "$S/usr/bin/rectest_ent"
ls -l "$S/usr/lib" "$S/usr/bin"
(cd "$S" && tar --owner=0 --group=0 --numeric-owner -cf "$TAR" usr/lib/libvmhook.dylib usr/bin/rectest usr/bin/rectest_ent)
tar -tvf "$TAR"

step "initramfs"
rm -rf "$W/irdir-root25"; mkdir -p "$W/irdir-root25"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root25/bin/busybox"
for a in sh mount umount tar chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown; do ln -sf busybox "$W/irdir-root25/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root25/modules/"
cp "$GUEST/hfsvm-putroot25.sh" "$W/irdir-root25/init"
chmod +x "$W/irdir-root25/init"
(cd "$W/irdir-root25" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root25.gz")
ls -lh "$W/initrd-root25.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root25.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$TAR",format=raw,if=virtio,readonly=on \
	2>&1 | tail -40 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" /mnt/d/hackios-images/ios16-root25.img
sync
md5sum "$DST" /mnt/d/hackios-images/ios16-root25.img
ls -l /mnt/d/hackios-images/ios16-root25.img
echo "== PUTROOT25 DONE"
