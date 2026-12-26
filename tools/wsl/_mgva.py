import struct, sys, bisect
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
        return imgs[i]
    return None

d = DSC()
md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
vas = [0x1a2593254, 0x1a2593260, 0x1a259323c, 0x1a259359c, 0x1a2593b54, 0x1a2593668,
       0x1a2593728, 0x1a2593aac, 0x1a25936e0, 0x1a2593470, 0x1a2593488, 0x1a2593224,
       0x1a25930d4, 0x1a25930bc, 0x1a2593194, 0x1a2593518, 0x1a259350c, 0x1a2593440]
seen = {}
for va in vas:
    im = img_of(va)
    if im is None:
        print("%#x: no image" % va)
        continue
    a, b, p = im
    key = (p, va - a)
    if key in seen:
        continue
    seen[key] = 1
    code = d.read(va, 0x10)
    ins = [(i.mnemonic, i.op_str) for i in md.disasm(code, va)][:4]
    print("%#x in %s +%#x: %s" % (va, p, va - a, ins))
