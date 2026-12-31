#!/bin/sh
# init for root31: root30 + /usr/local/lib/libsweet-bt.dylib (vdb) + /fw/aw8697_haptic.bin (vdc).
# /dev/vdb = research/bt/libsweet-bt.dylib (70384 bytes); /dev/vdc = research/fw-pdrm00/haptic/aw8697_haptic.bin (5765 bytes).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
echo "== hfsvm putroot31 init"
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
echo "== before: /usr/local: $(ls -ld /hfs/usr/local 2>&1) | fw: $(ls /hfs/fw | wc -l) files"
mkdir -p /hfs/usr/local/lib /hfs/fw
head -c 70384 /dev/vdb > /hfs/usr/local/lib/libsweet-bt.dylib && echo "== wrote dylib" || echo "!! dylib write failed"
head -c 5765 /dev/vdc > /hfs/fw/aw8697_haptic.bin && echo "== wrote haptic fw" || echo "!! fw write failed"
chmod 755 /hfs/usr/local /hfs/usr/local/lib
chmod 644 /hfs/usr/local/lib/libsweet-bt.dylib /hfs/fw/aw8697_haptic.bin
chown 0:0 /hfs/usr/local /hfs/usr/local/lib /hfs/usr/local/lib/libsweet-bt.dylib /hfs/fw/aw8697_haptic.bin 2>/dev/null
echo "== after:"
ls -l /hfs/usr/local/lib/libsweet-bt.dylib /hfs/fw/aw8697_haptic.bin
md5sum /hfs/usr/local/lib/libsweet-bt.dylib /hfs/fw/aw8697_haptic.bin
echo "== want dylib 3d312b6decbabb01017ec35bb1a39087, haptic 875ca9b8f9923c9a317b4df53e44ddaf"
echo "== untouched key binaries (want BlueTool aef4ae9257d270466bdec11b719ff1ff, bluetoothd 72616c96969fa8fba5c6ee7767f6ac92):"
md5sum /hfs/usr/sbin/BlueTool /hfs/usr/sbin/bluetoothd 2>/dev/null
echo "== fw count now: $(ls /hfs/fw | wc -l)"
sync
umount /hfs && echo "== unmounted"
echo "== PUTROOT31 GUEST DONE"
poweroff -f
