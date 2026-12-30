#!/usr/bin/env python3
"""Offline wrapper for tools/make-r3-image.py: reuse cached r3.bin instead of calling WSL.
Only valid when shim sources / step / delay match the cached build (r3-defs.inc unchanged)."""
import importlib.util
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("make_r3_image", os.path.join(ROOT, "tools", "make-r3-image.py"))
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

def cached_payload(workdir, delay, step, distro="Ubuntu"):
    p = os.path.join(workdir, "r3.bin")
    data = open(p, "rb").read()
    if struct.unpack_from("<I", data, 0)[0] >> 26 != 0x05:
        raise SystemExit("offset 0 is not a b: %s" % data[:4].hex(" "))
    if data[0x38:0x3C] != b"ARM\x64":
        raise SystemExit("image magic missing at 0x38")
    st = os.stat(p)
    return data, "CACHED r3.bin %d B mtime=%s (WSL unavailable; step=%d delay=%#x)" % (len(data), st.st_mtime, step, delay)

m.build_payload = cached_payload
sys.argv = ["make-r3-image.py"] + sys.argv[1:]
sys.exit(m.main())
