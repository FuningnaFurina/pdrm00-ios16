#!/bin/bash
# root5 = root4-vm + console-logging HAL + /usr/bin/rectest + com.hakios.rectest launchd job.
# Works on a WSL-side copy so the Windows source image stays untouched.
# Usage: putroot5-vm.sh [SRC_IMAGE] [DST_IMAGE]
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-$REPO/port/pdrm00/ios16-root4-vm.img}
DST=${2:-/root/work/ios16/root5.img}
TAR=/root/work/root5.tar
GUEST=$REPO/tools/wsl
HAL=$REPO/research/artifacts/hal/out
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "copy image"
if [ -f "$DST" ]; then echo "exists: $DST"; else cp --reflink=auto "$SRC" "$DST"; fi
ls -l "$DST"

step "plist and stage files"
python3 "$GUEST/mk-rectest-plist.py" /root/work/ios16/launchd-new.plist /root/work/ios16/launchd-root5.plist
rm -rf /root/work/root5stage
mkdir -p /root/work/root5stage/System/Library/xpc \
         /root/work/root5stage/System/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver \
         /root/work/root5stage/usr/bin
cp /root/work/ios16/launchd-root5.plist /root/work/root5stage/System/Library/xpc/launchd.plist
cp "$HAL/HakiosAudio.driver/HakiosAudio" /root/work/root5stage/System/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio
cp "$HAL/rectest" /root/work/root5stage/usr/bin/rectest
cp "$HAL/rectest_ent" /root/work/root5stage/usr/bin/rectest_ent
chmod 644 /root/work/root5stage/System/Library/xpc/launchd.plist
chmod 755 /root/work/root5stage/System/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio \
           /root/work/root5stage/usr/bin/rectest \
           /root/work/root5stage/usr/bin/rectest_ent
(cd /root/work/root5stage && tar --owner=0 --group=0 --numeric-owner -cf "$TAR" System usr)
ls -l "$TAR"
tar -tvf "$TAR"

step "initramfs"
rm -rf "$W/irdir-root5"; mkdir -p "$W/irdir-root5"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root5/bin/busybox"
for a in sh mount umount tar chmod mv mkdir ls grep head sleep sync poweroff md5sum cut; do ln -sf busybox "$W/irdir-root5/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root5/modules/"
cp "$GUEST/hfsvm-putroot5.sh" "$W/irdir-root5/init"
chmod +x "$W/irdir-root5/init"
(cd "$W/irdir-root5" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root5.gz")
ls -lh "$W/initrd-root5.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root5.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$TAR",format=raw,if=virtio,readonly=on \
	2>&1 | tail -60 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true
