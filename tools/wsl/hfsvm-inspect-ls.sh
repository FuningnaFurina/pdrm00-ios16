#!/bin/sh
# read-only inspect init: LaunchServices / lsd state of an HFS+ root image (v2)
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm inspect-ls2 init"
for m in virtio_blk hfsplus nls_utf8; do
	[ -f /modules/$m.ko ] && { insmod /modules/$m.ko && echo "insmod $m: ok" || echo "insmod $m: FAILED"; }
done
sleep 1
mkdir -p /hfs
if ! mount -t hfsplus -o ro,force /dev/vda /hfs; then
	echo "!! HFS+ mount failed"
	poweroff -f
fi
echo "== mobile/Library names:"
ls /hfs/private/var/mobile/Library 2>&1
echo "== mobile/Library/Application Support:"
ls -la "/hfs/private/var/mobile/Library/Application Support" 2>&1 | head -40
echo "== /private/var/db/lsd tree:"
ls -laR /hfs/private/var/db/lsd 2>&1 | head -60
echo "== lsd prefs:"
ls -la /hfs/private/var/mobile/Library/Preferences/com.apple.lsd* 2>&1
for f in /hfs/private/var/mobile/Library/Preferences/com.apple.lsd*.plist; do echo "-- $f"; strings "$f" 2>/dev/null | head -20; done
echo "== systemgroup listing:"
ls -la /hfs/private/var/containers/Shared/SystemGroup 2>&1
echo "== lsd.iconscache:"
ls -laR /hfs/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.lsd.iconscache 2>&1 | head -40
echo "== installd logs:"
ls -la /hfs/private/var/installd/Library/Logs/MobileInstallation/ 2>&1
echo "-- tail of mobile_installation.log.0:"
tail -60 /hfs/private/var/installd/Library/Logs/MobileInstallation/mobile_installation.log.0 2>&1
echo "== installd prefs:"
ls -la /hfs/private/var/installd/Library/Preferences 2>&1
strings /hfs/private/var/installd/Library/Preferences/com.apple.mobile.installation.plist 2>/dev/null | head -60
echo "== LastBuildInfo.plist strings:"
strings /hfs/private/var/installd/Library/MobileInstallation/LastBuildInfo.plist 2>/dev/null | head -20
echo "== find csstore / LaunchServices in /private/var/mobile and /private/var/db:"
find /hfs/private/var/mobile /hfs/private/var/db /hfs/private/var/installd /hfs/private/var/containers -iname '*.csstore' -o -iname '*launchservices*' 2>/dev/null | head -40
echo "== /private/var/containers/Shared/AppGroup top:"
ls /hfs/private/var/containers/Shared/AppGroup 2>&1 | head
echo "== /private/var/mobile/Containers/Data/Application count: $(ls /hfs/private/var/mobile/Containers/Data/Application 2>/dev/null | wc -l)"
echo "== /private/var/mobile/Containers/Shared/SystemGroup count: $(ls /hfs/private/var/containers/Shared/SystemGroup 2>/dev/null | wc -l)"
echo "== System/Library/Caches:"
ls -la /hfs/System/Library/Caches 2>&1 | head -30
echo "== INSPECT-LS2 DONE"
poweroff -f
