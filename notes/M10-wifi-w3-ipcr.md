# M10 Wi-Fi W3 — IPCR + apollo PCIe glue (draft 0175)

Status 2026-12-28: **DRAFT, syntax/object-checked, not linked and not booted.**

Patch `.tmp/0175-sweet-wifi-w3-ipcr.patch`: diff of `/root/work/x158/xnu/bsd/dev/sweet_wifi.c` (post-0172, 2324 lines) to staging
`/root/work/w3/ipcr/xnu/bsd/dev/sweet_wifi.c` (3199 lines); only that file differs from x158. 1125 diff lines, 21 hunks,
+899/−24 incl. headers, 44,453 bytes. sha256 orig `0b3d71ea17c6e3409aa2457fb84459a28fcb2fcac7357f6a633cea9a9c43b0de`
→ new `0c97a4816cac5943c9a12f7cfb2760befb80766fd222a9a5067493c564459cd7`. Labels `a/bsd/dev/sweet_wifi.c` /
`b/bsd/dev/sweet_wifi.c`; first line `diff --git a/bsd/dev/sweet_wifi.c b/bsd/dev/sweet_wifi.c`.
Tested on fresh copies of x158: `patch -p1 --dry-run`, `patch -p1`, reverse `--dry-run`, `git apply --check`, `git apply` all rc 0;
applied result `cmp`-identical to staging. Also applied cleanly on top of 0173+0174 (all three clean, `/root/work/w3/ipcr/chkall`), and
`clang -fsyntax-only` passed against the real `bsd/sys/hakios.apollo_wifi.h` and `osfmk/arm64/gic_v3_irq.h`. x158 original untouched.

## What changed in sweet_wifi.c (line numbers of the new file)

- **Includes / declarations**: `<kern/sched_prim.h>`, `<kern/thread.h>` (15–16), `<sys/hakios.apollo_wifi.h>` (23); local `extern`
  for `thread_terminate` and `gic_v3_spi_attach/mask/detach` (32–39; same 0174 prototypes, edge=true, attach enables).
- **Globals / locks** (94–105): `wifi_link_alive`, `wifi_amss`; `sweet_wifi_ev_lock`, `sweet_wifi_ipcr_tx_lock`,
  `sweet_wifi_ipcr_cmd_lock` (mtx, `sweet_wifi_lck_grp`); `sweet_wifi_chip_lock`, `sweet_wifi_wake_lock` (spin). SMMU mapping keeps
  using `sweet_wifi_tcs_lock` (wsmmu_map_as); no new map lock.
- **Quiesce** (1193–1217): clears `wifi_link_alive`/`wifi_amss`, `dsb`, `w2c_msi_mask()` before PARF/PERST; `bring_up` sets
  `wifi_link_alive = true` after `link_on()` (1262).
- **W2c struct/helpers**: w2c fields (1735–1740: `msi_address`, `msi_attached`, `msi_on`, `seen[3]`, `msi_cap`); `w2c_m2`,
  `w2c_hits[3]`, `w2c_wake` (1742–1744); `wifi_mark_dead()` (1748–1755, CAS, logs once); `mhi_write64` link gate (1845–1854);
  IPCR forward decls (1857–1862).
  - `w2c_msi_arrived()` (1865–1873): MSI handler, counts vectors 800..802, `thread_wakeup(&w2c_wake)`.
  - `w2c_wait()` (1876–1885): `assert_wait_timeout(&w2c_wake, THREAD_UNINT, 10 ms)` + `thread_block` when `msi_on`, else 10 ms poll.
  - `w2c_msi_mask()` 1888–1902, `w2c_msi_stop()` 1905–1915 (mask + detach 800..802), `w2c_msi_setup()` 1923–2002: attaches
    800..802 **edge** via 0174 first (rolls back on failure, leaves config MSI untouched → polling only), then writes MSI
    address/data/control as 0172 did and records `msi_address`/`msi_attached`/`msi_on`.
  - `w2c_pm_m0()` 2035–2057: on M0 re-rings event doorbells, command ring if `ipcr_cmd_pending()`, IPCR 20/21 doorbells when
    `ipcr_up() && chan[n].rp != chan[n].wp`, with `apollo_wifi_wake(1)/(0)`. `w2c_pm_m1()` 2059–2071: if `mhi_wake_is_held()` →
    `mhi_wake_reassert()` and skip M2.
  - `w2c_events()` 2078–2140: under `sweet_wifi_ev_lock`, calls `ipcr_event()` first, marks dead on SYS_ERR / EE=RDDM;
    `w2c_poll()` 2142–2165 also logs per-vector MSI hit counts.
