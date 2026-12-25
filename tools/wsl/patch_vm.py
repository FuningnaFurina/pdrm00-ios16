#!/usr/bin/env python3
"""Add an LC_LOAD_DYLIB command for the vmhook dylib to the VoiceMemos Mach-O
and refresh the ad-hoc code signature's page hashes.

usage: patch_vm.py SRC_BINARY DST_BINARY [DYLIB_PATH]

The command is appended to the existing load commands using the padding before the
first section (the header page has 7200 free bytes in this binary).  That changes
the header, so the original CodeDirectory page hashes for pages 0 and 2 no longer
match; the kernel then refuses to reuse the XML entitlements ("entitlements do not
match the code directory, granting none") and the app loses its app-group
entitlement.  The signature is ad-hoc (CS_ADHOC, empty CMS blob), so we can simply
recompute the SHA-256 code page hashes in the existing CodeDirectory in place.
"""
import hashlib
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
codesig_off = None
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
        codesig_off = off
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

# --- refresh the ad-hoc code signature's page hashes ---------------------------
assert codesig_off is not None, 'no LC_CODE_SIGNATURE'
dataoff, datasize = struct.unpack_from('<II', data, codesig_off + 8)
sig = data[dataoff:dataoff + datasize]
sb_magic, sb_len, sb_count = struct.unpack_from('>III', sig, 0)
assert sb_magic == 0xfade0cc0, 'not an embedded signature superblob: %08x' % sb_magic
cd_off = None
cd_size = None
ent_off = None
ent_size = None
for i in range(sb_count):
    typ, o = struct.unpack_from('>II', sig, 12 + 8 * i)
    if typ == 0:
        cd_off = o
        cd_size = struct.unpack_from('>I', sig, o + 4)[0]
    elif typ == 5:
        ent_off = o
        ent_size = struct.unpack_from('>I', sig, o + 4)[0]
assert cd_off is not None
cd = sig[cd_off:cd_off + cd_size]
(magic_cd, length, version, flags, hash_off, ident_off, n_spec, n_code,
 code_limit, hash_size, hash_type, _sp1, page_size, _sp2) = struct.unpack_from('>IIIIIIIIIBBBBI', cd, 0)
assert magic_cd == 0xfade0c02, 'bad CodeDirectory magic %08x' % magic_cd
assert hash_type == 2 and hash_size == 32, 'unexpected hash type %d/%d' % (hash_type, hash_size)
assert page_size == 12, 'unexpected page shift %d' % page_size
assert code_limit <= len(data), 'codeLimit beyond file'
assert hash_off + n_code * hash_size <= len(cd), 'code slots out of range'

print('signature: version 0x%x flags 0x%x ident=%s nCode=%d codeLimit=%d dataoff=%d' % (
    version, flags, cd[ident_off:].split(b'\0', 1)[0].decode(), n_code, code_limit, dataoff))
assert (flags & 2) == 2, 'expected ad-hoc signature (flags 0x%x)' % flags

mismatch = []
for i in range(n_code):
    start = i << page_size
    chunk = bytes(data[start:min(start + (1 << page_size), code_limit)])
    want = hashlib.sha256(chunk).digest()
    slot = hash_off + i * hash_size
    if cd[slot:slot + hash_size] != want:
        mismatch.append(i)
        cd = cd[:slot] + want + cd[slot + hash_size:]
print('page hashes refreshed: %d (pages %s)' % (len(mismatch), mismatch))
sig = sig[:cd_off] + cd + sig[cd_off + cd_size:]
data[dataoff:dataoff + datasize] = sig
if ent_off is not None:
    ent_blob = sig[ent_off:ent_off + ent_size]
    cd = data[dataoff + cd_off:dataoff + cd_off + cd_size]
    ihash = cd[hash_off - 5 * hash_size:hash_off - 4 * hash_size]
    print('entitlements blob %d bytes, hash matches slot: %s' % (ent_size, hashlib.sha256(ent_blob).digest() == ihash))

open(dst, 'wb').write(data)
print('patched %s -> %s: ncmds %d->%d sizeofcmds %d->%d +LC_LOAD_DYLIB %s (cmdsize %d) slack left %d, codesig present=True'
      % (src, dst, ncmds, ncmds + 1, sizeofcmds, sizeofcmds + cmdsize, dylib, cmdsize,
         first_sect_off - end))
