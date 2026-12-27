#!/bin/sh
# read-only inspect init: SystemGroup container structures/ownership on an HFS+ root image
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm inspect-sg init"
for m in virtio_blk hfsplus nls_utf8; do
	[ -f /modules/$m.ko ] && { insmod /modules/$m.ko && echo "insmod $m: ok" || echo "insmod $m: FAILED"; }
done
sleep 1
mkdir -p /hfs
if ! mount -t hfsplus -o ro,force /dev/vda /hfs; then
	echo "!! HFS+ mount failed"
	poweroff -f
fi
SG=/hfs/private/var/containers/Shared/SystemGroup
echo "== SystemGroup stat:"
stat -c '%s %u:%g %A %n' $SG $SG/systemgroup.* 2>&1
echo "== SystemGroup tree (depth<=4):"
find $SG/systemgroup.* -maxdepth 4 -exec stat -c '%s %u:%g %A %n' {} + 2>&1 | head -150
echo "== one UUID container tree:"
find $SG/8FA32CB5-9E1F-4E65-8107-706A1F163DE5 -maxdepth 4 -exec stat -c '%s %u:%g %A %n' {} + 2>&1 | head -60
echo "== metadata plists in systemgroup.*:"
for f in $SG/systemgroup.*/.com.apple.mobile_container_manager.metadata.plist; do echo "-- $f"; strings "$f" 2>/dev/null | head -14; done
echo "== Data container sample tree:"
DC=/hfs/private/var/mobile/Containers/Data/Application
for d in $(ls $DC | head -2); do echo "-- $d"; stat -c '%s %u:%g %A %n' $DC/$d $DC/$d/Documents $DC/$d/Library $DC/$d/.com.apple.mobile_container_manager.metadata.plist 2>&1; done
echo "== INSPECT-SG DONE"
poweroff -f
