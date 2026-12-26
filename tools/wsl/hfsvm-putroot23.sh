#!/bin/sh
# init for root23: mount the root22-based HFS+ image rw and extract the hal23 overlay
# (new rectest/rectest_ent with avw precreate/writeFromBuffer probes, launchd job args ... avw).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot23 init"
for m in virtio_blk hfsplus nls_utf8; do
	[ -f /modules/$m.ko ] && { insmod /modules/$m.ko && echo "insmod $m: ok" || echo "insmod $m: FAILED"; }
done
sleep 1
mkdir -p /hfs
if ! mount -t hfsplus -o rw,force /dev/vda /hfs; then
	echo "!! HFS+ mount failed"
	poweroff -f
fi
echo "== mounted"
tar -xf /dev/vdb -C /hfs && echo "== tar extracted" || echo "!! tar failed"
ls -l /hfs/usr/bin/rectest /hfs/usr/bin/rectest_ent /hfs/System/Library/xpc/launchd.plist /hfs/System/Library/LaunchDaemons/com.hakios.rectest.plist
md5sum /hfs/usr/bin/rectest /hfs/usr/bin/rectest_ent /hfs/System/Library/xpc/launchd.plist /hfs/System/Library/LaunchDaemons/com.hakios.rectest.plist
echo "== Recordings dirs:"
ls -ld /hfs/private/var/mobile/Library/Recordings 2>&1
echo "== containers: Data $(ls /hfs/private/var/mobile/Containers/Data/Application 2>/dev/null | wc -l) AppGroup $(ls /hfs/private/var/mobile/Containers/Shared/AppGroup 2>/dev/null | wc -l)"
sync
umount /hfs && echo "== unmounted"
poweroff -f
