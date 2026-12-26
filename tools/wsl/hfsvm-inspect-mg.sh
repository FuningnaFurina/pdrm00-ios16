#!/bin/sh
# read-only inspect init: MobileGestalt / LaunchServices cache state on a root image
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm inspect-mg init"
for m in virtio_blk hfsplus nls_utf8; do
	[ -f /modules/$m.ko ] && { insmod /modules/$m.ko && echo "insmod $m: ok" || echo "insmod $m: FAILED"; }
done
sleep 1
mkdir -p /hfs
if ! mount -t hfsplus -o ro,force /dev/vda /hfs; then
	echo "!! HFS+ mount failed"
	poweroff -f
fi
echo "== Shared/SystemGroup:"
ls -la /hfs/private/var/containers/Shared/SystemGroup 2>&1
echo "== mobilegestalt paths:"
find /hfs/private/var -iname '*mobilegestalt*' 2>/dev/null | head -20
ls -la /hfs/private/var/mobile/Library/Caches/ 2>&1 | head -30
echo "== gestalt cache detail:"
find /hfs/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache -exec stat -c '%s %u:%g %A %n' {} + 2>&1 | head -30
echo "== db/lsd:"
ls -la /hfs/private/var/db/lsd 2>&1 | head
echo "== var/db listing:"
ls /hfs/private/var/db 2>&1 | head -60
echo "== mobile/Library listing:"
ls /hfs/private/var/mobile/Library 2>&1 | head -60
echo "== INSPECT-MG DONE"
poweroff -f
