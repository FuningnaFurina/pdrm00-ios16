# M10 Wi-Fi W2c diff review — why MHI never became READY

Date: 2026-12-28. Read-only review; no source files edited.
- Apollo ref: `/root/work/hakios-apollo/devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_pcie.c` (3810 lines; same as `research/ref-hakios-apollo/...`).
- Ours: `/root/work/x158/xnu/bsd/dev/sweet_wifi.c` (same bytes as `research/wifi-gen/sweet_wifi.c`). It is now **2324 lines**: the PCIe-only MSI port (`w2c_msi_setup`, 0172) was applied while this review ran.
- The tested log `logs/serial-root29w7.txt` is from the earlier **2240-line build with no MSI code anywhere**. Line refs below are the current 2324-line tree unless marked 0171.

## Bottom line (ranked)

1. **Rank 1 (very likely root cause): MSI was never enabled in the endpoint before BHI in 0171.** The T970 QCA6390 bring-up hit the identical signature — PBL rejects the SBL ~300 ms after reading it, with `BHI_ERRCODE 0xef0e0003`, `BHI_STATUS 0xffffffff`, EE stays PBL, MHI never READY — and fixed it by enabling MSI in PCI config to a target inside the mapped IOVA window before BHI. Our 51 ms "BHI success" is PBL accepting the image; the later error means the SBL did not start. 0172 implements exactly that fix.
2. **Rank 2 (secondary, cheap to match): all `sweet_wifi_hold()` pauses are 0 ms** because `sweet_wifi_pause` was absent; apollo defaults `apollo_wifi_pause=3000`. Not a substitute for MSI, and apollo has no pause after BHI either, but run with `sweet_wifi_pause=3000` for an apples-to-apples working configuration and readable serial markers.
3. **Rank 3 (diagnostics, not the READY cause): `w2c_rddm_prepare()` is not ported/called, and the 5 s watch does not log `BHI_STATUS`/`BHI_ERRCODE` transitions**, so the ~300 ms rejection is invisible until the final dump. RDDM arming happens *after* READY in apollo, so it cannot explain failure to reach READY.
4. **Not causes:** SMMU FSR `0x400` is not a fault (see below); link/config space are alive; firmware bytes are accepted; DMA mapping flags and cache ops match apollo; `w2c.msi_cap` semantics are fine.

Key log anchors (`logs/serial-root29w7.txt`):
```
:399  W2b prep DONE
:408  the chip took the first stage after 51 ms: BHI status 0xae9ef6b1
:411  after 5 s: EE 0 (PBL), MHI state 0, BHI status 0xffffffff
:704  final: PCI command/status 0x100006, link up, port debug 0x8000010
:705  final: MHI status 0 control 0, BHI status 0xffffffff, error 0xef0e0003
:706  SMMU global 0 (stream 0); context 4 FSR 0x400, address 0x1ccfea455aadb, syndrome 0x60478, sctlr 0x127
:707  W2c failed
```
External corroboration (different SM8250 board, same QCA6390; treat as strong evidence, not proof for PDRM00):
`https://raw.githubusercontent.com/rui12366B/UniXNU-gts7xlwifi/88b34f97100a01aab4ea6b86dc9c748b2114c382/docs/wifi-sources.md`
— its PBL-rejection section says the PBL needs MSI enabled in the endpoint capability (a target inside the mapped IOVA window) before BHI, reports `BHI_STATUS 0xffffffff` as error state 3 in bits [31:30] (not a dead link, since ERRCODE reads correctly), and describes `0xef0e0003` as the rejection code. It also notes MAIR Normal-NC was fine for its RAM MSI target.

## Q2 — `w2c_msi_setup()`: what is essential? (apollo 1949-2023; ours 1801-1866)

Apollo order: (1) walk PCI cap list from `conf+0x34`; (2) read Message Control, require `1<<MMC >= 3`, clamp MMC to 2; (3) `wsmmu_map_as(0, 0x17a10000, 4096, WIFI_PTE|PTE_DEVICE, &iova)`; (4) `address = iova + 0x40`; (5) **three `gic_v3_spi_attach(800+n, ...)` calls; if any fails, detach and return false without touching PCI MSI config**; (6) write MSI addr low/high, data `800`, mask `0` if per-vector masking; PCI command `|= 1<<10` (INTx off); Message Control `= (MMC<<4)|enable`; `w2c.msi_cap=cap`.

