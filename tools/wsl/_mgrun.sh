#!/bin/bash
cd /root/work/ios16
for a in 0x276e8 0x270f8 0x1c770 0x16c8 0x13938 0x125d8 0xfb28; do
  echo "=== $a"
  n=$(grep -n "^$a:" mg_full.txt | head -1 | cut -d: -f1)
  if [ -n "$n" ]; then sed -n "$((n-14)),$((n+8))p" mg_full.txt; else echo "(not in dump)"; fi
done
echo "=== stubs"
python3 - <<'EOF'
import sys
sys.path.insert(0, "/root/work/ios16")
from dscmem import DSC
import capstone
d = DSC(); B = 0x19c555000
md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
for a in (0x537a8, 0x537b4, 0x537cc, 0x537d8, 0x537f0, 0x27430):
    code = d.read(B + a, 0x14)
    print(hex(a), [(i.mnemonic, i.op_str) for i in md.disasm(code, B + a)][:5])
EOF
