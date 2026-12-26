#!/bin/sh
# init for root24: mount the root23-based HFS+ image rw and extract the hal24 overlay
# (new libvmhook.dylib with RCSavedRecordingsModel standardURLForRecordingWithCreationDate:
# precreate hook).  rectest/rectest_ent/launchd/TCC/containers untouched.
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot24 init"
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
ls -l /hfs/usr/lib/libvmhook.dylib /hfs/Applications/VoiceMemos.app/VoiceMemos
md5sum /hfs/usr/lib/libvmhook.dylib /hfs/Applications/VoiceMemos.app/VoiceMemos
echo "== Recordings dirs:"
ls -ld /hfs/private/var/mobile/Library/Recordings 2>&1
sync
umount /hfs && echo "== unmounted"
poweroff -f
