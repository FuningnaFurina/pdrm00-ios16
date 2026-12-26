import sys, bisect, re, struct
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

# symbols
SYM = '/root/work/ios16/stage/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64.symbols'
SP = 0x84E5AB0
data = open(SYM, 'rb').read()
entries = []
for off in range(0xE980, SP, 16):
    strx, ntype, nsect, ndesc, nval = struct.unpack_from('<IBBHQ', data, off)
    if nval:
        entries.append((nval, strx, ntype, nsect, ndesc))
entries.sort()
vals = [e[0] for e in entries]

def sym_name(i):
    strx = entries[i][1]
    end = data.find(b'\0', SP + strx)
    return data[SP + strx:end].decode('latin1')

d = DSC()
md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
B = 0x19c555000
for ofs in (0x537a8, 0x537b4, 0x537cc, 0x537d8, 0x537f0, 0x537e4):
    va = B + ofs
    code = d.read(va, 0x18)
    ins = []
    got = None
    for i in md.disasm(code, va):
        ins.append("%s %s" % (i.mnemonic, i.op_str))
        if i.mnemonic == 'adrp':
            m = re.match(r'x16, #0x([0-9a-f]+)', i.op_str)
            page = int(m.group(1), 16) if m else None
        if i.mnemonic == 'ldr' and 'x16, [x16, #0x' in i.op_str:
            off = int(re.search(r'#0x([0-9a-f]+)', i.op_str).group(1), 16)
            got = page + off
        if i.mnemonic == 'br':
            break
    val = struct.unpack('<Q', d.read(got, 8))[0] if got else 0
    tgt = val & 0xFFFFFFFFF
    i2 = bisect.bisect_right(vals, tgt) - 1
    nm = ""
    if i2 >= 0:
        nm = "%s + %#x" % (sym_name(i2), tgt - entries[i2][0])
    print("stub MG+%#x got=%#x raw=%#x tgt=%#x img=%s sym=%s" % (ofs, got or 0, val, tgt, img_of(tgt), nm))
