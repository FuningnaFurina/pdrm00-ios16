#!/bin/bash
# run read-only post-first-boot inspect VM on an HFS+ userdata image: run-postinspect.sh [IMAGE] [OUT]
set -e
W=/root/work/hfsvm
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
IMG=${1:-/mnt/d/hackios-images/post-root25.img}
OUT=${2:-/root/work/ios16/postinspect.txt}
if [ ! -f "$IMG" ]; then echo "IMAGE NOT FOUND: $IMG"; exit 1; fi
cp "$REPO/tools/wsl/hfsvm-inspect-post.sh" "$W/irdir-inspect/init"
chmod +x "$W/irdir-inspect/init"
(cd "$W/irdir-inspect" && find . | cpio -o -H newc --quiet | gzip -1 > "$W/initrd-inspect.gz")
timeout 900 qemu-system-x86_64 -nographic -no-reboot -m 2048 -smp 2 -accel tcg,thread=multi \
	-kernel "$W/vmlinuz" -initrd "$W/initrd-inspect.gz" \
	-append "console=ttyS0 loglevel=4 panic=1" \
	-drive file="$IMG",format=raw,if=virtio,readonly=on \
	2>&1 | sed -n '/== hfsvm inspect-post/,$p' | tee "$OUT"
