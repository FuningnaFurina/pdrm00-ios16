# pdrm00-ios16 — XNU build for the OPPO Reno5 Pro+ 5G (PDRM00 / SM8250)

This repository exists for one reason: GitHub Actions cannot build XNU on
Windows, so the kernel is compiled on a macOS runner and downloaded as an
artifact. Everything else lives in the local port tree.

Upstream work this is derived from, with thanks:

- [dipa-studio/ios-sweet](https://github.com/dipa-studio/ios-sweet) — the
  iOS 16 port to the Redmi Note 10 Pro (SM7150), including the shim, the
  device-tree platform expert and the `SWEET` machine config.
- [chardidathing/ios-sweet (pdx203)](https://github.com/chardidathing/ios-sweet/tree/pdx203)
  — the same port on a Sony Xperia 1 II, the only other SM8250/kona device
  with a working port. The kona constants used here come from it.
- [blacktop/darwin-xnu-build](https://github.com/blacktop/darwin-xnu-build)
  — the build script the workflow drives.

## Target

| | |
| --- | --- |
| Phone | OPPO Reno5 Pro+ 5G, `PDRM00`, ColorOS `PDRM00_11_A.29` |
| SoC | Qualcomm SM8250 (kona), 8x Kryo 585 |
| Panel | `oppo20135samsung_amb655xl08`, 1080x2400 command mode |
| Framebuffer | `cont_splash_region@0x9c000000`, 0x2300000 bytes, stride 4320 |
| Kernel RAM | `/memory@180000000`: `0x1_8000_0000 + 0x1_0000_0000` (no carve-outs) |
| GIC | dist `0x17a00000`, redist `0x17a60000` |
| Timer | 19.2 MHz, virtual-timer INTID 27 (`<1 11 0xff08>` + 16) |

## Build

Actions → **xnu** → *Run workflow* (or push to `xnu/patches/**`):

| input | value |
| --- | --- |
| `macos_version` | `13.5` (xnu-8796, the iOS 16 generation) |
| `kernel_config` | `DEVELOPMENT` |
| `machine_config` | `SWEET` (kona and SM7150 share the config; board values come from the ADT at runtime) |

Takes roughly 40 minutes. Two artifacts come out of every run:

- **xnu-kernel** — `kernel.development.vmapple` + SHA256SUMS. This is the
  file that goes into `mkpayload.py`.
- **xnu-buildtree** — patched sources and generated headers, so a single
  failing compile can be replayed locally.

Download from the CLI:

```sh
gh run download -R <user>/pdrm00-ios16 -n xnu-kernel -D xnu/out
```

## Status

- M1 (self-compiled code executes on the phone, draws to the panel and hands
  control back to a stock kernel) — **done**, see the local `notes/`.
- M2 (XNU boots) — waiting on the first kernel build from this repo.

## Repository layout

```
.github/workflows/xnu.yml   the macOS build
xnu/patches/                the port patch set (from ios-sweet, pdx203 branch)
tools/                      mkadt.py, adt.py, mkpayload.py, remotezip.py
tools/boards/pdrm00.py      this phone's board module for mkadt.py
```
