#!/bin/sh
# read-only inspect: base64 dump of one SystemGroup container metadata plist
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm inspect-tpl init"
for m in virtio_blk hfsplus nls_utf8; do
	[ -f /modules/$m.ko ] && { insmod /modules/$m.ko && echo "insmod $m: ok" || echo "insmod $m: FAILED"; }
done
sleep 1
mkdir -p /hfs
if ! mount -t hfsplus -o ro,force /dev/vda /hfs; then
	echo "!! HFS+ mount failed"
	poweroff -f
fi
P=/hfs/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.lsd.iconscache/.com.apple.mobile_container_manager.metadata.plist
echo "== TPL $1"
echo "== B64 START"
base64 "$P" 2>&1
echo "== B64 END"
P2=/hfs/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.installcoordinationd/.com.apple.mobile_container_manager.metadata.plist
echo "== B64B START"
base64 "$P2" 2>&1
echo "== B64B END"
poweroff -f
