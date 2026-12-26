import sys
sys.path.insert(0, '/root/work/ios16')
from dscmem import DSC
d = DSC()
B = 0x19c555000
SIZE = 0x71000
data = d.read(B, SIZE)

def cstr(off, n=120):
    b = data[off:off+n]
    e = b.find(b'\x00')
    if e >= 0:
        b = b[:e]
    return b

print("== strings at refs")
for off in [0x5ba3cf, 0x64c60, 0x5b7357, 0x5b8b5a, 0x5b8480, 0x58b180, 0x5b73e0, 0x58b640, 0x58b620, 0x58b600, 0x58b5e0, 0x58b660, 0x59afdb7]:
    print(hex(B + off), cstr(off))

print("== candidate strings in image")
import re
for m in re.finditer(rb'[ -~]{5,}', data):
    s = m.group(0)
    if any(k in s.lower() for k in [b'gestalt', b'xpc', b'plist', b'serial', b'cache', b'https?']):
        print(hex(m.start()), s[:140])
