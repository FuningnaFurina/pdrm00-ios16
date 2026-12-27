#!/bin/sh
# init for root29: root25-based image WITHOUT the com.hakios.rectest launchd job.
# The job (ProgramArguments ['/usr/bin/rectest_ent','90','150','avw']) ran every boot
# at 150 s and looped ~90 attempts, each activating a PlayAndRecord AVAudioSession and
# recording 1 s: this interrupted VoiceMemos recordings (it stopped after 1 s..105 s).
# Changes: replace /System/Library/xpc/launchd.plist with launchd-clean.plist (no rectest
# job), remove /System/Library/LaunchDaemons/com.hakios.rectest.plist and the
# /usr/bin/rectest /usr/bin/rectest_ent test binaries. libvmhook.dylib stays (VoiceMemos needs it).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot29 init"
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
# /proc is not mounted in this tiny initramfs; the clean plist is 795221 bytes.
PLIST_SIZE=795221
echo "== plist size $PLIST_SIZE"
T=/hfs/System/Library/xpc/launchd.plist
echo "== before: $(ls -l $T)"
# /dev/vdb is rounded up to a 512-byte sector: take exactly PLIST_SIZE bytes
# (busybox truncate failed here; head -c gives the exact byte count).
head -c "$PLIST_SIZE" /dev/vdb > "$T" && echo "== wrote clean plist ($PLIST_SIZE bytes)" || echo "!! head failed"
chmod 644 "$T"
chown 0:0 "$T" 2>/dev/null
echo "== verify md5: $(md5sum "$T")"
rm -f /hfs/System/Library/LaunchDaemons/com.hakios.rectest.plist && echo "== removed job plist"
rm -f /hfs/usr/bin/rectest /hfs/usr/bin/rectest_ent && echo "== removed rectest binaries"
echo "== after: $(ls -l $T)"
echo "== LaunchDaemons hakios:"; ls -l /hfs/System/Library/LaunchDaemons/ 2>&1 | grep -i hakios || echo "   (none)"
ls -l /hfs/usr/bin/rectest /hfs/usr/bin/rectest_ent 2>&1
ls -l /hfs/usr/lib/libvmhook.dylib /hfs/Applications/VoiceMemos.app/VoiceMemos 2>&1
md5sum /hfs/usr/lib/libvmhook.dylib /hfs/Applications/VoiceMemos.app/VoiceMemos
sync
umount /hfs && echo "== unmounted"
poweroff -f
