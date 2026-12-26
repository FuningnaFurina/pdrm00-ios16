import struct
SP = 0x84E5AB0
d = open('/root/work/ios16/stage/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64.symbols', 'rb').read()
tgt = set(['_CFStringCreateCopy', '_CFRunLoopRun', '___CFRunLoopRun', '_CFWriteStreamClose',
           '_IODataQueueWaitForAvailableData', '_CFDictionaryGetValue', '_CFStrIsUnicode',
           '_CFSortIndexes', '_IOKit', '_CFBasicHashCreate', '_CFStringCreateCopy'])
for off in range(0xE980, SP, 16):
    strx, nt, ns, nd, nv = struct.unpack_from('<IBBHQ', d, off)
    e = d.find(b'\0', SP + strx)
    nm = d[SP + strx:e].decode('latin1')
    if nm in tgt:
        print(nm, hex(nv), nt)
# also search names containing CFStringCreateCopy
import re
data = d[SP:]
for m in re.finditer(rb'CFStringCreateCopy', data):
    print("pool hit at", hex(m.start()), data[m.start()-20:m.start()+30])
    break
