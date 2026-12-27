#!/bin/bash
# root27 = root25 + pre-created SystemGroup container systemgroup.com.apple.mobilegestaltcache
# Slow-boot experiment: root25/root26 (and post-boot dump) have NO such container and
# lsd blocks ~13.6 min in libMobileGestalt (MGCache rebuild) during MI registration.
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/root/work/ios16/root25.img}
DST=${2:-/root/work/ios16/root27.img}
GUEST=$REPO/tools/wsl
TAR=/root/work/overlay27.tar
S=/root/work/root27stage
MGREL=private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"

step "stage overlay"
rm -rf "$S"
mkdir -p "$S/$MGREL/Library/Caches"
chown 0:0 "$S/$MGREL"
chmod 755 "$S/$MGREL"
python3 - "$S/$MGREL/.com.apple.mobile_container_manager.metadata.plist" <<'EOF'
import plistlib, sys, uuid
d = {
    'MCMMetadataIdentifier': 'systemgroup.com.apple.mobilegestaltcache',
    'MCMMetadataInfo': {'com.apple.MobileInstallation.ContentProtectionClass': -1},
    'MCMMetadataVersion': 6,
    'MCMMetadataContentClass': 13,
    'MCMMetadataUUID': str(uuid.uuid4()).upper(),
    'MCMMetadataSchemaVersion': 1,
    'MCMMetadataActiveDPClass': -1,
}
with open(sys.argv[1], 'wb') as f:
    plistlib.dump(d, f, fmt=plistlib.FMT_BINARY, sort_keys=True)
EOF
chown 0:0 "$S/$MGREL/.com.apple.mobile_container_manager.metadata.plist"
chmod 644 "$S/$MGREL/.com.apple.mobile_container_manager.metadata.plist"
chown -R 501:501 "$S/$MGREL/Library"
chmod 755 "$S/$MGREL/Library" "$S/$MGREL/Library/Caches"
find "$S" -exec stat -c '%u:%g %A %n' {} +
(cd "$S" && tar --numeric-owner -cf "$TAR" private)
tar -tvf "$TAR"

step "initramfs"
rm -rf "$W/irdir-root27"; mkdir -p "$W/irdir-root27"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root27/bin/busybox"
for a in sh mount umount tar chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown stat find; do ln -sf busybox "$W/irdir-root27/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root27/modules/"
cp "$GUEST/hfsvm-putroot27.sh" "$W/irdir-root27/init"
chmod +x "$W/irdir-root27/init"
(cd "$W/irdir-root27" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root27.gz")
ls -lh "$W/initrd-root27.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root27.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$TAR",format=raw,if=virtio,readonly=on \
	2>&1 | tail -40 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" /mnt/d/hackios-images/ios16-root27.img
sync
md5sum "$DST" /mnt/d/hackios-images/ios16-root27.img
ls -l /mnt/d/hackios-images/ios16-root27.img
echo "== PUTROOT27 DONE"
