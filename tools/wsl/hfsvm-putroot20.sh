#!/bin/sh
# init for root20: replace /usr/lib/libvmhook.dylib on the root19-based HFS+ image.
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot20 init"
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
md5sum /hfs/usr/lib/libvmhook.dylib /hfs/Applications/VoiceMemos.app/VoiceMemos /hfs/usr/bin/rectest /hfs/usr/bin/rectest_ent
ls -l /hfs/usr/lib/libvmhook.dylib /hfs/Applications/VoiceMemos.app/VoiceMemos
echo "== containers: Data $(ls /hfs/private/var/mobile/Containers/Data/Application 2>/dev/null | wc -l) AppGroup $(ls /hfs/private/var/mobile/Containers/Shared/AppGroup 2>/dev/null | wc -l)"
sync
umount /hfs && echo "== unmounted"
poweroff -f