- **IPCR block** (2407–3081):
  - constants 2412–2430 (`IPCR_UL 20`, `IPCR_DL 21`, elements 64, UL ring 0, DL ring 0x1000, TX 0x2000/0x4000, RX 0x6000/0x4000,
    32 RX buffers, `IPCR_PAGES` 38, cmd timeout 20 s, TX timeout 3 s); anonymous `ipcr` state struct (2432–2461).
  - doorbell/wake: `chdb_ok` 2467, `ipcr_channel_db` 2474, `apollo_wifi_wake` 2491–2511, `mhi_wake_hold` 2519–2546 (wake doorbell
    127 held, polls M0 ≤2 s), `mhi_wake_is_held` 2548, `mhi_wake_reassert` 2555, `wake_toggle` 2565.
  - `ipcr_tre` 2589, `ipcr_dl_queue` 2602, `ipcr_event` 2622 (transfer/command events + EE/RDDM), `ipcr_wait` 2679,
    `ipcr_event_thread` 2693, `ipcr_deliver_thread` 2716, `ipcr_command` 2769, `ipcr_chan_context` 2812, `ipcr_start` 2823–2909
    (alloc 38 KB, map, 2 kernel threads, chan contexts 20/21, START_CHAN, queue 32 RX buffers, set `ipcr.up`).
  - **Glue exported** 2911–3052: `apollo_ipcr_set_receive` 2911, `apollo_ipcr_send` 2920, `apollo_wifi_intid` 2981,
    `apollo_wifi_msi` 2987, `apollo_wifi_read32` 3003, `apollo_wifi_write32` 3017, `apollo_wifi_dma_map` 3033.
- **Start/init**: `sweet_wifi_w3()` 3054–3077: `ipcr_start()` → `apollo_qrtr_init()` → `apollo_lx_prepare()` → `apollo_lx_start()`;
  first error stops the sequence. `mission_mode()` 3079–3130 loops on `w2c_wait()` and calls `mhi_wake_hold()` (3127) only on
  success before W2c DONE. `sweet_wifi_init()` 3132–3199: `stage >= 6` = W3; at entry `apollo_lx_reserve(64 << 20)` +
  `apollo_lx_net_early()` (3150–3151); after `mission_mode()` success sets `wifi_amss = true` (3174), then `sweet_wifi_w3()` (3177);
  W2b/W2c failure → `w2c_msi_stop()` + `sweet_wifi_quiesce()` (3185–3192). Stages 1–5 otherwise unchanged (5 = W2c only, with wake
  hold + MSI/GIC support). Log strings say W3 / `sweet_wifi=6`.

## Apollo behavior intentionally left out / simplified

- **No power-down path**: `apollo_wifi_power_down()`, `ipcr_stopping`/RESET_CHAN teardown, thread stop/join and `mhi_wake_release()`
  are not ported. `mhi_wake_hold()` stays for the rest of the boot, IPCR threads live until reboot (one-shot cold boot; no re-probe).
  The header declares `apollo_wifi_power_up/down`; 0173 never calls them, 0175 does not define them.
- **RDDM** not ported: `wifi_rddm_collect`/`w2c_rddm_prepare` remain undefined (only 2 pre-existing `-Wunused-function` warnings);
  `wifi_mark_dead()` merely logs; RDDM events still set `wifi_dead`. **W3 failure** just logs, no teardown/quiesce.
- **Wait loop**: `w2c_wait()` sleeps on the MSI handler's `w2c_wake` with a 10 ms timeout; if MSI setup failed, it degrades to the
  10 ms poll. `w2c_poll` remains the status poller. Apollo's `apollo_wifi_thread` stage gate / `join_given` / hold pauses around
  IPCR start are kept only where already present; W3 runs synchronously in `sweet_wifi_init()` after W2c (`void` init).

## Exported symbols (defined in sweet_wifi.c, header `bsd/sys/hakios.apollo_wifi.h`)

```
int  apollo_wifi_dma_map(void *buffer, unsigned long size, unsigned long long *iova);
void apollo_wifi_wake(int on);
int  apollo_wifi_msi(unsigned long long *address, unsigned *data);
unsigned apollo_wifi_intid(unsigned vector);            /* 800 + vector */
uint32_t apollo_wifi_read32(uint32_t offset);
void apollo_wifi_write32(uint32_t offset, uint32_t value);
int  apollo_ipcr_send(const void *data, unsigned long length);
void apollo_ipcr_set_receive(void (*receive)(const void *data, unsigned long length, void *context), void *context);
```

`apollo_wifi_dma_map` maps rounded-up 4K pages into the wifi SMMU context (`ENODEV` before wsmmu.on, `ENOMEM` on map failure);
`read32/write32` require `wifi_amss && !wifi_dead && wifi_link_alive` and take `sweet_wifi_chip_lock`.

## Dependencies / assumptions

