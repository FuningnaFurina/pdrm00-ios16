# M10 Wi-Fi W3 gap survey — PDRM00 / QCA6390 (2026-12-28)

Read-only survey of our repo + `/root/work/x158/xnu` against `/root/work/hakios-apollo` (full checkout) and `/root/work/hakios/src` (older core copy). Nothing changed except this note.

## 0. Bottom line

- Our tree has W1–W2c `sweet_wifi` only; W3 prerequisites are almost all absent: only `bsd/sys/hakios.audio.h` exists, no QMI/QRTR/LX/net/sta/Apple80211 headers or sources, no LinuxKPI, no GIC SPI helpers, no HakiOS image/APFS provider, no `ath11k-apollo.o`.
- Real import set: **7 headers + 2 apollo glue `.c` + 4 core `.c`** (`hakios.qmi/net/sta/apple80211`) + a tiny `hakios_wifi_tell()` stub + a firmware/network-data adapter. Skip `hakios.wifi.c` (193 KB), `hakios.wlfw.c`, `hakios.lx.c`, and `apollo_pcie.c`'s board bring-up; reuse our W1–W2c PCIe/SMMU/MSI code through the adapters `apollo_lx.c`/`apollo_qrtr.c` call.
- Biggest blockers: (1) W2c MHI M0/BHIe AMSS still unproven — IPCR rides on it; (2) no `ath11k-apollo.o` exists in the checkout, must build/fetch it; (3) GICv3 SPI layer absent; (4) `apollo_lx.c` firmware/network loader cannot use `hakios.image.c` as-is (APFS + mdev helpers absent); (5) CI only stages `xnu/patches/*.patch`/`*.sh` — there is no side-file or binary-object hook yet.

## 1. What exists in our tree

| Check requested | Finding |
|---|---|
| `bsd/sys/hakios.qmi.h` / `.c`, `hakios.lx.h` / `.c` | **Absent.** Only `bsd/sys/hakios.audio.h` exists under `bsd/sys/hakios.*`; no `bsd/dev/hakios.*` either. |
| LinuxKPI / FreeBSD compat headers | **Absent.** No `linuxkpi`/`lkpi_` compat sources (only a `sweet_fdt.c` test string mentioning freebsd). |
| `os_ref` | `os_ref.h` absent, but inline `os_ref_init/retain/release/...` API exists in `libkern/os/refcnt.h:98-124` (standard Apple XNU). Probably ABI-ok for the object; verify only if link/run fails. |
| `ifnet` / BSD networking KPI | **Present:** `bsd/net/kpi_interface.h`, `bsd/sys/kpi_mbuf.h`, `bsd/sys/kern_event.h` + `bsd/kern/kern_event.c`, `bsd/kern/kpi_socket.c`. `kpi_interface.h:3381` only *mentions* IO80211Family in a comment. |
| IO80211 / Apple80211 / IO80211Controller / IO80211Interface | **No classes/sources.** HakiOS does not need them: `hakios.apple80211.c` answers `SIOCGA80211`/`SIOCSA80211` socket ioctls in-kernel (constants defined locally at `hakios.apple80211.c:47-48`; `hakios.net.c:266` routes ioctls to `hakios_apple80211_ioctl`). |
| `hakios_` symbols | None in our kernel. Only `hakios.audio.h` types (`struct hakios_audio_volume`, `hakios_apr_events_t`) and sweet audio references. |
| `gic_v3_spi_attach` family | **Absent** from our `osfmk/arm64`. HakiOS supplies it via `xnu/hakios.patch`: new file `osfmk/arm64/gic_v3_irq.c` (patch line 2795), `GENERIC_GIC_V3_IRQ` config + `gic_v3_irq_cpu_init()` hook (lines 3148-3188). `apollo_lx.c:575-579` externs it and uses attach/mask/unmask/detach/count at 669/675/683/693/724/734. |
| callout / kpi infra | No `callout.h` / `kern_timeout` infra; core stack uses only threads, locks, `msleep`, `thread_wakeup`, `kern_event` (all present). Not required unless importing `hakios.wifi.c` / `hakios.lx.c`. |
| Other helpers | `ml_io_map_unmappable`/`ml_io_unmap` (`osfmk/arm/machine_routines.h:711,721`), `thread_terminate`, `thread_set_thread_name` present. |

