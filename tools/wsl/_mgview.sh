#!/bin/bash
cd /root/work/ios16
for a in 0x13910 0x125a0 0xfaf8 0x1680 0x1c764 0x27084; do
  echo "=== $a"
  n=$(grep -n "^$a:" mg_full.txt | head -1 | cut -d: -f1)
  if [ -n "$n" ]; then sed -n "${n},$((n+70))p" mg_full.txt; else echo "(not in dump)"; fi
done
