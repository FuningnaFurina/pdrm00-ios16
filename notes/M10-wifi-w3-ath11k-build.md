# M10 Wi-Fi W3 — ath11k-apollo.o built (2026-12-28)

**Bottom line:** the HakiOS-apollo QCA6390 LinuxKPI driver object was built with the checkout's own two unmodified scripts. Object: `/root/work/w3/ath11k-apollo.o` — 759,792 B, sha256 `98d25eca25651d94f3886afb7855b1a6d1f124413a6a58d5e35f6e7b1da50ee5`, arm64 Mach-O `OBJECT`, 4 exports, 55 undefined (all kernel-side), 0 stubs.

Work was done on a scratch copy `/root/work/w3/hakios-apollo`; original `/root/work/hakios-apollo` and the workspace repo are untouched (only this note added). Headers staged in `/root/work/w3/xnu-src`.

## 1. Prerequisites the scripts expect

- `tools/mk-ath11k.sh` (root): fetches Linux 7.0.14 + FreeBSD 15.1, unpacks the ath11k subset to `xnu-deps/build/ath11k/{src,freebsd,gen}`, applies the 6 `wifi/lx/patches/*.patch`, then compiles 18 driver `.c` + `lx_base.c`/`lx_80211.c`/`lx_bus.c`/`lx_wpa.c` and links `xnu-deps/build/ath11k/out/ath11k.o`.
- `devices/mi-10t/tools/mk-ath11k.sh` (apollo): same engine, `DRIVER="core hal qmi ce hw fw htc wmi mac reg peer dp dp_rx dp_tx hal_rx hal_tx dbring p2p"` (18 files), `SHARED="lx_base lx_80211 lx_wpa"` + `lx_bus_pci`; applies `devices/mi-10t/wifi/lx/patches/{qmi-align,qmi-ddr-range}.patch`; sed-s `lx_base.c` POOL_SIZE 64MB / POOL_RINGS 28MB; product `xnu-deps/build/ath11k-apollo/out/ath11k-apollo.o`.
- `XNU_SRC/bsd/sys/hakios.lx.h` + `hakios.qmi.h` are the only xnu inputs (`-DLX_HAKIOS_LX_H=… -DLX_HAKIOS_QMI_H=…`). No full xnu needed: copied apollo `xnu/files/bsd/sys/*.h` (13 files) to `/root/work/w3/xnu-src/bsd/sys/`.
- `ld64` at `$ROOT/xnu-deps/host/bin/ld64` supporting `-r -arch arm64 -platform_version ios 16.5 16.5 -exported_symbols_list …`. Used conda-forge `ld64 951.9` (`arm64-apple-darwin20.0.0-ld`, micromamba env under `/root/work/w3/conda-ld64`); wrapper `/root/work/w3/hakios-apollo/xnu-deps/host/bin/ld64` exports `LD_LIBRARY_PATH=/root/work/w3/conda-ld64/lib` and execs it. `ld64.lld-18 -r` was tried and is unusable (`-r` not implemented / rejects `-arch arm64`).
- Compiler: Ubuntu clang 18.1.3 + llvm-nm/size/objdump 18 (`apt install clang llvm lld`, after `dpkg --configure -a`). Sources fetched from `https://mirrors.aliyun.com/linux-kernel/v7.x/linux-7.0.14.tar.xz` and `https://mirrors.aliyun.com/freebsd/releases/amd64/15.1-RELEASE/src.txz` (fast; cdn.kernel.org / download.freebsd.org work but were slow).
- sha256 verified against the script pins: `linux-7.0.14.tar.xz` 157,262,664 B `de9999b784d2293f00d39c62d8f92a08ab8a54bc4e80ffd250a0c09cb07a0f98`; `freebsd-15.1-src.txz` 253,039,000 B `cf5762da53fd52e1eaf0f9ceee9bf58cbe314c821031d0d9ffa76823185a89e1`.

## 2. Exact build

```sh
cd /root/work/w3/hakios-apollo
export XNU_SRC=/root/work/w3/xnu-src
bash tools/mk-ath11k.sh                     # root/base build, 22 objs -> xnu-deps/build/ath11k/out/ath11k.o
bash devices/mi-10t/tools/mk-ath11k.sh      # apollo driver, 22 objs -> ath11k-apollo.o
cp xnu-deps/build/ath11k-apollo/out/ath11k-apollo.o /root/work/w3/ath11k-apollo.o
```

