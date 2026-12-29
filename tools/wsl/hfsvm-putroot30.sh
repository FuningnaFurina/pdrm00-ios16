#!/bin/sh
# init for root30: root29 + launchd DB/plist with wifid's _LimitLoadToDeviceTree removed,
# so com.apple.wifid (RunAtLoad, KeepAlive, MachServices com.apple.wifi-xpc ...) is loaded
# without a 'wlan'/'marconi-wifi' device-tree node. apollo does the same in userland/mkjobs.py.
# /dev/vdb = launchd-wifi.plist (795182 bytes), /dev/vdc = wifid-wifi.plist (500 bytes).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot30 init"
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
DB=/hfs/System/Library/xpc/launchd.plist
WP=/hfs/System/Library/LaunchDaemons/com.apple.wifid.plist
echo "== before: $(ls -l $DB) | $(ls -l $WP)"
head -c 795182 /dev/vdb > "$DB" && echo "== wrote launchd-wifi.plist (795182 bytes)" || echo "!! head DB failed"
head -c 500 /dev/vdc > "$WP" && echo "== wrote wifid-wifi.plist (500 bytes)" || echo "!! head WP failed"
chmod 644 "$DB" "$WP"
chown 0:0 "$DB" "$WP" 2>/dev/null
echo "== md5 DB: $(md5sum $DB)  (want 323ab11416de61d90b8c461070991c7a)"
echo "== md5 WP: $(md5sum $WP)  (want 9f8d9123a62093b827f15323906f95ee)"
echo "== after: $(ls -l $DB) | $(ls -l $WP)"
ls -l /hfs/usr/sbin/wifid /hfs/usr/lib/libvmhook.dylib /hfs/Applications/VoiceMemos.app/VoiceMemos 2>&1
sync
umount /hfs && echo "== unmounted"
poweroff -f
