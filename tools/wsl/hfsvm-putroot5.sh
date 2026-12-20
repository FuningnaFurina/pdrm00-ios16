#!/bin/sh
# init for the "add rectest + console-logging HAL + launchd job to the HFS+ root image" VM.
# Answers to an unchanged image: refuses to write anything if launchd.plist is not the expected file.
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot5 init"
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
P=/hfs/System/Library/xpc/launchd.plist
H=/hfs/System/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio
B=/hfs/usr/bin/rectest
E=/hfs/usr/bin/rectest_ent
echo "== before: $(ls -l $P)"
echo "== before: $(ls -l $H) | $(md5sum $H)"
echo "== before: $(ls -l $B 2>&1)"
echo "== before: $(ls -l $E 2>&1)"
if [ "$(md5sum $P | cut -d' ' -f1)" != "2af26e82dfe3238c43629bd4332d051d" ]; then
	echo "!! launchd.plist is not the expected one; leaving the image untouched"
	umount /hfs
	poweroff -f
fi
tar -xf /dev/vdb -C /hfs && echo "== tar extracted" || echo "!! tar failed"
ls -l $P $B $E $H
echo "== after plist: $(md5sum $P)"
sync
umount /hfs && echo "== unmounted"
echo "== PUTROOT5 DONE"
poweroff -f
