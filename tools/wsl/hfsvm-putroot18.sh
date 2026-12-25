#!/bin/sh
# init for root18: mount the root17-based HFS+ image rw and extract the overlay:
# patched VoiceMemos (+ libvmhook.dylib), hal run binaries, Recordings dirs.
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot18 init"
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
md5sum /hfs/Applications/VoiceMemos.app/VoiceMemos /hfs/Applications/VoiceMemos.app/libvmhook.dylib /hfs/private/var/staged_system_apps/VoiceMemos.app/VoiceMemos /hfs/usr/bin/rectest /hfs/usr/bin/rectest_ent /hfs/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio
ls -ld /hfs/private/var/mobile/Library/Recordings \
  /hfs/private/var/mobile/Containers/Data/Application/77BFAD89-6C78-4531-9250-57494D9A9C49/Library/Recordings \
  /hfs/private/var/mobile/Containers/Shared/AppGroup/01C9595C-00E3-4E99-A810-82FAA1F8C998/Library/Recordings
ls -l /hfs/Applications/VoiceMemos.app/VoiceMemos /hfs/Applications/VoiceMemos.app/libvmhook.dylib
echo "== containers: Data $(ls /hfs/private/var/mobile/Containers/Data/Application 2>/dev/null | wc -l) AppGroup $(ls /hfs/private/var/mobile/Containers/Shared/AppGroup 2>/dev/null | wc -l)"
sync
umount /hfs && echo "== unmounted"
poweroff -f
