#!/bin/bash
# root22 = root21 + hal22 rectest/rectest_ent (avw probe: AVAudioFile/AVAssetWriter/AAC AVAudioRecorder as root
# and as mobile 501, exact VoiceMemos settings).  launchd job args: /usr/bin/rectest_ent 90 150 avw.
# HAL, libvmhook, VoiceMemos binary, containers and TCC.db are already right in root21 and are not touched.
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/root/work/ios16/root21.img}
DST=${2:-/root/work/ios16/root22.img}
TAR=/root/work/overlay22.tar
GUEST=$REPO/tools/wsl
HAL=$REPO/research/artifacts/hal/out
S=/root/work/root22stage
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"

step "stage overlay (rectest, rectest_ent, launchd plist with avw args)"
rm -rf "$S"
mkdir -p "$S/usr/bin" "$S/System/Library/xpc" "$S/System/Library/LaunchDaemons"
python3 "$GUEST/mk-rectest-plist.py" /root/work/ios16/launchd-new.plist /root/work/ios16/launchd-root22.plist \
  "$S/System/Library/LaunchDaemons/com.hakios.rectest.plist" /usr/bin/rectest_ent avw
cp /root/work/ios16/launchd-root22.plist "$S/System/Library/xpc/launchd.plist"
cp "$HAL/rectest" "$S/usr/bin/rectest"
cp "$HAL/rectest_ent" "$S/usr/bin/rectest_ent"
chmod 644 "$S/System/Library/xpc/launchd.plist" "$S/System/Library/LaunchDaemons/com.hakios.rectest.plist"
chmod 755 "$S/usr/bin/rectest" "$S/usr/bin/rectest_ent"
md5sum "$S/usr/bin/rectest" "$S/usr/bin/rectest_ent" "$S/System/Library/xpc/launchd.plist" "$S/System/Library/LaunchDaemons/com.hakios.rectest.plist"
ls -l "$S/usr/bin" "$S/System/Library/LaunchDaemons"
python3 - <<'EOF'
import plistlib
p = plistlib.load(open('/root/work/ios16/launchd-root22.plist','rb'))
j = p['LaunchDaemons']['/System/Library/LaunchDaemons/com.hakios.rectest.plist']
print('DB job:', j)
EOF
(cd "$S" && tar --owner=0 --group=0 --numeric-owner -cf "$TAR" usr/bin/rectest usr/bin/rectest_ent System)
tar -tvf "$TAR"

step "initramfs"
rm -rf "$W/irdir-root22"; mkdir -p "$W/irdir-root22"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root22/bin/busybox"
for a in sh mount umount tar chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown; do ln -sf busybox "$W/irdir-root22/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root22/modules/"
cp "$GUEST/hfsvm-putroot22.sh" "$W/irdir-root22/init"
chmod +x "$W/irdir-root22/init"
(cd "$W/irdir-root22" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root22.gz")
ls -lh "$W/initrd-root22.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root22.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$TAR",format=raw,if=virtio,readonly=on \
	2>&1 | tail -60 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" /mnt/d/hackios-images/ios16-root22.img
sync
md5sum "$DST" /mnt/d/hackios-images/ios16-root22.img
ls -l /mnt/d/hackios-images/ios16-root22.img
echo "== PUTROOT22 DONE"
