import sys, bisect, re
sys.path.insert(0, '/root/work/ios16')
from dscmem import DSC
import capstone

imgs = []
for line in open('/root/work/ios16/images.txt'):
    p = line.split()
    if len(p) >= 3:
        imgs.append((int(p[0], 16), int(p[1], 16), p[2]))
imgs.sort()
starts = [a for a, b, p in imgs]

def img_of(va):
    i = bisect.bisect_right(starts, va) - 1
    if i >= 0 and imgs[i][0] <= va < imgs[i][1]:
        return imgs[i][2]
    return "?"

# parse bl targets from mg_full.txt
tgs = set()
for line in open('/root/work/ios16/mg_full.txt'):
    m = re.search(r'bl\s+#0x([0-9a-f]+)', line)
    if m:
        t = int(m.group(1), 16)
        if not (0x19c555000 <= t < 0x19c5c6000):
            tgs.add(t)
print("external bl targets:", len(tgs))

d = DSC()
md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)

def resolve_stub(va):
    code = d.read(va, 16)
    ins = list(md.disasm(code, va))[:3]
    if len(ins) >= 2 and ins[0].mnemonic == 'adrp' and ins[1].mnemonic == 'add':
        # adrp x16, #page
        m = re.match(r'(x\d+), #0x([0-9a-f]+)', ins[0].op_str)
        page = int(m.group(2), 16)
        m2 = re.match(r'(x\d+), (x\d+), #0x([0-9a-f]+)', ins[1].op_str)
        off = int(m2.group(3), 16)
        return page + off, ins[2].mnemonic if len(ins) > 2 else '?'
    return None, ins[0].mnemonic + ' ' + ins[0].op_str

for va in sorted(tgs):
    tgt, kind = resolve_stub(va)
    if tgt:
        print("stub %#x -> %#x  %s" % (va, tgt, img_of(tgt)))
    else:
        print("stub %#x : %s" % (va, kind))
