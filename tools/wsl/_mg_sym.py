import struct, bisect, sys
SYM = '/root/work/ios16/stage/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64.symbols'
NLO = 0xE980
NHI = 0x84E5AB0
SP = 0x84E5AB0
data = open(SYM, 'rb').read()
entries = []
for off in range(NLO, NHI, 16):
    strx, ntype, nsect, ndesc, nval = struct.unpack_from('<IBBHQ', data, off)
    if nval == 0:
        continue
    entries.append((nval, strx, ntype, nsect, ndesc))
entries.sort()
vals = [e[0] for e in entries]

def name(strx):
    end = data.find(b'\0', SP + strx)
    return data[SP + strx:end].decode('latin1')

targets = {
 0x186e60254: 'CF stub 3254', 0x186ec9fe8: 'CF stub 3260', 0x186eeaaf0: 'CF stub 323c',
 0x186e7ab64: 'CF stub 30bc', 0x186e70fec: 'CF stub 30d4', 0x186e63ec4: 'CF stub 3194',
 0x186e6192c: 'CF stub 3224', 0x186e5d934: 'CF stub 30a4', 0x186e66674: 'CF 3320',
 0x186e62b18: 'CF 3374', 0x186e6b230: 'CF 3380',
 0x18e567b54: 'IOKit 3470', 0x18e569a28: 'IOKit 3488', 0x18e55668c: 'IOKit 350c',
 0x18e5821d0: 'IOKit 3518', 0x18e556804: 'IOKit 359c',
 0x1d1b95f98: 'blocks 3668', 0x18dc9d300: 'libc 36e0', 0x19c9c25d0: 'trace 3728',
 0x1c2611560: 'kernel 38e4', 0x19c9bcd34: 'trace 3aac', 0x18dc5c414: 'libc 3b54',
 0x603e254: '?', 0x1a2593b54: '',
}
for t in sorted(targets):
    if t < 0x100000000:
        continue
    i = bisect.bisect_right(vals, t) - 1
    if i >= 0 and t - vals[i] < 0x200000:
        print("%#x (%s) -> %s + %#x  [sym %#x type=%d sect=%d desc=%#x]" % (
            t, targets[t], name(entries[i][1]), t - entries[i][0], entries[i][0], entries[i][2], entries[i][3], entries[i][4]))
    else:
        print("%#x (%s) -> no symbol (nearest %#x + %#x)" % (t, targets[t], vals[i], t - vals[i]))