Both scripts are incremental and rerunnable; logs `/root/work/w3/root-mk2.log` and `/root/work/w3/apollo-mk.log`. Root stage: `ath11k.o` 757,556 B / 509,280 B code+data / 51 undefined. Apollo stage: 514,646 B code+data, 55 undefined, 0 stubs. Intermediate trees: `xnu-deps/build/ath11k` (469 MB incl. tarballs), `xnu-deps/build/ath11k-apollo` (11 MB).

## 3. Verification

| Check | Result |
|---|---|
| size | 759,792 B on disk; gzip -9 285,813 B; 22 input objects (`ath11k-apollo/obj/*.o`) |
| sha256 | `98d25eca25651d94f3886afb7855b1a6d1f124413a6a58d5e35f6e7b1da50ee5` (same as build output) |
| `file` | Mach-O 64-bit arm64 object |
| Mach header | `MH_MAGIC_64 ARM64 ALL 0x00 OBJECT 5 800 0x00000000` (ncmds 5, sizeofcmds 800) |
| llvm-size | `__TEXT 418270  __DATA 96376  __OBJC 0  others 0  dec 514646  hex 0x7da56` |
| sections | `__text` 0x4fc44, `__const` 0x69d8, `__cstring` 0xfb72, `__literal16` 0x50, `__const` 0x2c50, `__data` 0x148, `__common` 0x2c, `__bss` 0x14ab4 |
| relocations | 14,788 `-r` entries (`llvm-objdump --macho --reloc`) |
| exports (`llvm-nm -g --defined-only`) | exactly `_apollo_lx_prepare` (0x4e988), `_apollo_lx_start` (0x4e4e4), `_apollo_lx_stop` (0x4ec44), `_apollo_lx_transmit` (0x4ec90), all T; identical to `out/exported.txt` |
| undefined (`llvm-nm -u`) | 55, see below; `out/stubs.txt` is empty (no missing `ath11k_*` needed stubbing) |

55 undefined symbols, by provider:

| group | n | symbols | provider in apollo tree |
|---|---:|---|---|
| `_apollo_lx_os_*` | 29 | alloc, firmware, free, irq_attach/irq_count/irq_detach_all/irq_enable/irq_msi, lock, map_registers, nanoseconds, net_attach/net_input/net_link, network, option, panic, print, radio_address/radio_memory, random, sleep, station/station_lost, tell, thread/thread_self, unlock, wakeup | `devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_lx.c` |
| `_apollo_wifi_*` | 5 | power_down, power_up, read32, wake, write32 | `devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_pcie.c` |
| `_hakios_qmi_*` | 2 | connect, txn_wait_ms | `xnu/files/bsd/dev/hakios.qmi.c` (+ `hakios.wlfw.c`) |
| `_qmi_*` | 7 | add_lookup, handle_init, handle_release, response_type_v01_ei, send_request, txn_cancel, txn_init | `hakios.qmi.c` |
| libc/kernel | 12 | bzero, memcmp, memcpy, memmove, snprintf, strcmp, strlcpy, strlen, strncmp, vsnprintf, `___stack_chk_fail`, `___stack_chk_guard` | xnu / kernel |

The only linker diagnostic is `ld: warning: directory not found for option '-F/System/Library/Frameworks/'` (harmless, from ld64 sysroot defaults).

## 4. CI: how to obtain/place it

Findings from the repo and HakiOS scripts:

- Our CI (`github/pdrm00-ios16/.github/workflows/xnu.yml`, macos-15) checks out blacktop/darwin-xnu-build at pin `663906528d1cd5ea8fde7de6f16de73db9511549`, copies `xnu/patches/*.patch|*.sh` into its patch dir and runs `bash build.sh`. There is no binary/side-file hook: patches are 0159–0172 only and **no patch contains `HAKIOS_OBJECTS` or `LD_KERNEL_ARCHIVES`**.
- HakiOS `xnu-build.sh`: `LX=$XNUDEPS/build/ath11k/out/ath11k.o`, then appends every `"$XNUDEPS"/build/ath11k-*/out/ath11k-*.o` (so `ath11k-apollo.o` is picked up by the glob) and runs `make HAKIOS_OBJECTS="$LX" ...`. `xnu/hakios.patch` (~line 1904, `makedefs/MakeInc.def`) adds `-lpthread_kext` to `LD_KERNEL_ARCHIVES` and then `LD_KERNEL_ARCHIVES += $(HAKIOS_OBJECTS)`.
- blacktop `build.sh` (~line 732) runs `make install -j8 VERBOSE=YES ... TARGET_CONFIGS=...` from `${SRCROOT}` with the inherited environment (no scrub), so an exported `HAKIOS_OBJECTS` reaches make and, through `LD_KERNEL_ARCHIVES`, the kext link.

