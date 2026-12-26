import mmap, struct, bisect
# load .symbols
SYM = '/root/work/ios16/stage/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64.symbols'
SP = 0x84E5AB0
data = open(SYM, 'rb').read()
syms = []
for off in range(0xE980, SP, 16):
    strx, ntype, nsect, ndesc, nval = struct.unpack_from('<IBBHQ', data, off)
    if nval:
        end = data.find(b'\0', SP + strx)
        syms.append((nval, data[SP + strx:end].decode('latin1'), ntype))
syms.sort()
vals = [s[0] for s in syms]

fn = '/root/work/ios16/stage/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64.a2s'
f = open(fn, 'rb')
mm = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
cnt = 0xA64BB9 - 1
base = 0x14 + 0xA64BB9 * 12
def cname(so):
    s = base + so
    st = s
    while st > 0 and mm[st - 1] != 0:
        st -= 1
    e = mm.find(b'\0', s)
    return mm[st:e].decode('utf-8', 'replace')
def a2s(addr):
    lo, hi = 0, cnt - 1
    while lo <= hi:
        mid = (lo + hi) // 2
        so, ad = struct.unpack_from('<IQ', mm, 0x14 + mid * 12)
        if ad == addr:
            return cname(so), mid
        if ad < addr:
            lo = mid + 1
        else:
            hi = mid - 1
    return None, None

# print .symbols entries in range and a2s at same addresses
i0 = bisect.bisect_left(vals, 0x186e5d000)
i1 = bisect.bisect_left(vals, 0x186e61000)
shown = 0
for v, nm, t in syms[i0:i1]:
    if nm.startswith('_CF') or 'CFString' in nm:
        n, k = a2s(v)
        print("%#x .symbols=%s a2s=%s" % (v, nm, n))
        shown += 1
        if shown > 15:
            break
# check known objc
for a in [0x1800bb4a4, 0x1800bb4e0, 0x1800bb51c, 0x1800ba640]:
    n, k = a2s(a)
    j = bisect.bisect_right(vals, a) - 1
    print(hex(a), "a2s:", n, "symbols nearest:", syms[j][1], hex(a - syms[j][0]))
# test around the suspect CF targets
for a in [0x186e60254, 0x186e60250, 0x186e60258]:
    n, k = a2s(a)
    print(hex(a), "a2s:", n, k)
