# M10 Wi-Fi W3 — firmware provider + missing glue stubs (draft `0176`)

Date: 2026-12-28. **Draft only** — `0176` is not installed in `xnu/patches/`.
Base: post-0173 `/root/work/w3/xnu`, copied to `/root/work/w3/fw/xnu`. Patch `.tmp/0176-sweet-wifi-fw-provider.patch` (2,101,199 B, 14,550 lines); generator `.tmp/mk0176.py`; host test `.tmp/test_0176.py`.

## Files (only these 3 changed)

- new `bsd/dev/hakios.wifi_fw.c` — 5,755 B, 159 lines: static table, lookup, the four glue exports.
- new `bsd/dev/hakios.wifi_fw_data.h` — 2,080,243 B, 14,370 lines: generated `static const` m3/BDF/regdb arrays, 24 bytes per line, source sizes + sha256 in comments.
- `bsd/conf/files` — one added line (below).

## Embedded data

| `fw/` name | source | bytes | sha256 |
|---|---|---:|---|
| `amss.bin` | `sweet_wifi_amss_full` from `bsd/dev/sweet_wifi_amss_full.h` (`SWEET_WIFI_AMSS_BYTES`); reused by `#include`, **not** re-embedded in the generated header | 4,372,624 | `6397b0d01af8de309630def086c975bbcb2775c2cdcfce033c0d66134eaa006f` |
| `m3.bin` | `research/fw-pdrm00/wifi/m3.bin` | 266,684 | `ffde756249606a38a34474f0a18d023c15e5d44953f77c6adcd28d2a8842bd49` |
| `bd_j3s.elf`, `bdwlan.elf`, `board.bin` | `research/fw-pdrm00/wifi/bdwlan.elf` — one array `hakios_wifi_bdf`; all three names return the same pointer | 57,932 | `7fdcdadb0b12b5e7e8cc5b71a7b429ed02aaf8d65edabcec2a97ad49db95e251` |
| `regdb.bin` | `research/fw-pdrm00/wifi/odm/regdb.bin` | 19,348 | `f9bc516ad0a883f38f694ff53a5856afa41704cad29bbe49422051aa0f74bc90` |

New generated data: 343,964 B (m3 266,684 + BDF 57,932 + regdb 19,348). `sweet_wifi.c` already includes the same `sweet_wifi_amss_full.h` (static const, per-TU); 0176 adds no new AMSS source bytes.
Missing names (`network`, `board-2.bin`, `firmware-2.bin`, `caldata.bin`, …) → NULL, `*size = 0`, `disk_out` untouched, one `printf("wifi fw: no fw/%s in this kernel\n", name)` per name (32-slot FNV-1a hash set under a mutex). `dir != "fw"` or NULL args → NULL, `*size = 0`, no log. Found → `*size` set and `*disk_out = 0` if `disk_out` is non-NULL. Table `hakios_wifi_fw_files[]`: `amss.bin`, `m3.bin`, `bd_j3s.elf`, `bdwlan.elf`, `board.bin`, `regdb.bin`.

## Exported symbols (exactly these four non-static)

```c
const uint8_t *hakios_image_file(const char *dir, const char *name, uint64_t *size, int *disk_out);
void loader_log_putc(char c);
void HakiosWLANStart(const char *interface, const uint8_t *address);
void hakios_virtio_net_init(void);
```

- `loader_log_putc`: no-op (`say()` already `printf`s the whole line).
- `HakiosWLANStart`: prints exactly `wifi: HakiosWLANStart(%s) called: no Wi-Fi IOKit bridge in this kernel yet\n`; never prints address bytes.
- `hakios_virtio_net_init`: empty.
- Helpers, table and locks are `static`; `nm -g --defined-only` on the host object lists only the four. `sweet_adsp.c`'s file-static copies do not collide.

## `bsd/conf/files` insertion

After `bsd/dev/hakios.wifi_stub.c` (old line 120), before `bsd/dev/sweet_spmi.c`; hunk `@@ -118,6 +118,7 @@`:

```diff
 bsd/dev/hakios.apollo_lx.c		standard
 bsd/dev/hakios.wifi_stub.c		standard
+bsd/dev/hakios.wifi_fw.c		standard
 bsd/dev/sweet_spmi.c			standard
```

## Boot-args for the coming W3 test

- **`wifi_bdf_phone=1`** (required for the phone BDF): in `apollo_lx_os_firmware()` (`hakios.apollo_lx.c:312-331`), `board-2.bin` is rejected with ENOENT before reaching us, and `board.bin` maps to `bd_j3s.elf` (our 57,932-byte ELF). Without it, `board.bin` still resolves via the alias, but `board-2.bin` is a logged miss.
- optional **`wifi_mac=AA:BB:CC:DD:EE:FF`** + **`wifi_station=1`**: `apollo_lx_net_early()` (`:552`) attaches en0 only when `wifi_station` is nonzero and the MAC parses (six colon hex bytes, unicast, nonzero).
- on by default in `apollo_lx_os_option()` (`:276`): `wifi_irq`, `wifi_ba`, `wifi_wide`, `wifi_regdb`, `wifi_ddr_range`; `=0` turns one off. `wifi_bdf_phone`, `wifi_station`, `wifi_mac` are not on by default.

