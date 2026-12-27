#!/bin/sh
# init for root27: root25-based image + pre-created SystemGroup container
# systemgroup.com.apple.mobilegestaltcache (slow-boot experiment for libMobileGestalt cache path).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot27 init"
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
MG=/hfs/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache
stat -c '%s %u:%g %A %n' "$MG" "$MG/.com.apple.mobile_container_manager.metadata.plist" "$MG/Library" "$MG/Library/Caches" 2>&1
ls -la "$MG" "$MG/Library" 2>&1
md5sum /hfs/usr/lib/libvmhook.dylib /hfs/Applications/VoiceMemos.app/VoiceMemos
sync
umount /hfs && echo "== unmounted"
poweroff -f
