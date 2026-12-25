#!/usr/bin/env python3
"""Add an LC_LOAD_DYLIB command for the vmhook dylib to the VoiceMemos Mach-O.

usage: patch_vm.py SRC_BINARY DST_BINARY [DYLIB_PATH]

The command is appended to the existing load commands using the padding before the
first section (the header page has 7200 free bytes in this binary).  Only
ncmds/sizeofcmds and the new command are written; code-signature hashes become
stale, which is fine because the patched AMFI marks rootfs binaries as signed.
"""
import struct
import sys

src, dst = sys.argv[1], sys.argv[2]
dylib = sys.argv[3] if len(sys.argv) > 3 else '@executable_path/libvmhook.dylib'

data = bytearray(open(src, 'rb').read())
magic, cputype, cpusub, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack_from('<IiiIIIII', data, 0)
assert magic == 0xfeedfacf, 'not a 64-bit Mach-O: %08x' % magic
assert filetype == 2, 'not MH_EXECUTE: %d' % filetype

LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB = 0xc
LC_CODE_SIGNATURE = 0x1d

off = 32
first_sect_off = None
has_codesig = False
existing = []
for _ in range(ncmds):
    cmd, cmdsize = struct.unpack_from('<II', data, off)
    if cmdsize < 8:
        raise SystemExit('bad load command size at %d' % off)
    if cmd == LC_SEGMENT_64:
        nsects = struct.unpack_from('<I', data, off + 64)[0]
        for i in range(nsects):
            so = off + 72 + 80 * i
            soff = struct.unpack_from('<I', data, so + 48)[0]
            if soff and (first_sect_off is None or soff < first_sect_off):
                first_sect_off = soff
    elif cmd == LC_CODE_SIGNATURE:
        has_codesig = True
    elif cmd == LC_LOAD_DYLIB:
        noff = struct.unpack_from('<I', data, off + 8)[0]
        name = bytes(data[off + noff:off + cmdsize]).split(b'\0', 1)[0].decode('utf-8', 'replace')
        existing.append(name)
        if name == dylib:
            raise SystemExit('LC_LOAD_DYLIB %s already present' % dylib)
    off += cmdsize
assert off == 32 + sizeofcmds, 'load command walk ended at %d, expected %d' % (off, 32 + sizeofcmds)

name_b = dylib.encode() + b'\0'
cmdsize = (24 + len(name_b) + 7) & ~7
cmd_off = 32 + sizeofcmds
end = cmd_off + cmdsize
assert first_sect_off is not None
if end > first_sect_off:
    raise SystemExit('no room: need %d..%d, first section at %d' % (cmd_off, end, first_sect_off))

struct.pack_into('<IIIIII', data, cmd_off, LC_LOAD_DYLIB, cmdsize, 24, 2, 0x10000, 0x10000)
data[cmd_off + 24:cmd_off + 24 + len(name_b)] = name_b
for i in range(cmd_off + 24 + len(name_b), end):
    data[i] = 0
struct.pack_into('<II', data, 16, ncmds + 1, sizeofcmds + cmdsize)

open(dst, 'wb').write(data)
print('patched %s -> %s: ncmds %d->%d sizeofcmds %d->%d +LC_LOAD_DYLIB %s (cmdsize %d) slack left %d, codesig present=%s'
      % (src, dst, ncmds, ncmds + 1, sizeofcmds, sizeofcmds + cmdsize, dylib, cmdsize,
         first_sect_off - end, has_codesig))