## Later: provide `network` (SSID line 1, passphrase line 2)

`apollo_lx_os_network()` (`:420`) asks for `fw/network`; today it is one logged miss (and `:420` computes `file + size` before its NULL check — harmless with NULL+0). To add it, rerun the generator after: (1) placing `network` in `research/fw-pdrm00/wifi/`; (2) adding it to `load_firmware()` with expected `(size, sha256)`, emitting `HAKIOS_WIFI_NETWORK_BYTES` / `hakios_wifi_network` in `make_header()`, and adding `{ "network", hakios_wifi_network, HAKIOS_WIFI_NETWORK_BYTES }` to `hakios_wifi_fw_files[]` in `C_SOURCE`; (3) `wsl -e python3 .../.tmp/mk0176.py` regenerates header, C, patch and re-runs the apply checks.

## Remaining undefined symbols after 0173+0174+0175+0176

- **0176 (this) supplies 4:** `hakios_image_file`, `loader_log_putc`, `HakiosWLANStart`, `hakios_virtio_net_init`.
- **0174** (draft `.tmp/0174-sweet-gic-spi.patch`, not yet in `xnu/patches/`; exports checked) supplies the five the 0173 core uses: `gic_v3_spi_attach`, `gic_v3_spi_mask`, `gic_v3_spi_unmask`, `gic_v3_spi_detach`, `gic_v3_spi_count` (plus `gic_v3_spi_handle`, `gic_v3_distributor_base`). It touches `osfmk/conf/files.arm64`, `osfmk/arm64/*`, `pexpert/arm/pe_fiq.c` — nothing here.
- **0175** (w3-ipcr-port, WIP at this writing; no patch in `xnu/patches/` yet) is to export `apollo_wifi_{dma_map,msi,intid}` and `apollo_ipcr_{send,set_receive}` for the 0173 core, plus the five `apollo_wifi_{power_up,power_down,read32,write32,wake}` the ath11k object needs. It edits `sweet_wifi.c`, no overlap with 0176.
- `apollo_lx_{start,stop,prepare,transmit}` are **not** undefined: weak fallbacks at `apollo_lx.c:757-780`; the strong ones come from `ath11k-apollo.o` at link. No other unresolved symbol from the 0173 import list remains (see `M10-wifi-w3-import-report.md` §Still undefined).
- Not audited here: link closure inside the 0174/0175 drafts, and the prebuilt ath11k object's 12 libc/kernel symbols.

## Wiring

- `hakios_net_init()` (`hakios.net.c:423`) still has **no caller** after 0176; 0176 only supplies its unconditional `hakios_virtio_net_init()`. The lead should add one call once the BSD network stack is up — natural places are the 0175 W3 init path or `bsd_init` beside the other HakiOS init calls. It only parses `net_trace` / `net_names` and calls the no-op virtio hook.
- `apollo_lx_net_early()` does **not** need `hakios_net_init()` first: it neither calls nor depends on it. With `wifi_station=1` and a valid `wifi_mac=`, it calls `apollo_lx_os_net_attach()` → `hakios_net_attach(&lx_link)` → prints the radio line and calls `HakiosWLANStart("0", address)` (now the stub line). Without those boot-args it is a silent no-op.
- `HakiosWLANStart` / `hakios_virtio_net_init` are now resolved; the only missing Wi-Fi piece for en0 is the IOKit bridge behind the stub.

## Verification

- Generator: on fresh copies of `/root/work/w3/xnu`, `patch -p1 --dry-run` rc 0, `patch -p1` rc 0 and all 3 files compare identical; `git apply --check` + `git apply` rc 0 in a fresh `git init` copy. The generator writes only `/root/work/w3/fw/xnu`; staging has no 0176 files. (`diff -rq` also shows one difference that is not ours: staging `makedefs/MakeInc.def` gained `LD_KERNEL_ARCHIVES += $(HAKIOS_OBJECTS)` at 21:14, after our 21:03 copy; not in the patch.) `/root/work/x158/xnu` untouched.
- `.tmp/test_0176.py`: the real C + generated header compiled on the host with stub kernel headers (`gcc -std=gnu11 -Wall -Wextra -Werror -O2`); 37/37 checks pass (sizes, alias pointer identity, distinct arrays, NULL/`*size`/`disk_out` semantics, once-per-name logs and exact message, long/unknown names, wrong dir, no-op/message of the 3 other exports); bytes returned hash to the four sha256 above. No macOS kernel build/link was run.
