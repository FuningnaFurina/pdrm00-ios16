#!/bin/sh
# init for root32 (Safari software-render prefs): root31 + two plists.
# /dev/vda = image (rw); /dev/vdb = .GlobalPreferences.plist (187 B, md5 a967b14ac9da5da35c67acfb69f9883d);
# /dev/vdc = com.apple.mobilesafari.plist (124 B, md5 d6ba95d881352b5a02722cac848c38ce).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot32 init"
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
G=/hfs/private/var/mobile/Library/Preferences/.GlobalPreferences.plist
APPBASE=/hfs/private/var/mobile/Containers/Data/Application/8B65267E-B075-4139-A213-2BB2FBA32070/Library/Preferences
A=$APPBASE/com.apple.mobilesafari.plist
echo "== before:"
ls -l "$G" 2>&1
ls -ld "$APPBASE" 2>&1
echo "== old GlobalPreferences:"
cat "$G" 2>&1 | head -c 400; echo
mkdir -p "$APPBASE"
head -c 187 /dev/vdb > "$G" && echo "== wrote .GlobalPreferences.plist" || echo "!! global write failed"
head -c 124 /dev/vdc > "$A" && echo "== wrote com.apple.mobilesafari.plist" || echo "!! app write failed"
chmod 644 "$G" "$A" 2>/dev/null
chown 501:501 "$G" "$A" "$APPBASE" 2>/dev/null
sync
echo "== after:"
ls -l "$G" "$A" 2>&1
md5sum "$G" "$A" 2>&1
echo "== want: global a967b14ac9da5da35c67acfb69f9883d (187 B); app d6ba95d881352b5a02722cac848c38ce (124 B)"
echo "== untouched key files (want BlueTool aef4ae9257d270466bdec11b719ff1ff, bluetoothd 72616c96969fa8fba5c6ee7767f6ac92):"
md5sum /hfs/usr/sbin/BlueTool /hfs/usr/sbin/bluetoothd /hfs/usr/local/lib/libsweet-bt.dylib /hfs/fw/aw8697_haptic.bin 2>/dev/null
echo "== fw count now: $(ls /hfs/fw | wc -l)"
umount /hfs && echo "== unmounted"
echo "== PUTROOT32 GUEST DONE"
poweroff -f