What W2c already gives us (`bsd/dev/sweet_wifi.c`): W1 link + BAR0/MHI/BHI look, W2b chip_prepare + BHI first stage, W2c AMSS BHIe + MHI command/event rings, MSI capability setup, and event polling (`w2c_prepare` ~2001, `w2c_ready_m0` 2081, `w2c_bhie` 2183, `mission_mode` 2227, `sweet_wifi_init` 2279). It also writes MHI channel 20/21 context words in `w2c_prepare` (~2049-2055) but **allocates no IPCR channel rings (`rbase/rp/wp/rlen`) and writes no channel doorbells for 20/21** — that is W3's first new hardware work.

Existing interrupt/network plumbing: W2c currently **polls** (`w2c_wait`) and only programs the PCIe MSI capability (`w2c_msi_setup` at 1802); no GIC SPI handler is installed yet. SMMU stream/IOVA window is already live: stream `0x1c01`, `WIFI_ADDRESSES 0xa0000000`, `WIFI_POOL_SIZE 0x10000000` (256 MB) (`sweet_wifi.c:1282-1285`), with `wsmmu_map_as`/`wsmmu_map` (~1718-1777). Boot chain: `bsd/conf/files:113` has `sweet_wifi.c`; `bsd/dev/sweet_ufs.c:668` calls `sweet_wifi_init()`.

CI note: in this checkout the XNU workflow is **not** at repo-root `.github/workflows/xnu.yml` (root only has `hal.yml`); it is at `github/pdrm00-ios16/.github/workflows/xnu.yml`. It fetches `blacktop/darwin-xnu-build` at pinned SHA, copies `xnu/patches/*.patch` and `*.sh` into `dxb/patches/`, runs `bash build.sh` on macos-15 (xnu-8796, SWEET, plain arm64), and triggers on `xnu/patches/**` only. Patches 0159–0172 exist; append 0173+ per AGENTS.md.

## 2. Apollo stack: import / adapt / skip

### 2.1 Files to import

| File(s) | Where from | Role / notes |
|---|---|---|
| `hakios.qmi.h`, `hakios.qrtr.h`, `hakios.lx.h`, `hakios.sta.h`, `hakios.net.h`, `hakios.input.h` | `/root/work/hakios-apollo/xnu/files/bsd/sys/` | QMI/QRTR/LX/net/sta/Apple80211 ABI; self-contained headers (only `stdint/stdbool`, `<sys/kpi_mbuf.h>`). |
| `hakios.apollo_wifi.h` | `.../devices/mi-10t/xnu/files/bsd/sys/` | Apollo QMI/QRTR/IPCR constants + includes; needed by both glue files. |
| `hakios.apollo_lx.c` (24.6 KB) | `.../devices/mi-10t/xnu/files/bsd/dev/` | Bridges ath11k object, station ops and net; calls `hakios_image_file`, `apollo_wifi_dma_map/msi/intid`; registers `apollo_lx_net_early()` and station ops. |
| `hakios.apollo_qrtr.c` (18.9 KB) | same | QRTR node/port transport over IPCR + QMI; `apollo_qrtr_init()` calls `hakios_qmi_set_transport(&qrtr_ops)`; uses `apollo_ipcr_send/set_receive`. |
| `hakios.qmi.c` (25.3 KB) | `/root/work/hakios-apollo/xnu/files/bsd/dev/` | Shared QMI-over-QRTR core: encode/decode, `qmi_handle_*`, `hakios_qmi_set_transport` (line 612), `hakios_qmi_txn_wait_ms`. `hakios.qmi.c` is **not** in `/root/work/hakios/src/`. |
| `hakios.net.c` (15.0 KB) | same | `ifnet` bridge; `hakios_net_attach` (333), `hakios_net_input` (204), `hakios_net_link_state` (305); `hakios_net_init()` (423) only starts virtio-net — not required for apollo. |
| `hakios.sta.c` (10.3 KB) | same | Station state machine: scan/join/power; `hakios_sta_attach` (162), `ask_*`; calls `hakios_apple80211_event`. |
| `hakios.apple80211.c` (29.0 KB) | same | In-kernel Apple80211 ioctl + events for wifid; `hakios_apple80211_ioctl` (714), `hakios_apple80211_event` (618). |
| `ath11k-apollo.o` (built) | generated by `tools/mk-ath11k.sh`; see §3 | Not present in checkout or `/root/work`; exports only `_apollo_lx_prepare/start/stop/transmit`, expects `apollo_lx_os_*` + `qmi_*`/`hakios_qmi_*` from kernel. |

Header `bsd/sys/hakios.lx.h` includes `"hakios.sta.h"` (relative), so all 7 must land together in `bsd/sys/`.

### 2.2 Hooks that must be adapted (do not import apollo PCIe/power code)

`apollo_lx.c`/`apollo_qrtr.c` call into `apollo_pcie.c`; our W3 glue must provide equivalents using W2c:

