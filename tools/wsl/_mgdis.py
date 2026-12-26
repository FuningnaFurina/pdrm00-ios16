import sys, capstone
sys.path.insert(0, '/root/work/ios16')
from dscmem import DSC
d = DSC()
B = 0x19c555000
md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
out = open('/root/work/ios16/mg_full.txt', 'w')
def dis(off, n):
    va = B + off
    code = d.read(va, n)
    out.write("== libMobileGestalt+%#x (va %#x)\n" % (off, va))
    for i in md.disasm(code, va):
        s = "%#x: %-8s %s" % (i.address - B, i.mnemonic, i.op_str)
        if i.mnemonic == 'bl' and i.op_str.startswith('#0x'):
            t = int(i.op_str[1:], 16)
            s += "  ; -> %#x" % (t - B)
        out.write(s + "\n")
for a, n in [(0x27380, 0x400), (0x27000, 0x200), (0x1c6f0, 0x100), (0x1660, 0x100), (0x13880, 0x100), (0x12540, 0x100), (0xfa80, 0x100)]:
    dis(a, n)
out.close()
print("done")
