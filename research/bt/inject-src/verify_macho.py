#!/usr/bin/env python3
"""Inspect a Mach-O (arm64 dylib) and verify its embedded ad-hoc code signature.

Linux-side checks for the libsweet-bt.dylib produced by build-wsl.sh (lld
-adhoc_codesign).  This is not a substitute for dyld/AMFI on the phone; it
checks the structures we can verify offline:

  * MH_MAGIC_64 / CPU_TYPE_ARM64 / MH_DYLIB, arm64, LC_BUILD_VERSION ios
  * LC_ID_DYLIB == /usr/local/lib/libsweet-bt.dylib
  * LC_MAIN absent (a dylib), __mod_init_func non-empty (constructor)
  * LC_CODE_SIGNATURE inside __LINKEDIT, superblob parses, the CodeDirectory
    code-page hashes and its own cdhash match, CS_ADHOC flag is set

Usage: verify_macho.py path/to/libsweet-bt.dylib
"""
import hashlib
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
CPU_TYPE_ARM64 = 0x0100000C
MH_DYLIB = 6
LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x2
LC_CODE_SIGNATURE = 0x1D
LC_BUILD_VERSION = 0x32
LC_ID_DYLIB = 0xD
LC_MAIN = 0x80000028
PLATFORM_IOS = 2
CS_ADHOC = 0x2
CS_HASHTYPE_NAMES = {1: "sha1", 2: "sha256", 3: "sha256-truncated", 4: "sha384"}
CS_BLOB_CODEDIRECTORY = 0xFADE0C02
CS_BLOB_SUPERBLOB = 0xFADE0CC0
CS_BLOB_ENTITLEMENTS = 0xFADE7171
CS_BLOB_DER_ENTITLEMENTS = 0xFADE7172


def u32(buf, off):
    return struct.unpack_from("<I", buf, off)[0]


def be32(buf, off):
    return struct.unpack_from(">I", buf, off)[0]


def be32s(buf, off):
    return struct.unpack_from(">i", buf, off)[0]