- **0173** (`hakios.apollo_wifi.h` + qrtr/lx): provides `apollo_qrtr_init`, `apollo_lx_reserve`, `apollo_lx_net_early`,
  `apollo_lx_prepare`, `apollo_lx_start` and the callers of the 8 glue symbols. `hakios.apollo_lx.c` weak fallbacks cover the lx
  entry points if the ath11k object is absent; `apollo_lx.c` itself attaches SPIs for vectors ≥3 and uses dma_map/msi/intid.
- **0174** (`gic_v3_spi_attach/mask/detach`, header `<arm64/gic_v3_irq.h>`): local externs match the 0174 prototypes (`attach`
  always enables; `mask` safe; `detach` idempotent). Only `attach`, `mask`, `detach` are referenced (no `unmask`/`count`). This file
  compiles without 0174's header.
- **Outside 0175**: ath11k object + 0173 link deps `HakiosWLANStart`, `hakios_virtio_net_init`, `hakios_image_file`, `loader_log_putc`.
- **Boot arg**: `sweet_wifi=6` selects W3; if unset nothing runs.

## Compile / link checks done (not a macOS build)

- `clang -fsyntax-only` against x158 headers + 0173's `bsd/sys/hakios.apollo_wifi.h` copy, `-ffreestanding` + stub `string.h`:
  **0 errors**; only 3 pre-existing `-Wvisibility` warnings from `osfmk/kern/thread.h:1480–1484`; with `-Wall -Wextra` only the two
  pre-existing unused-function warnings (`wifi_rddm_collect`, `w2c_rddm_prepare`); no warning from added code.
- Object compiled (`objchk.sh` in `.tmp/ipcr-scratch/`): new globals = the 8 above + existing `sweet_wifi_init`/`sweet_wifi_tcs_lock`;
  newly undefined vs original (16): 0173 `apollo_lx_net_early`, `apollo_lx_prepare`, `apollo_lx_reserve`, `apollo_lx_start`,
  `apollo_qrtr_init`; 0174 `gic_v3_spi_attach`, `gic_v3_spi_detach`, `gic_v3_spi_mask`; kernel `assert_wait_timeout`, `current_thread`,
  `kernel_thread_start`, `thread_block`, `thread_deallocate`, `thread_set_thread_name`, `thread_terminate`, `thread_wakeup_prim`.
  All kernel symbols exist in x158 (grep; `thread_terminate` is only an extern, same as `sweet_adsp.c:116`). No RDDM relocations.
- Not linked into a kernel image, no macOS SDK here, not booted. Risks: 38 KB `kmem_alloc` at W3 (post-boot fragmentation; apollo did
  the same right after M0), GICv3/0174 not yet boot-tested, `sweet_wifi_chip_lock` spin lock is taken in read32/write32 (never in the
  MSI handler); handler uses only atomics + `thread_wakeup`.

## Integration notes for the caller

1. Build with 0173 + 0174 (+ ath11k object when available); boot with `sweet_wifi=6` (stages 1–5 test W1..W2c as before).
2. Order implemented: `sweet_wifi_init()` parses stage → (stage≥6) `apollo_lx_reserve(64 MiB); apollo_lx_net_early();` → W1
   `bring_up` → W2a → W2b prep → `first_stage` (BHI image; `w2c_msi_setup`) → `mission_mode` (BHIe AMSS; M0; wake hold) →
   `wifi_amss = true` → `sweet_wifi_w3()`: `ipcr_start()` → `apollo_qrtr_init()` → `apollo_lx_prepare()` → `apollo_lx_start()`.
   Do **not** call `ipcr_start()` again elsewhere: it is idempotent (`ipcr.up` → 0).
3. `mission_mode` must stay before `wifi_amss = true` and `sweet_wifi_w3`; `ipcr_start()` requires `wifi_amss` and `w2c.chdb`.
4. Expected new dmesg: `MSI enabled (PCIe + GIC INTID 800..802)`; `sweet wifi: IPCR: ...`; `IPCR DONE: channels 20 and 21 run, 32
   receive buffers ...`; `W3: apollo_qrtr_init/lx_prepare/lx_start: 0`; `SWEET WIFI: W3 DONE`. If attach fails: `INTID ... is not
   available (...): polling only` (W2c still boots; W3 can run polled).
5. `w3-core-import` to add link deps `apollo_wifi_wake` and validate QMI/QRTR on top of these symbols.

## Next steps

- Link 0173+0174+0175 together (needs `hakios_image_file`/`loader_log_putc` etc. from the loader patches) and boot `sweet_wifi=6`; watch MSI hit counters and the QRTR handshake.
- If W3 needs power-down/RDDM later: port `apollo_wifi_power_down` (`ipcr_stopping`, RESET_CHAN, wake release, thread stop) and RDDM collection then.
- Rebase 0175 on top of lead's final 0173/0174 if either changes the header path/signature; regenerate from `/root/work/x158/xnu`.
