# M10 Wi-Fi W3 — HakiOS core import report (draft `0173`)

Date: 2026-12-28. **Draft only** — `0173` is not installed in `xnu/patches/`.
Base: `/root/work/x158/xnu` (post-0172). Source: `/root/work/hakios-apollo`.
Artifacts: `.tmp/0173-sweet-wifi-w3-core.patch` (171,915 B, 4,618 lines); staging tree `/root/work/w3/xnu`.

## Import set

All 13 files below are **byte-identical** to their apollo copies (no edits, no renames). The 7 headers go to `bsd/sys/`, the 6 sources from the other locations to `bsd/dev/`.

| destination | bytes | lines | apollo origin |
|---|---:|---:|---|
| `bsd/sys/hakios.qmi.h` | 10,185 | 219 | `xnu/files/bsd/sys/hakios.qmi.h` |
| `bsd/sys/hakios.lx.h` | 6,156 | 104 | `xnu/files/bsd/sys/hakios.lx.h` |
| `bsd/sys/hakios.net.h` | 3,832 | 67 | `xnu/files/bsd/sys/hakios.net.h` |
| `bsd/sys/hakios.sta.h` | 6,127 | 122 | `xnu/files/bsd/sys/hakios.sta.h` |
| `bsd/sys/hakios.qrtr.h` | 2,389 | 49 | `xnu/files/bsd/sys/hakios.qrtr.h` |
| `bsd/sys/hakios.input.h` | 8,804 | 125 | `xnu/files/bsd/sys/hakios.input.h` |
| `bsd/sys/hakios.apollo_wifi.h` | 3,279 | 61 | `devices/mi-10t/xnu/files/bsd/sys/hakios.apollo_wifi.h` |

| destination | bytes | lines | apollo origin |
|---|---:|---:|---|
| `bsd/dev/hakios.qmi.c` | 25,300 | 963 | `xnu/files/bsd/dev/hakios.qmi.c` |
| `bsd/dev/hakios.net.c` | 14,986 | 428 | `xnu/files/bsd/dev/hakios.net.c` |
| `bsd/dev/hakios.sta.c` | 10,332 | 371 | `xnu/files/bsd/dev/hakios.sta.c` |
| `bsd/dev/hakios.apple80211.c` | 28,955 | 739 | `xnu/files/bsd/dev/hakios.apple80211.c` |
| `bsd/dev/hakios.apollo_lx.c` | 24,638 | 780 | `devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_lx.c` |
| `bsd/dev/hakios.apollo_qrtr.c` | 18,886 | 474 | `devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_qrtr.c` |
| `bsd/dev/hakios.wifi_stub.c` | 930 | 29 | **new**, authored here (`hakios_wifi_tell` stub) |

Imported total 163,869 B; with the stub 164,799 B new. `bsd/conf/files` is the only existing file edited.
Not imported (intentional): `hakios.wifi.c`, `hakios.wlfw.c`, `hakios.lx.c`, `hakios.image.c`, `hakios.input.c`, apollo `hakios.apollo_input.c` / `hakios.apollo_pcie.c` (sweet_\* replaces), and `hakios.virtio_net.c` (only referenced by `hakios.net.c`). `bsd/sys/hakios.audio.h` already in tree, untouched.

## Wiring — `bsd/conf/files`: 27,283 → 27,530 B, 660 → 667 lines

Inserted after `bsd/dev/sweet_wifi.c` (line 113), before `bsd/dev/sweet_spmi.c` (line 114):

```
+bsd/dev/hakios.net.c			standard
+bsd/dev/hakios.apple80211.c		standard
+bsd/dev/hakios.qmi.c			standard
+bsd/dev/hakios.sta.c			standard
+bsd/dev/hakios.apollo_qrtr.c		standard
+bsd/dev/hakios.apollo_lx.c		standard
+bsd/dev/hakios.wifi_stub.c		standard
```

