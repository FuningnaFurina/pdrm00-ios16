#!/bin/sh
# read-only inspect init (v1): post-first-boot HFS+ userdata dump (LaunchServices/lsd state after a real boot)
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm inspect-post init"
for m in virtio_blk hfsplus nls_utf8; do
	[ -f /modules/$m.ko ] && { insmod /modules/$m.ko && echo "insmod $m: ok" || echo "insmod $m: FAILED"; }
done
sleep 1
mkdir -p /hfs
if ! mount -t hfsplus -o ro,force /dev/vda /hfs; then
	echo "!! HFS+ mount failed"
	poweroff -f
fi
echo "== date: $(date)"
echo "== /private/var/db/lsd tree:"
find /hfs/private/var/db/lsd -exec stat -c '%y %s %u:%g %A %n' {} + 2>&1 | head -80
echo "== lsd / LaunchServices files under /private/var:"
find /hfs/private/var -iname '*launchservices*' -o -iname '*.csstore' 2>/dev/null | head -40
echo "== lsd prefs:"
ls -la /hfs/private/var/mobile/Library/Preferences/com.apple.lsd* 2>&1
for f in /hfs/private/var/mobile/Library/Preferences/com.apple.lsd*.plist; do echo "-- $f"; strings "$f" 2>/dev/null | head -20; done
echo "== mobile/Library/Caches lsd entries:"
ls -la /hfs/private/var/mobile/Library/Caches 2>&1 | grep -i -E 'lsd|launch|com.apple' | head -30
echo "== systemgroup lsd.iconscache:"
find /hfs/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.lsd.iconscache -exec stat -c '%y %s %u:%g %A %n' {} + 2>&1 | head -30
echo "== installd logs (post-boot):"
ls -la /hfs/private/var/installd/Library/Logs/MobileInstallation/ 2>&1
echo "-- tail of mobile_installation.log.0:"
tail -80 /hfs/private/var/installd/Library/Logs/MobileInstallation/mobile_installation.log.0 2>&1
echo "== installd LastBuildInfo:"
strings /hfs/private/var/installd/Library/MobileInstallation/LastBuildInfo.plist 2>/dev/null | head -20
echo "== /private/var/log:"
ls -la /hfs/private/var/log 2>&1 | head -30
echo "== /private/var/db/diagnostics top:"
ls -la /hfs/private/var/db/diagnostics 2>&1 | head -20
echo "== /private/var/mobile/Library/Logs top:"
ls -la /hfs/private/var/mobile/Library/Logs 2>&1 | head -20
echo "== /private/var/root/Library/Logs top:"
ls -la /hfs/private/var/root/Library/Logs 2>&1 | head -20
echo "== /private/var/mobile/Library/Recordings:"
ls -la /hfs/private/var/mobile/Library/Recordings 2>&1 | head -20
echo "== INSPECT-POST DONE"
poweroff -f
