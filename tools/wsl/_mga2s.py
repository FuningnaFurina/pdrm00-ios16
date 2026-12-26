import mmap, struct, sys
fn = '/root/work/ios16/stage/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64.a2s'
f = open(fn, 'rb')
mm = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
cnt = 0xA64BB9
base = 0x14 + cnt * 12
print("count", hex(cnt), "base", hex(base), "size", len(mm))
# sample addresses
for k in (0, 1, 2, 100, 1000000, cnt // 2, cnt - 1):
    so, ad = struct.unpack_from('<IQ', mm, 0x14 + k * 12)
    print(k, hex(so), hex(ad))
# check sortedness quickly
prev = 0
bad = 0
for k in range(0, cnt, 1):
    ad = struct.unpack_from('<Q', mm, 0x14 + k * 12 + 4)[0]
    if ad < prev:
        bad += 1
        if bad < 5:
            print("unsorted at", k, hex(prev), hex(ad))
    prev = ad
print("bad", bad)

def cname(so):
    s = base + so
    st = s
    while st > 0 and mm[st - 1] != 0:
        st -= 1
    e = mm.find(b'\0', s)
    return mm[st:e].decode('utf-8', 'replace')

def lookup(addr):
    lo, hi = 0, cnt - 1
    while lo <= hi:
        mid = (lo + hi) // 2
        so, ad = struct.unpack_from('<IQ', mm, 0x14 + mid * 12)
        if ad == addr:
            return cname(so)
        if ad < addr:
            lo = mid + 1
        else:
            hi = mid - 1
    return None

for a in [0x186e5d934, 0x186e60254, 0x186e6192c, 0x186e62b18, 0x186e63ec4, 0x186e66674, 0x186e6b230,
          0x186e70fec, 0x186e7ab64, 0x186ec9fe8, 0x186eeaaf0, 0x18dc5c414, 0x18dc9d300,
          0x18e55668c, 0x18e556804, 0x18e567b54, 0x18e569a28, 0x18e5821d0,
          0x19c9bcd34, 0x19c9c25d0, 0x1c2611560, 0x1d1b95f98,
          0x18dba52e0, 0x18dba54fc, 0x18dba5880, 0x18dba58a4, 0x18dba58bc, 0x18dba58b0]:
    print(hex(a), lookup(a))
