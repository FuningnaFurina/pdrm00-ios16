#!/bin/bash
# root18 = root17 + VoiceMemos hook (LC_LOAD_DYLIB @executable_path/libvmhook.dylib,
# dylib built by the hal workflow) + Library/Recordings dirs in the VoiceMemos
# Data/AppGroup containers and /private/var/mobile/Library.
set -euo pipefail
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
SRC=${1:-/root/work/ios16/root17.img}
DST=${2:-/root/work/ios16/root18.img}
TAR=/root/work/overlay18.tar
GUEST=$REPO/tools/wsl
HAL=$REPO/research/artifacts/hal/out
VMSRC=/root/work/ios16/stage/private/var/staged_system_apps/VoiceMemos.app/VoiceMemos
VMPATCHED=/root/work/ios16/vm-patched
DATA=77BFAD89-6C78-4531-9250-57494D9A9C49
GROUP=01C9595C-00E3-4E99-A810-82FAA1F8C998
S=/root/work/root18stage
step() { echo; echo "=== $* ($(date +%T)) ==="; }

step "copy image"
rm -f "$DST"
cp --reflink=auto "$SRC" "$DST"
ls -l "$DST"

step "patch VoiceMemos binary"
python3 "$GUEST/patch_vm.py" "$VMSRC" "$VMPATCHED"
md5sum "$VMSRC" "$VMPATCHED"

step "stage overlay"
rm -rf "$S" /root/work/root18stage-old
mkdir -p "$S/usr/bin" "$S/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver" \
  "$S/Applications/VoiceMemos.app" \
  "$S/private/var/staged_system_apps/VoiceMemos.app" \
  "$S/private/var/mobile/Library/Recordings" \
  "$S/private/var/mobile/Containers/Data/Application/$DATA/Library/Recordings" \
  "$S/private/var/mobile/Containers/Shared/AppGroup/$GROUP/Library/Recordings"
cp "$HAL/rectest" "$S/usr/bin/rectest"
cp "$HAL/rectest_ent" "$S/usr/bin/rectest_ent"
cp "$HAL/HakiosAudio.driver/HakiosAudio" "$S/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio"
cp "$HAL/HakiosAudio.driver/Info.plist" "$S/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/Info.plist"
cp "$HAL/libvmhook.dylib" "$S/Applications/VoiceMemos.app/libvmhook.dylib"
cp "$VMPATCHED" "$S/Applications/VoiceMemos.app/VoiceMemos"
cp "$HAL/libvmhook.dylib" "$S/private/var/staged_system_apps/VoiceMemos.app/libvmhook.dylib"
cp "$VMPATCHED" "$S/private/var/staged_system_apps/VoiceMemos.app/VoiceMemos"

chmod 755 "$S/usr/bin/rectest" "$S/usr/bin/rectest_ent"
chmod 755 "$S/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio"
chmod 644 "$S/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/Info.plist"
chmod 775 "$S/Applications/VoiceMemos.app/VoiceMemos" "$S/private/var/staged_system_apps/VoiceMemos.app/VoiceMemos"
chmod 644 "$S/Applications/VoiceMemos.app/libvmhook.dylib" "$S/private/var/staged_system_apps/VoiceMemos.app/libvmhook.dylib"
chown 0:0 "$S/usr/bin/rectest" "$S/usr/bin/rectest_ent" "$S/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio" "$S/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/Info.plist"
chown 0:80 "$S/Applications/VoiceMemos.app/VoiceMemos" "$S/Applications/VoiceMemos.app/libvmhook.dylib" "$S/private/var/staged_system_apps/VoiceMemos.app/VoiceMemos" "$S/private/var/staged_system_apps/VoiceMemos.app/libvmhook.dylib"
chown 501:501 "$S/private/var/mobile/Library/Recordings" \
  "$S/private/var/mobile/Containers/Data/Application/$DATA/Library/Recordings" \
  "$S/private/var/mobile/Containers/Shared/AppGroup/$GROUP/Library/Recordings"
chmod 755 "$S/private/var/mobile/Library/Recordings" \
  "$S/private/var/mobile/Containers/Data/Application/$DATA/Library/Recordings" \
  "$S/private/var/mobile/Containers/Shared/AppGroup/$GROUP/Library/Recordings"

(cd "$S" && tar --numeric-owner -cf "$TAR" \
  usr/bin/rectest usr/bin/rectest_ent \
  Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio \
  Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/Info.plist \
  Applications/VoiceMemos.app/VoiceMemos \
  Applications/VoiceMemos.app/libvmhook.dylib \
  private/var/staged_system_apps/VoiceMemos.app/VoiceMemos \
  private/var/staged_system_apps/VoiceMemos.app/libvmhook.dylib \
  private/var/mobile/Library/Recordings \
  "private/var/mobile/Containers/Data/Application/$DATA/Library/Recordings" \
  "private/var/mobile/Containers/Shared/AppGroup/$GROUP/Library/Recordings")
tar -tvf "$TAR"

step "initramfs"
rm -rf "$W/irdir-root18"; mkdir -p "$W/irdir-root18"/{bin,modules,lib/x86_64-linux-gnu,lib64,usr/bin,sbin}
cp /bin/busybox "$W/irdir-root18/bin/busybox"
for a in sh mount umount tar chmod mv mkdir ls grep head sleep sync poweroff md5sum cut chown; do ln -sf busybox "$W/irdir-root18/bin/$a"; done
cp "$W/modules"/*.ko "$W/irdir-root18/modules/"
cp "$GUEST/hfsvm-putroot18.sh" "$W/irdir-root18/init"
chmod +x "$W/irdir-root18/init"
(cd "$W/irdir-root18" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-root18.gz")
ls -lh "$W/initrd-root18.gz"

step "qemu"
timeout 600 qemu-system-x86_64 \
	-nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-root18.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$DST",format=raw,if=virtio,cache=writeback \
	-drive file="$TAR",format=raw,if=virtio,readonly=on \
	2>&1 | tail -40 || echo "!! qemu exit $?"

step "fsck"
fsck.hfsplus -f -y "$DST" | tail -3 || true
fsck.hfsplus -f -n "$DST" | tail -3 || true

step "copy to D"
cp "$DST" /mnt/d/hackios-images/ios16-root18.img
sync
md5sum "$DST" /mnt/d/hackios-images/ios16-root18.img
ls -l /mnt/d/hackios-images/ios16-root18.img
echo "== PUTROOT18 DONE"
