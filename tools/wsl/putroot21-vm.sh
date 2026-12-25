#!/bin/bash
# root21 = root20 with /usr/lib/libvmhook.dylib replaced (hal run from commit d6a343e3:
# ent/exception/container diagnostics) and VoiceMemos re-patched from the ORIGINAL stage
# binary with the signature page hashes refreshed (patch_vm.py now rehashes the CodeDirectory
# pages 0 and 2 so the ad-hoc signature + entitlements stay valid).
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/root/work/ios16/root20.img}
DST=${2:-/root/work/ios16/root21.img}
TAR=/root/work/overlay21.tar
GUEST=$REPO/tools/wsl
HAL=$REPO/research/artifacts/hal/out
ORIG=/root/work/ios16/stage/private/var/staged_system_apps/VoiceMemos.app/VoiceMemos
PATCHED=/root/work/ios16/vm-patched21
S=/root/work/root21stage
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "re-patch VoiceMemos from original with fresh signature page hashes"
python3 "$GUEST/patch_vm.py" "$ORIG" "$PATCHED" /usr/lib/libvmhook.dylib
md5sum "$ORIG" "$PATCHED" /root/work/ios16/vm-patched19

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"

step "stage overlay (libvmhook.dylib + re-patched VoiceMemos)"
rm -rf "$S"
mkdir -p "$S/usr/lib" "$S/Applications/VoiceMemos.app"
cp "$HAL/libvmhook.dylib" "$S/usr/lib/libvmhook.dylib"
chmod 755 "$S/usr/lib/libvmhook.dylib"
chown 0:0 "$S/usr/lib/libvmhook.dylib"
cp "$PATCHED" "$S/Applications/VoiceMemos.app/VoiceMemos"
chmod 775 "$S/Applications/VoiceMemos.app/VoiceMemos"
chown 0:80 "$S/Applications/VoiceMemos.app/VoiceMemos"
md5sum "$S/usr/lib/libvmhook.dylib" "$S/Applications/VoiceMemos.app/VoiceMemos"
ls -l "$S/usr/lib/libvmhook.dylib" "$S/Applications/VoiceMemos.app/VoiceMemos"
(cd "$S" && tar --numeric-owner -cf "$TAR" usr/lib/libvmhook.dylib Applications/VoiceMemos.app/VoiceMemos)
tar -tvf "$TAR"

step "initramfs"
rm -rf "$W/irdir-root21"; mkdir -p "$W/irdir-root21"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root21/bin/busybox"
for a in sh mount umount tar chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown stat; do ln -sf busybox "$W/irdir-root21/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root21/modules/"
cp "$GUEST/hfsvm-putroot21.sh" "$W/irdir-root21/init"
chmod +x "$W/irdir-root21/init"
(cd "$W/irdir-root21" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root21.gz")
ls -lh "$W/initrd-root21.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root21.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$TAR",format=raw,if=virtio,readonly=on \
	2>&1 | tail -40 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" /mnt/d/hackios-images/ios16-root21.img
sync
md5sum "$DST" /mnt/d/hackios-images/ios16-root21.img
ls -l /mnt/d/hackios-images/ios16-root21.img
echo "== PUTROOT21 DONE"
