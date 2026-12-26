import sys, bisect
sys.path.insert(0, '/root/work/ios16')
from dscmem import DSC
d = DSC()
for va in (0x1a2593254, 0x1a2593260, 0x1a2593b54):
    print("info", hex(va), d.info(va), d.read(va, 16).hex())
print("maps near 0x1a25:")
for a, b, fn, fo in d.maps:
    if a <= 0x1a2593254 < b:
        print(hex(a), hex(b), fn, hex(fo))
for line in open('/root/work/ios16/images.txt'):
    p = line.split()
    if len(p) >= 3 and (p[0].startswith('1a2') or 'libdispatch' in p[2] or 'libsystem_platform' in p[2]):
        print("IMG", line.strip())