- `apollo_wifi_dma_map(void *cached, size_t size, uint64_t *iova)` (`apollo_lx.c:132`) → map via our `wsmmu_map`/`wsmmu_map_as` in the existing 256 MB window.
- `apollo_wifi_msi(uint64_t address, uint32_t data)` (`:640`) → reuse W2c's MSI doorbell setup; program address/data once (maybe from ctrl page already prepared).
- `apollo_wifi_intid(unsigned vector)` (`:643`, `:669`...) → our GIC SPI base + vector.
- `apollo_ipcr_send` / `apollo_ipcr_set_receive` (used by `apollo_qrtr.c`) → implement IPCR over MHI channels 20/21 + event rings, using W2c's configured contexts.
- `apollo_lx_reserve(64 MB)` called at init (`apollo_pcie.c:3796`) and `apollo_lx_os_alloc/free` → either adapt `apollo_lx.c`'s pool reserve to our wsmmu window or keep Apollo's pool but map it through our SMMU; **do not enable a second SMMU stream**.
- `hakios_image_file("fw", name, &len, ...)` (`apollo_lx.c:39,341,420`) → replace with our provider (§2.4).
- `hakios_wifi_tell(...)` (`hakios.sta.c:181,186`; declared `hakios.input.h:85`, defined `hakios.wifi.c:276`) → implement a trivial `printf`-style stub if `hakios.wifi.c` is not imported.

Boot sequence to mirror (from `apollo_pcie.c:3664-3686, 3792-3805`): init: reserve pool + `apollo_lx_net_early()`; thread: W1→W2c → `apollo_qrtr_init()` → `apollo_lx_prepare()` → `apollo_lx_start()` → join from `fw/network` if present. `apollo_lx_net_early()` only makes `en0` when `wifi_station=1` and `wifi_mac=`/radio address is set (`apollo_lx.c:548-555`).

### 2.3 Skip (not needed)

- `hakios.wifi.c` (190 KB), `hakios.wlfw.c` (23.7 KB), `hakios.lx.c` (15.5 KB): redwood/WCN6750 bus + firmware stack. Core net/sta/apple80211/qmi have no references to them except `hakios_wifi_tell` (log only). `hakios.lx.c` is replaced by `apollo_lx.c`; `hakios.wifi.c` replaced by `ath11k-apollo.o`.
- `hakios.apollo_pcie.c` (49 KB): Mi 10T GPIO/regulator/PCIe/clock/reset/BHI/AMSS/power + 64 MB reservation. Reuse only its IPCR/MSI/DMA logic ideas; our W1–W2c already owns this.
- `hakios.image.c` (187 lines): do **not** import as-is. It includes `<miscfs/apfs/apfs_lib.h>` (absent in our tree) and calls `mdevlookup`/`mdevgetkernelrange`/`apfs_file` to read `fw/<name>` from APFS; we have no APFS parser in our tree. Replace with our provider.
- `hakios.input.c`, `apollo_input.h`, `apollo_audio.h`, `hakios.virtio_*`: not referenced by the needed files; `hakios.input.h` itself is just type/prototype declarations and is kept. (Confirm before deleting any `apollo_input*` symbols if `apollo_pcie.c`-derived code is reused.)

### 2.4 Firmware and network data

- PDRM00 blobs are already in repo `research/fw-pdrm00/wifi/` (34 files): `amss20.bin` 4,372,624 B, `m3.bin` 266,684 B, `board-2.bin` 231,980 B, `bdwlan.elf` + `.e01..e1a` + `.e25` (57,932 B each), `Data.msc` 650,488 B, `odm/regdb.bin`, `odm/bdwlan*.elf`; provenance in `notes/M10-firmware-source.md`. `amss20.bin` is already embedded (split header) as `sweet_wifi_amss_full` for W2c.
- `apollo_lx.c` requests firmware by basename via `hakios_image_file("fw", last, ...)` and reads network credentials from `fw/network` (SSID line 1, passphrase line 2). HakiOS maps this to APFS `fw/`; we need an embedded-blob lookup table (or a small generated `fw` table) serving at least `amss20.bin`/`amss.bin`, `m3.bin`, `board-2.bin`/`board.bin`, `bdwlan.elf`/`bdwlan.eXX` (or `bd_j3s.elf`), `Data.msc`, `regdb.bin`. Keep `wifi_bdf_phone` semantics in mind: with it set, `apollo_lx.c:320-330` drops `board-2.bin` and maps `board.bin` → `bd_j3s.elf` (Mi 10T); on PDRM00 choose our own `bdwlan.elf`/board-2 mapping instead.
- Network credentials: provide `fw/network` equivalent via boot arg or embedded/generated data; `wifi_station=1` + `wifi_mac=` are separate boot args consumed by `apollo_lx.c`.

