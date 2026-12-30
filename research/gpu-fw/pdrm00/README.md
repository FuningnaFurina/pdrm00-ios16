# PDRM00 Adreno 650 (a650) firmware staging

This directory carries the seven PDRM00 GPU firmware files that the future G2c/G3
sweet_adreno stages read from the ADT's `/sweet-gpufw` node, plus `SHA256SUMS`.

**G1 (0194) does not use any of these files.** G1 only reads clocks, fuses and GMU
registers (steps 1-6). Firmware is first needed by G2c (0163/0164) and G3 (0166).

## Contents

| File | Bytes | SHA-256 |
|---|---:|---|
| `a650_gmu.bin` | 41,548 | `df79fa8482fcc7587bb239b9c9e2b24bce4729893b990fe3f82b30da8175b01c` |
| `a650_sqe.fw` | 31,488 | `2a6a0a8390434de2f27df2ec9d6fa7a30a31b32aa4e799aa75c809167c228a3f` |
| `a650_zap.b00` | 148 | `ec9b9d5a67456384809624b14a00d15d36297e5f2e75728504cd872bc95e0947` |
| `a650_zap.b01` | 6,712 | `88bad65906fa3d0abdd4b1ec69b60cf0233543ecd98ddc1a9197dd7c1236502c` |
| `a650_zap.b02` | 1,676 | `a415e5452fa8f597670a6e51010e97bfabca7d20fbce8044caed64d9d5873113` |
| `a650_zap.elf` | 13,964 | `c2792e4ff1b6b1cc6250980dd2505f51e07dc44f5c50fe132ebb1c1bf756cd9d` |
| `a650_zap.mdt` | 6,860 | `839cf41d5c5d3380bbf8bfc965fc8bd06ddf353e3745588ac4a91955f591b2e9` |
| **total** | **102,396** | |

`SHA256SUMS` lists the same seven hashes (standard `sha256sum` format). Check with
`sha256sum -c SHA256SUMS` from this directory (WSL/Linux), or recompute on Windows.

What each file is used for later is documented in `notes/M12-gpu-g0-g1-plan.md`
section 3.1. In short: `a650_zap.mdt` (signature header), `a650_gmu.bin` (GMU),
`a650_sqe.fw` (SQE microcode), `a650_zap.b02` (loadable ZAP image) are the four
names read by the future driver; `.b00/.b01/.elf` are carried whole in the ADT even
though the current donor code does not read them by name.

## Provenance

- Original pull: TWRP, from the phone's `/vendor/firmware/a650_*`, via
  `tools/pull-fw-twrp.ps1` (filter `a650*`, target `gpu`).
  `research/fw-pdrm00/pull-log.txt` records `/tmp/pull-vendor/firmware/a650_*` and
  the copy to `research/fw-pdrm00/gpu/` (entries around 21:16:39-42).
  `research/fw-pdrm00/gpu/` is the canonical, untouched source directory.
- This directory (`research/gpu-fw/pdrm00/`) was staged on 2026-12-30 from
  `research/fw-pdrm00/gpu/` for the mkadt draft and byte-compared (`cmp`-equivalent
  SHA-256 on each file); all seven are identical to the source. `SHA256SUMS` was
  recomputed here.
- The GPU files are **not** recorded in `research/fw-pdrm00/SOURCE-cos13.md` (the
  ColorOS 13 full-package extraction records wifi/bt/haptic, not GPU). Do not cite
  the ColorOS zip as their source; they are the TWRP vendor pull above.
- The reference tree `/root/gpu-ref/ios-umi` does not ship a PDRM00 `research/gpu-fw`.

## Name/set mismatch against the early task text

The lead's early message and the M12 background table mentioned `a650_zap.mbn`
(sha256 `a282a43d78c0fa2e4e0730d2487d7aae841f1e276470067bc86efbd0bb4474bc`) and
`a650_gmu.bin` plus `.1/.2/.3/.4`. Those names are **not** present in the repo or in
the TWRP pull. The actual seven-file set is the table above (`a650_zap.mdt` /
`.b00` / `.b01` / `.b02` / `.elf` and one `a650_gmu.bin`), with the same total
102,396 bytes recorded in `notes/M12-gpu-g0-g1-plan.md` section 3.1. No file named
`a650_zap.mbn` exists here, so `a282a43d...` could not be matched against a file on
disk. The future driver and the mkadt draft reference the **actual** filenames; if
a source with `.mbn`/split gmu files is required later, treat that as a separate
firmware-format question and re-check hashes before changing anything.

## How the files enter the ADT

Draft only (repo `ref-tools/mkadt.py` is untouched):

- `.tmp/gpu-g1-impl/mkadt-gpufw.patch` (3,502 B, sha256
  `e9f8c4bbc89f1985145dbb640c585da0dac1e83e2408d979de7d4b269600420b`) adds a
  `GPU_FW_DIRS` lookup (`research/gpu-fw/pdrm00` primary, `research/fw-pdrm00/gpu`
  fallback) and a `GPU_FW_FILES` / `GPU_FW_TOTAL = 102396` assertion for the
  `pdrm00` board only.
- In `build()`, it requires exactly these seven `a650_*` files and the exact total;
  the bytes are emitted as raw properties named after each file under the root
  node `/sweet-gpufw` (no trailing NUL). `ref-tools/mkadt.py` is not modified in the
  repo; integrate the draft only when lead approves (needed before G2c, not G1).
- Resulting ADT: 16,576 B baseline -> 119,320 B (+102,744 B = firmware 102,396 B +
  node/property overhead). Test logs and the generated test ADTs are under
  `.tmp/gpu-g1-impl/adt/` and `.tmp/gpu-g1-impl/README.md`.

## Rules

- Never edit these bytes or rename them without updating the mkadt draft and all
  firmware consumers together.
- `a650_zap.mbn` is not here; do not substitute a different file for it silently.
- `sweet_adreno.c` in G1 never calls `sa_firmware()`; `/sweet-gpufw` is only for
  G2c/G3.