Apollo's `bsd/conf/files` has 9 core hakios sources (input, net, apple80211, wifi, image, qmi, wlfw, lx, sta); we take net/apple80211/qmi/sta and add the device-side qrtr/lx + stub in place of the skipped ones. No other conf edits are part of the core set: apollo's `bsd/kern/bsd_init.c` edits are for input/audio (no wifi/net call), and `bsd/conf/files.arm64`, `osfmk/conf/files.arm64`, `iokit/conf/files` only gain unrelated loader/input/gic/wlan pieces. `bsd/kern/bsd_init.c` is therefore unchanged; **no init caller is added** (apollo's only calls were `hakios.input.c:223 hakios_net_init()`, `:225 hakios_wifi_init()` — both skipped).

## Stub — `bsd/dev/hakios.wifi_stub.c` (29 lines)

Defines `int hakios_wifi_tell(const char *format, ...)` matching `hakios.input.h:85` (`__printflike(1, 2)`; apollo definition `hakios.wifi.c:276`). Formats into a 400-byte buffer with `vsnprintf`, prints via `printf("%s", line)`, returns 0. Unlike apollo it does not call `loader_log_putc` (no linkable provider here). Called at `hakios.sta.c:181,186` (out-of-memory / no-thread error paths). No state, no other symbols.

## Review — compile/adaptation notes

- No edits to imported sources. All 103 `#include <...>` targets resolve in x158 **except** 7 host-test headers (`string.h`, `errno.h`, `pthread.h`, `stdio.h`, `stdlib.h`, `time.h`) inside `hakios.qmi.c`'s `#else` branch (lines 108–195) — dead under `KERNEL`. All kernel-branch headers exist; `<sys/hakios.apollo_wifi.h>` resolves because the header is placed at `bsd/sys/`.
- Conditionals: `hakios.qmi.c:27 #ifdef KERNEL … :108 #else … :195 #endif` is the only branch in the 6 sources. Header guards plus `#ifdef KERNEL` at `hakios.net.h:24`, `hakios.sta.h:96`, `hakios.input.h:38`; `#ifndef AF_QIPCRTR`, `#ifndef HAKIOS_QMI_JIFFIES_TO_MS`, `#ifndef HAKIOS_QMI_NO_KERNEL_CONNECT` in `hakios.qmi.h`. No `#if CONFIG_*`, no `#if 0`.
- `kernel_connect` (from `hakios.qmi.h`) is a `static inline` there, not an external; nothing missing there.
- No duplicate globals with x158 / `sweet_wifi.c`: the import adds 73 non-static definitions, none present in x158; `sweet_wifi.c` exports only `sweet_wifi_init`; no x158 file declares these names. No `#if CONFIG_*`-driven sweet interactions found.

## Still undefined (all link-time, unless noted) — not stubbed

| group | symbol | sites |
|---|---|---|
| apollo Wi-Fi glue | `apollo_wifi_dma_map` | `apollo_lx.c:132` |
|  | `apollo_wifi_msi` | `apollo_lx.c:640` |
|  | `apollo_wifi_intid` | `apollo_lx.c:643,669,675,683,693,724,725,734` |
|  | `apollo_ipcr_send` | `apollo_qrtr.c:131` |
|  | `apollo_ipcr_set_receive` | `apollo_qrtr.c:468` |
| image loader | `hakios_image_file` | `apollo_lx.c:39,341,420` |
| GICv3 SPI | `gic_v3_spi_attach` | `apollo_lx.c:575,669` |
|  | `gic_v3_spi_mask` | `apollo_lx.c:576,598,675,693,724` |
|  | `gic_v3_spi_unmask` | `apollo_lx.c:577,683` |
|  | `gic_v3_spi_detach` | `apollo_lx.c:578,725` |
|  | `gic_v3_spi_count` | `apollo_lx.c:579,734` |
| console | `loader_log_putc` | `apollo_lx.c:38,53`; `apollo_qrtr.c:42,56` |
| skipped modules | `HakiosWLANStart` | `net.c:37` (decl), `:411` |
|  | `hakios_virtio_net_init` | `net.c:427` |

Providers: `apollo_wifi_*`/`apollo_ipcr_*` were in skipped `hakios.apollo_pcie.c` (w3-ipcr-port, 0175, to export them); `hakios_image_file` in `hakios.image.c:167`; GICv3 SPI (declared `apollo_lx.c:575-579`, e.g. `extern kern_return_t gic_v3_spi_attach(uint32_t intid, bool edge, void (*handler)(void *context, uint32_t intid), void *context);`; others `void f(uint32_t)`, `count` returns `uint64_t`) expected from w3-gic-spi / `osfmk/arm64/gic_v3_irq.c`; `loader_log_putc` has no global provider in x158 or the apollo checkout (only file-static copies in `sweet_sound.c:102`, `sweet_audio.c:36`, `sweet_mic.c:110`); `HakiosWLANStart` has no provider in apollo (comment points at `iokit/Kernel/hakios.wlan.cpp`); `hakios_virtio_net_init` is in skipped `hakios.virtio_net.c:283`.
**Not undefined:** `apollo_lx_start/stop/prepare/transmit` have weak defaults at `apollo_lx.c:757–780` (ENODEV `{}`/`0`/ENODEV), overridable by the ath11k object; `apollo_lx_reserve` and `apollo_lx_net_early` are defined here.
No caller currently exists for `hakios_net_init()`/`hakios_net_attach()` — 0173 alone does not bring up en0; `HakiosWLANStart` is called only from `hakios_net_attach`'s wireless branch.

## Dead / conditional code

- `hakios.qmi.c:108–195` host-test branch (pthread/calloc/clock_gettime) is compiled out under `KERNEL`.
- Weak `apollo_lx_{start,stop,prepare,transmit}` fallbacks are live only until the strong ath11k objects are linked.
- `hakios.input.h` declares many `hakios_*` helpers from skipped modules (wifi, input, image); declarations only, no link impact. `hakios.net.c:37` `HakiosWLANStart` and `:427` `hakios_virtio_net_init` are unconditional link references even if never executed.

## Patch / apply evidence

- 171,915 B, 4,618 lines, 15 `diff --git` sections (1 modify + 14 new); all labels `a/bsd/...` / `b/bsd/...` (no `xnu/` prefix), new files use `new file mode 100644` + `--- /dev/null`.
- On a fresh copy of x158 (`/root/work/w3/chk`): `patch -p1 --dry-run` rc 0 (15 files), `patch -p1` rc 0, resulting tree == staging (`diff -rq` clean). In a fresh git-init copy, `git apply --check` and `git apply` both OK.

## Next steps

1. w3-ipcr-port (0175, **draft ready** `.tmp/0175-sweet-wifi-w3-ipcr.patch`): exports all 8 IPCR/PCIe glue symbols in `sweet_wifi.c` and orchestrates `sweet_wifi=6` in apollo order — early `apollo_lx_reserve(64<<20)` + `apollo_lx_net_early()`, then after W2c success `apollo_qrtr_init()` → `apollo_lx_prepare()` → `apollo_lx_start()`; it does not define `apollo_wifi_power_up/down` (no callers here); shutdown `apollo_wifi_quiesce()` still open.
2. w3-gic-spi (0174): provide the 5 `gic_v3_spi_*` symbols with the signatures above; its header is `osfmk/arm64/gic_v3_irq.h` (not root `arm64/`).
3. Provider for `hakios_image_file` (firmware read: `fw/`, `wifi_bdf_phone=1` mapping); global `loader_log_putc`; decide `HakiosWLANStart` bridge and `hakios_virtio_net_init` (likely no-op).
4. Add an init call site once a caller is chosen (`bsd_init` or sweet_wifi); 0173 alone links only after the symbols above exist.
5. macOS build/link, then device W3 test; expect `en0` from `hakios_net_attach` + QRTR/QMI logs.
6. Rebase alert: 0173 inserts at `bsd/conf/files` around `sweet_wifi.c`/`sweet_spmi.c`; later patches touching those lines may conflict.

Cross-check (w3-ipcr-port): `0173+0174+0175` apply cleanly in sequence on a fresh x158 copy at `/root/work/w3/ipcr/chkall`; 0175's `sweet_wifi.c` syntax-checks against the real `hakios.apollo_wifi.h` (only 3 pre-existing ucred warnings).