- **Essential before BHI:** the PCI MSI capability is actually enabled with address/data pointing inside the endpoint's SMMU-mapped IOVA window. That needs the doorbell page mapped (here as Device memory; T970 used Normal-NC RAM successfully) and the config writes done. `msi_attached`/`msi_on` are only for interrupt delivery and blocking waits.
- **GIC attach is not needed for the PBL gate** and skipping it cannot by itself stop SBL from running: an MSI is a posted memory write with no acknowledgement; if the GIC SPI is not enabled, the write is merely ignored. With polling, no GIC handler is required. What would break without the SMMU page mapping is the MSI write itself (translation fault), so that mapping must stay.
- **`chip_prep`:** apollo's `static uint32_t chip_prep` (line 1117) is boot-arg `apollo_wifi_prep`, default `stage >= 4` (3578-3579). With `apollo_wifi=5`, `chip_prep=1`; `first_stage()` then calls `w2c_msi_setup()` (1573-1576) and `mission_mode()` retries only if `!w2c.msi_attached`. Our port has no `chip_prep` variable; `sweet_wifi_init` calls `chip_prepare()` unconditionally for stage >= 3 (2304), before `first_stage()` (2307). Serial `:399 W2b prep DONE` proves it ran, so our unconditional call in `first_stage()` (1526) is the correct equivalent.
- **0172 review:** looks faithful for our constraint. It early-returns if `w2c.msi_cap != 0`; walks the cap list; maps the doorbell page; programs addr/data/MMC/enable and INTx disable; if any early step fails, `msi_cap` remains 0 and `mission_mode()` retries (2236-2237). No GIC attach, so `msi_on` is absent and waits stay polling sleeps. Two non-blocking notes: `msi_cap` is set just before the final config write (fine unless that write faults), and `w2c.msi_cap` doubles as "already configured" in the guard.
- **Fallback if 0172 still fails:** try an MSI target in a normal SMMU-mapped RAM/scratch page inside the Wi-Fi IOVA arena (as T970 did), since we cannot attach GIC SPIs; or enable GIC SPI 800-802 out-of-band. Also verify the programmed MSI control/address read back as expected (0172 logs this).

## Q1 — functional diff vs apollo (besides polling/MSI/RDDM omissions)

**W2b `first_stage()` (apollo 1513-1657; ours 1482-1598)**
- Prep: apollo verifies `if (chip_prep && !chip_prepare())` inline and dumps on failure; ours prepares earlier in init (equivalent, see above).
- Image: apollo reads `fw/amss.bin` from disk and checks size; ours copies embedded first 512 KiB (`sweet_wifi_amss_first_stage`). Both memcpy 0x80000, invalidate 64-byte lines, `dsb`. Bytes are the same `amss20.bin[0:0x80000]` (hash checked earlier).
- Holds: apollo `w2b_pause_ms` default 3000 at 1579; ours `sweet_wifi_hold_ms` default 0 at 1529. All our hold sites (1074, 1093, 1365, 1439, 1472, 1529, 1848, 2127, 2153, 2196) are no-ops as tested.
- Diagnostics: apollo calls `diag_poll()` inside the 20 s and 5 s loops and does `wifi_final_dump("W2b: no answer")` on timeout; ours has no diag module and just returns false. Not causal.
- `wsmmu_faults(&told)`: apollo keeps one `told` for the whole stage; ours declares `bool told=false` inside every loop iteration, so a real fault would be reprinted each 10 ms (log flood only; 0x400 is not in the mask, so nothing printed here).
- 5 s watch: both only watch EE/MHI and print the last BHI status at the end; neither reports the intermediate BHI error. Both likewise treat a first-loop `BHI_STATUS == ~0u` as "unreadable" and continue, even though all-ones is error state 3 when `BHI_ERRCODE` is valid (inherited diagnostic bug; see below).
- Success/timing/register order otherwise identical.

**W2c**
- **Identical:** `w2c_context` layout; all offsets/constants; `cache_flush`; `ctrl_alloc` (KMA flags/zero/flush); `wsmmu_*` L2/L3 PTE construction and TLBI; `mhi_write64` split; `w2c_event_log`; `w2c_prepare` (same second-ELF-at-0x80000 detection, mappings, 20/21 channel contexts, event rings, cmd ring); `w2c_ready_m0`; `w2c_bhie`; `mission_mode` flow.
- `w2c_ready_m0` (apollo 2623-2729; ours 2080-2179): identical except apollo calls `w2c_rddm_prepare()` right after `w2c_prepare()` (2664); ours omits it. Also after READY apollo arms RDDM; pre-READY behavior cannot be affected by this omission.
- `w2c_bhie` (apollo 2732-2774; ours 2182-2224): only a bounds-check constant differs — ours tests `< bar_mapped` with `BHIE_TXVECSTATUS` (0x44), apollo with `BHIE_RXVECSTATUS` (0x78). Both inside the 1 MiB window; harmless.
- `w2c_wait`: apollo blocks up to 10 ms on `w2c_wake` when `msi_on`, else `sleep_ms(10)`; ours always `sleep_ms(10)` (polling-only, equivalent).
- `mhi_write64`: apollo returns early if `wifi_link_alive` is false; ours has no link guard (link stays up here; no effect). `mhi_link` tracking absent.
- `w2c.msi_cap`: ours only. Apollo uses `msi_attached` (set only after GIC attach succeeds) for the `mission_mode` retry; ours uses `msi_cap == 0` for the same purpose. Reasonable mapping.
- `w2c_events`: ours has no `wifi_ev_lock` (single polling thread, no MSI handler), no `ipcr_event()` branch (W3), and on SYS_ERR/RDDM sets `w2c.dead` without breaking the inner ring loop immediately. Post-M0/W3 only.
- `w2c_pm_m1`: ours always writes M2; apollo first honours a held wake. `w2c_pm_m0`: apollo clears M2, calls `apollo_wifi_wake(1)`, rings event/cmd/IPCR doorbells, then `wake(0)`; ours has no `w2c_pm_m0` (on M0 just clears `w2c_m2`). Post-M0/W3, not READY.
- `mission_mode` (apollo 2777-2833; ours 2226-2276): ours drops the MSI retry predicate difference noted above; lacks `mhi_wake_hold()` on success and `wifi_mark_dead()` + `wifi_rddm_collect()` on RDDM failure. Not READY.
- `wifi_final_dump`: ours omits diag, MSI hits/GIC counters and DBI link-status print; keeps PCI/MHI/BHI/ERRCODE/SMMU. Diagnostic only.
- Low-level DMA mapping flags, cache maintenance, wsmmu PTE attributes and SMMU setup were checked and match apollo; no port bug found there.