## 3. Build glue: producing and linking `ath11k-apollo.o`

- **Object is absent.** Neither `/root/work/hakios-apollo` nor `/root/work` contains `ath11k-apollo.o`, `ath11k-apollo`, or `xnu-deps/`. `devices/mi-10t/README.md:161,187` and `xnu-build.sh:11` say `devices/mi-10t/tools/mk-ath11k.sh` builds it into `xnu-deps/build/ath11k-apollo/out/ath11k-apollo.o`, which `xnu-build.sh` links when present. So W3 needs to run the build or vendor the object; the script's `-exported_symbols_list` keeps only `_apollo_lx_prepare/start/stop/transmit` global.
- `devices/mi-10t/tools/mk-ath11k.sh`: sources root `tools/mk-ath11k.sh`, which fetches/prepares Linux 7.0.14 + FreeBSD 15.1-RELEASE LinuxKPI into `xnu-deps/build/ath11k/{src,freebsd,gen}`; compiles ath11k for QCA6390 with `clang -target arm64-apple-ios16.5 -mkernel -mgeneral-regs-only -O2 -std=gnu17 -include apollo_prefix.h`; DRIVER includes core hal/qmi/ce/hw/fw/htc/wmi/mac/reg/peer/dp/* hal_rx/hal_tx/dbring/p2p; SHARED `lx_base lx_80211 lx_wpa`; uses `lx_bus_pci.c` (not ahb/pci/pcic/mhi); links `ld64 -r -arch arm64` with generated stubs and `-exported_symbols_list` (only 4 `apollo_lx_*` exports); patches QMI DDR range/alignment; private 64 MB pool. Requires `bsd/sys/hakios.lx.h` & `hakios.qmi.h` present while compiling; check toolchain (`curl tar xz sha256sum patch awk clang ld64`).
- **Link in kernel:** HakiOS's `xnu-build.sh` links the object when present; our xnu-8796 build has `makedefs/MakeInc.def:863` `LD_KERNEL_ARCHIVES = $(LDFLAGS_KERNEL_SDK) -lfirehose_kernel` and no HakiOS variable. New patch should add e.g. `HAKIOS_OBJECTS` variable + append `$(HAKIOS_OBJECTS)` to `LD_KERNEL_ARCHIVES`, then place `ath11k-apollo.o` in build tree. Because the object is already `arm64` Mach-O relocatable (SWEET kernel is plain arm64), `ld64` should accept it; verify undefined symbols against `_apollo_lx_os_*`/`qmi_*` implementations and the 4 exported symbols.
- **CI integration:** our `github/pdrm00-ios16/.github/workflows/xnu.yml` copies only `xnu/patches/*.patch` and `*.sh` into `dxb/patches/`. Options: (a) embed object via a git binary patch like 0171 (which already embeds ~22 MB firmware) — keeps patch-only workflow but transaction size huge; (b) add workflow step to fetch/copy a repo-stored or release-hosted `ath11k-apollo.o`, export its path, and add a small patch that references `$(HAKIOS_OBJECTS)`; watch path trigger (`xnu/patches/**` only) and trigger/artifact availability. Prefer deterministic vendoring or a build-from-pinned-sources step.

## 4. Biggest blockers / risks (ranked)

1. **W2c not finished**: MHI M0 + BHIe AMSS is the base for IPCR/QRTR. If W2c cannot reliably reach AMSS/M0, W3 cannot start. Also W2c currently configures no rings/doorbells for channel 20/21 and does not enable GIC SPI interrupts; W3 must add those before any QMI reply can arrive.
2. **No prebuilt object / toolchain provenance**: no `xnu-deps` or `.o` in checkout; build needs LinuxKPI sources (Linux 7.0.14, FreeBSD 15.1), clang/ld64 cross-link, patches, and time/network. Need record exact versions/commit + checked-in hash for reproducibility.
3. **GICv3 SPI support missing**: `apollo_lx.c` depends on `gic_v3_spi_attach/mask/unmask/detach/count`; our tree lacks `osfmk/arm64/gic_v3_irq.c`/`GENERIC_GIC_V3_IRQ`. Must port from `hakios.patch` and validate INTID base/edge handling for PDRM00 (do not trust Mi 10T's 800+vector blindly; map via `apollo_wifi_intid`).
4. **Firmware/network loader mismatch**: cannot use `hakios.image.c` (APFS/mdev absent). Must build a provider for PDRM00 `fw/` files and credentials; missing any requested file (e.g. `m3.bin`, `board-2.bin`, `bdwlan.*`, `Data.msc`) makes `apollo_lx_prepare` fail. Also PDRM00 vs Mi 10T board-data mapping differs (`bd_j3s.elf` assumption).
5. **DMA/SMMU integration**: apollo's 64 MB pool + `apollo_wifi_dma_map` assumed one mapping model; our W2c already has a 256 MB SMMU window at `0xa0000000`. Double-reserving or mapping uncached/cached inconsistently can corrupt rings or leave chip faults. Reuse the W2c stream and map pool pages correctly; check cache maintenance.
6. **ABI/API drift**: headers must match the object build (`hakios.lx.h`, `hakios.qmi.h`); xnu-8796 vs HakiOS base may differ in `ifnet` KPI, `os_ref`, `PE_parse_boot_argn`; `hakios_wifi_tell` unresolved unless stubbed; `hakios.net.c` calls `ifnet_*` KPI that must be verified at compile/link time. CI binary delivery may violate patch-only flow.
7. **Integration ordering**: `apollo_lx_net_early()` must run early enough for iOS's Wi-Fi side; if called too late, wifid misses `en0`. `apollo_lx_reserve(64 MB)` must occur while large contiguous memory is still available.

## 5. Concrete W3 next-step checklist

- [ ] **W3.0 W2c closure**: on-device confirm `sweet_wifi=5` prints BHIe AMSS + MHI M0 (`sweet wifi: W2c DONE`); verify MHI event ring status and stable MSI doorbell. Fix W2c first if not stable.
- [ ] **W3.1 IPCR plumbing** (in `sweet_wifi.c` or new glue): allocate TX/RX rings for MHI channels 20/21, program their `rbase/rlen/rp/wp`, ring channel doorbells; add event-ring decode for channel-20/21 events and an `apollo_ipcr_send`/`apollo_ipcr_set_receive` adapter. Keep polling first, then add GIC SPI when stable.
- [ ] **W3.2 Import headers + core** (new patch `0173-*.patch`): copy 7 headers to `bsd/sys/`; copy `hakios.qmi.c`, `hakios.net.c`, `hakios.sta.c`, `hakios.apple80211.c` to `bsd/dev/`; add them + `hakios.apollo_lx.c` + `hakios.apollo_qrtr.c` to `bsd/conf/files`; add `hakios_wifi_tell()` stub. Compile-test on CI/buildtree before wiring runtime.
- [ ] **W3.3 GIC + seams**: port `osfmk/arm64/gic_v3_irq.c` + `GENERIC_GIC_V3_IRQ` config from `hakios.patch`; implement `apollo_wifi_dma_map/msi/intid` against W2c's wsmmu/MSI; adapt/replace `apollo_lx_reserve` to our 256 MB window; wire the GIC SPI attach/mask/unmask/detach/count handlers for `LX_VECTORS`.
- [ ] **W3.4 Firmware provider**: implement `hakios_image_file("fw", ...)` table from `research/fw-pdrm00/wifi/` (embed blobs or generated header; `amss20.bin` already embedded); add `fw/network` equivalent (boot args or generated data); handle PDRM00 `board-2.bin`/`bdwlan.*` names instead of `bd_j3s.elf`.
- [ ] **W3.5 Build object**: on WSL/Linux run `devices/mi-10t/tools/mk-ath11k.sh` (or reproduce exact root script steps); record versions/hashes; verify `llvm-nm` exported symbols (only 4 `_apollo_lx_*`) and undefined `apollo_lx_os_*`/`qmi_*` covered; store in repo/release; update CI (`xnu.yml` + `MakeInc.def` link hook) to stage and link it.
- [ ] **W3.6 Boot wiring**: extend `sweet_wifi_init`/thread for stage ≥6 (or `wifi_station` boot arg): call `apollo_lx_net_early()` early, then after W2c success `apollo_qrtr_init()` → `apollo_lx_prepare()` → `apollo_lx_start()`; verify HELLO/QMI exchanges in logs, then scan/join via `wifi_station=1`/`wifi_mac=`/credentials.
- [ ] **W3.7 Test ladder**: QRTR HELLO → QMI service discovery → firmware request sequence (`amss20`, `m3`, board, `Data.msc`) → ath11k `prepare/start` → scan (`hakios_apple80211` ioctl) → join + ping → suspend/resume and link-down cleanup (`apollo_lx_stop`, `hakios_sta_lost`).