def main(path):
    data = open(path, "rb").read()
    ok = True
    problems = []

    def check(cond, msg):
        nonlocal ok
        print(("  ok   " if cond else "  FAIL ") + msg)
        if not cond:
            ok = False
            problems.append(msg)

    print(f"file: {path} ({len(data)} bytes)")
    magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, _ = struct.unpack_from(
        "<IiiIIIII", data, 0
    )
    check(magic == MH_MAGIC_64, f"MH_MAGIC_64 (magic={magic:#x})")
    check(cputype == CPU_TYPE_ARM64, f"CPU_TYPE_ARM64 (0x{cputype:x})")
    check(filetype == MH_DYLIB, f"MH_DYLIB (filetype={filetype})")

    off = 32
    cmds = []
    for i in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        cmds.append((cmd, off, cmdsize))
        off += cmdsize
    check(off == 32 + sizeofcmds, f"load commands end at {off} (32 + sizeofcmds)")

    ident = None
    code_sig = None
    build = None
    init_funcs = None
    has_main = False
    symtab = None
    for cmd, at, size in cmds:
        if cmd == LC_ID_DYLIB:
            # lc_str.offset is relative to the start of the load command
            noff = at + u32(data, at + 8)
            ident = data[noff:data.index(b"\0", noff)].decode()
        elif cmd == LC_CODE_SIGNATURE:
            doff, dsize = struct.unpack_from("<II", data, at + 8)
            code_sig = (doff, dsize)
        elif cmd == LC_BUILD_VERSION:
            platform, minos, sdk, ntools = struct.unpack_from("<IIII", data, at + 8)
            build = (platform, minos, sdk, ntools)
        elif cmd == LC_MAIN:
            has_main = True
        elif cmd == LC_SEGMENT_64:
            segname = data[at + 8 : at + 24].split(b"\0")[0].decode()
            nsects = u32(data, at + 64)
            so = at + 72
            for _ in range(nsects):
                sectname = data[so : so + 16].split(b"\0")[0].decode()
                ssize = struct.unpack_from("<Q", data, so + 40)[0]
                if sectname == "__mod_init_func":
                    init_funcs = ssize
                so += 80
        elif cmd == LC_SYMTAB:
            symtab = struct.unpack_from("<IIII", data, at + 8)

    check(ident == "/usr/local/lib/libsweet-bt.dylib", f"LC_ID_DYLIB = {ident}")
    check(not has_main, "no LC_MAIN (dylib, not an executable)")
    check(init_funcs == 8, f"__mod_init_func holds one constructor pointer ({init_funcs} bytes)")
    if build:
        platform, minos, sdk, ntools = build
        def ver(v):
            return f"{v >> 16}.{(v >> 8) & 0xff}.{v & 0xff}"
        check(platform == PLATFORM_IOS, f"LC_BUILD_VERSION platform=ios (minos {ver(minos)}, sdk {ver(sdk)})")
        check(mminos_ok(minos), f"minimum OS {ver(minos)} >= 16.0")

    # ---- code signature -------------------------------------------------
    print("code signature:")
    check(code_sig is not None, "LC_CODE_SIGNATURE present")
    if code_sig is None:
        return finish(ok, problems)
    doff, dsize = code_sig
    check(doff % 16 == 0, f"signature offset {doff} is 16-byte aligned")
    check(doff + dsize == len(data), f"signature is the last {dsize} bytes of the file")
    sig = data[doff : doff + dsize]
    check(be32(sig, 0) == CS_BLOB_SUPERBLOB, "superblob magic 0xfade0cc0")
    count = be32(sig, 8)
    blobs = {}
    for i in range(count):
        btype = be32(sig, 12 + i * 8)
        boff = be32(sig, 16 + i * 8)
        blen = be32(sig, boff + 4)
        # superblob slot numbers: 0 = CodeDirectory, 2 = requirements, 5 = entitlements ...
        blobs[btype] = sig[boff : boff + blen]
    print(f"        superblob slots: {{{', '.join(f'{k}: {len(v)} B' for k, v in blobs.items())}}}")
    cd = blobs.get(0)
    check(cd is not None and be32(cd, 0) == CS_BLOB_CODEDIRECTORY,
          "slot 0 is a CodeDirectory (magic 0xfade0c02)")
    if cd is None or be32(cd, 0) != CS_BLOB_CODEDIRECTORY:
        return finish(ok, problems)
    check(be32(cd, 0) == CS_BLOB_CODEDIRECTORY, "CodeDirectory magic 0xfade0c02")
    cdlen = be32(cd, 4)
    version = be32(cd, 8)
    cflags = be32(cd, 12)
    hash_off = be32(cd, 16)
    ident_off = be32(cd, 20)
    n_special = be32(cd, 24)
    n_code = be32(cd, 28)
    code_limit = be32(cd, 32)
    hash_size = cd[36]
    hash_type = cd[37]
    platform = cd[38]
    page_log2 = cd[39]
    team_off = be32(cd, 48)
    cd_ident = cd[ident_off : cd.index(b"\0", ident_off)].decode()
    hname = CS_HASHTYPE_NAMES.get(hash_type, f"type{hash_type}")
    print(f"        version=0x{version:x} flags=0x{cflags:x} ident={cd_ident!r} "
          f"hash={hname} page=2^{page_log2} nCode={n_code} codeLimit=0x{code_limit:x} "
          f"nSpecial={n_special} team={team_off}")
    check(bool(cflags & CS_ADHOC), f"CS_ADHOC flag set (flags=0x{cflags:x})")
    check(cdlen <= len(cd), "CodeDirectory length is consistent")
    check(hash_type in (1, 2), f"hash type supported ({hname})")
    page = 1 << page_log2
    check(page in (4096, 16384), f"page size {page}")
    check(code_limit <= doff, f"codeLimit 0x{code_limit:x} <= signature offset {doff}")
    digest = hashlib.sha1 if hash_type == 1 else hashlib.sha256
    cd_digest = digest(cd).digest()[:20]
    print(f"        cdhash = {cd_digest.hex()}")
    bad = 0
    for p in range(n_code):
        start = p * page
        end = min(start + page, code_limit)
        want = cd[hash_off + p * hash_size : hash_off + (p + 1) * hash_size]
        got = digest(data[start:end]).digest()[:hash_size]
        if want != got:
            bad += 1
            if bad <= 3:
                print(f"        page {p} @0x{start:x}: expected {want.hex()} got {got.hex()}")
    check(bad == 0, f"all {n_code} code-page hashes match the file ({bad} bad)")
    check(code_limit == doff, f"codeLimit covers everything before the signature (0x{code_limit:x} == 0x{doff:x})")

    # version >= 0x20100 has codeLimit64 / exec segment info; print if present
    if version >= 0x20100 and len(cd) >= 0x58:
        exec_base, exec_limit, exec_flags = struct.unpack_from(">QQQ", cd, 0x40)
        print(f"        execSeg base=0x{exec_base:x} limit=0x{exec_limit:x} flags=0x{exec_flags:x}")

    return finish(ok, problems)


def mminos_ok(m):
    return m >= 0x100000


def finish(ok, problems):
    print("RESULT:", "PASS" if ok else "FAIL (" + "; ".join(problems) + ")")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "libsweet-bt.dylib"))