## Q3 — other candidates, and the FSR 0x400 false lead

- **SMMU FSR `0x400` is not a fault.** `SMMU_FSR_ALL = 0xc00001fe` includes bits 31,30 and 8..1; bit 10 (0x400) is the translation-table FORMAT field (AArch64), outside the fault mask. `(0x400 & 0xc00001fe) == 0`; global SGSR is 0; so `wsmmu_faults()` correctly stays silent. Context 4 `sctlr 0x127` shows it is enabled/programmed. Do not chase this. (Same mask as apollo, so no divergence either.)
- **`w2c_rddm_prepare()` matters only for crash dumps** (apollo arms BHIe RX vector after READY, at 2664); it is not required for READY. When adding it, port `wifi_rddm_collect` too, otherwise an RDDM transition still yields no dump.
- **`w2c_ready_m0()` order** matches apollo: write BHI_INTVEC=0 → poll READY → MHI contexts/rings → request M0. Since READY never came, the MHI init never ran; missing RDDM is irrelevant to that.
- **Holds/timing:** zero holds did not stop BHI acceptance; same watch durations (20 s/5 s) as apollo. Enable `sweet_wifi_pause=3000` for parity, not as the primary fix.
- **Firmware/data:** PBL read the image, returned success, then rejected; last error is a policy/readiness error, not a download/cache fault. ELF structure at start is as expected for a full amss image; no second embedded ELF at 0x80000 (the code's fallback path is correct). Do not change firmware before testing 0172.
- **`w2c.msi_cap` semantics:** in apollo it is only "MSI cap offset once written"; the retry test uses `msi_attached`. Ours guards on `msi_cap != 0`; function got called, so semantics are consistent. It is not an error code.

## Bugs found in our port / diagnostics worth fixing (not READY-blocking)

1. Missing RDDM arm/collect (`w2c_rddm_prepare`/`wifi_rddm_collect`) — only forward declarations exist; add after READY, for post-READY crash visibility.
2. `sweet_wifi_first_stage` 5 s watch (1581-1594) should log `BHI_STATUS`/`BHI_ERRCODE` changes and decode top bits 3 as error; currently the 300 ms rejection only surfaces in the final dump.
3. Both our and apollo's first loop skip all-ones BHI_STATUS as unreadable (1560-1563); if ERRCODE is valid, treat as error state or at least print it immediately. Inherited from apollo, but misleading.
4. `told` declared inside poll loops (1542, 1583) re-arms fault spam every 10 ms; move it outside.
5. W3 gaps: no `w2c_pm_m0`, simplified `w2c_pm_m1`, no event lock / IPCR event branch, no immediate inner-loop break on dead, no wake-hold; `mission_mode` lacks RDDM collect. Fine to defer until M0 reached.
6. Diagnostic losses: no `diag_poll`/diag dump, `wifi_final_dump` lacks link/MSI state, `w2c_bhie` bounds uses TXVECSTATUS instead of RXVECSTATUS (harmless). Low priority.
7. 0172 review: no functional bug found for the pre-BHI gate; keep the early `msi_cap` guard and ensure build uses the 2324-line tree.

## Action checklist

- [ ] Build/boot 0172 (`sweet_wifi=5`, optionally `sweet_wifi_pause=3000`); confirm serial shows the `W2c: MSI capability ...` / `MSI enabled (PCIe)` lines before the BHI download.
- [ ] Expect the first stage to be accepted at ~50 ms as before, then check whether EE/MHI change to READY/M0 (~within 20 s). No `0xef0e0003` should remain.
- [ ] If READY is reached: W2c will continue with ctx init/M0/BHIe; port RDDM arm+collect before deeper debugging.
- [ ] If it still fails with `0xef0e0003`/`0xffffffff`: log BHI status+ERRCODE in the 5 s watch; verify MSI control readback; try a mapped RAM MSI target inside the IOVA arena (T970 approach) or enable GIC SPI 800-802; do not suspect SMMU FSR 0x400.
- [ ] Keep `w2c_rddm_prepare()` omission on the W3 list; it is not a READY fix.