Recommended for our CI:

1. Put the object in the repo as `xnu/prebuilt/ath11k-apollo.o` (759,792 B; 285,813 B gz) and add `xnu/prebuilt/**` to the workflow's `on.push.paths`.
2. Add a new patch (e.g. `0173-wifi-w3-ath11k-object.patch`) whose only hunk appends `LD_KERNEL_ARCHIVES += $(HAKIOS_OBJECTS)` after the existing `LD_KERNEL_ARCHIVES` assignment in `makedefs/MakeInc.def` (same hunk as HakiOS); CI copies it automatically.
3. In `xnu.yml`, pass `HAKIOS_OBJECTS: ${{ github.workspace }}/xnu/prebuilt/ath11k-apollo.o` in the build step `env:` (or append to `$GITHUB_ENV` before `bash build.sh`). Path has no spaces; make imports it from env.
4. Merge only together with the W3 kernel glue: the link will be undefined until `hakios.apollo_lx.c` (`apollo_lx_os_*`), `hakios.apollo_pcie.c` (`apollo_wifi_*`), `hakios.apollo_qrtr.c` + `hakios.qmi.c` (`hakios_qmi_*`, `qmi_*`) and the 12 libc/kernel symbols are in the kernel.

Alternative (no binary in git): rerun both scripts on the macOS runner with Xcode clang and Apple `ld64` (e.g. symlink `xnu-deps/host/bin/ld64` to `$(xcrun -f ld)`; `llvm-nm` from `brew install llvm` or `xcrun`), providing the 13 `bsd/sys/hakios*.h` headers via `XNU_SRC`; 410 MB downloads. On Linux the recipe in §2 is exactly what succeeded. HakiOS keeps both `ath11k.o` and `ath11k-apollo.o` in the same `HAKIOS_OBJECTS` list — we only need the apollo one.

## 5. Files

| path | what |
|---|---|
| `/root/work/w3/ath11k-apollo.o` | final deliverable, 759,792 B |
| `/root/work/w3/hakios-apollo/xnu-deps/build/ath11k-apollo/out/ath11k-apollo.o` | identical build output (sha256 matches) |
| `/root/work/w3/hakios-apollo/xnu-deps/build/ath11k-apollo/out/` | `stubs.txt` (0), `undefined.txt` (55), `defined-global.txt`, `exported.txt`, `ld.err` |
| `/root/work/w3/hakios-apollo/xnu-deps/build/ath11k/` | Linux 7.0.14 + FreeBSD 15.1 trees, patches, root `ath11k.o` |
| `/root/work/w3/hakios-apollo/xnu-deps/host/bin/ld64` | wrapper to conda ld64 951.9 |
| `/root/work/w3/xnu-src/bsd/sys/` | 13 headers copied from apollo `xnu/files/bsd/sys` |
| `/root/work/w3/{root-mk2.log,apollo-mk.log,verify.sh}` | build logs + verification script |

No source patches were needed to build the object; `mk-ath11k.sh` in the checkout is self-consistent once ld64 and `XNU_SRC` are supplied.

## 5. CI link platform fix (2026-12-28 22:38)

The first CI link with this object failed in the kernel link step (run 52314171455):

    ld: building for macOS, but linking in object file built for iOS, file '.../xnu/prebuilt/ath11k-apollo.o' for architecture arm64

The object from `ld64 -r -platform_version ios 16.5 16.5` carries `LC_BUILD_VERSION platform=ios, minos=16.5`; dxb links with `-mmacosx-version-min=15.0` (`XNU_TARGET_OS_OSX`) and ld64 rejects the mixed platform. Fix: binary-patch the single `LC_BUILD_VERSION` load command (file offset 768) to `platform=macos (1), minos=15.0, sdk=15.0`; bytes are otherwise unchanged. Patched object: 759,792 B, sha256 `a3a148d60b6422c43a8c2ded85c4baffd74985c6c339a894395d51f1a2bd5a6c` (orig `98d25eca...`), committed as `xnu/prebuilt/ath11k-apollo.o`. Verified with `llvm-otool-18 -l` (platform macos, minos 15.0) and `ld64 -arch arm64 -platform_version macos 15.0 15.0 -r` relink test. Generator: `.tmp\patch_ath11k_platform.py`.
