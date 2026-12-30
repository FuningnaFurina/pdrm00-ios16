# M11-bt-w1-draft — W1 蓝牙内核草稿（0188 之后 / 下一号补丁素材）

> **状态（2026-12-30）：草稿，未编译、未上机、未提交、未改 `/root/work/w3/xnu`、未改 ADT/rootfs、未碰手机/CI。** 这是给主代理之后出下一号补丁（0189 或 next）的草稿包；所有"预计日志"来自 apollo 0136/0137 源码、apollo NOTES 实机记录和本机静态检查，不是 pdrm00 实测。计划/判据见 `notes/M11-bt-plan.md` §5 W1。完整使用说明、逐文件哈希、审查要点见 `.tmp/bt-w1-draft/README.md`。

## 1. 产物（工作区 `.tmp/bt-w1-draft/`）

| 文件 | 说明 |
|---|---|
| `sweet_bt.c` | 新 `bsd/dev/sweet_bt.c` 草稿（1,006 行 / 34,650 B / sha256 `9db30bd5…7f29`）：apollo 0136/0137 的 W1 子集 steps 1–5，0137 地址顺序修复已含；step 6/IOKit 已删；`bt_file()` 改从静态数组取固件 |
| `sweet_bt.h` | 新 `bsd/dev/sweet_bt.h`（149 行 / 3,995 B / `0b764812…cef5`）：0136/0137 原样，W1 无改动 |
| `sweet_bt_fw_data.h` | 新 `bsd/dev/sweet_bt_fw_data.h`（13,258 行 / 1,284,575 B / `c61d23e4…c518`）：`mk_btfw.py` 从 `research/fw-pdrm00/bt/{htbtfw20.tlv,htnv20.bin}` 生成，`static const uint8_t sweet_bt_patch[205836]`、`sweet_bt_nvm[5815]` |
| `sweet_rpmh.c` | 改后 `bsd/dev/sweet_rpmh.c`（498 行，+70 / `f98e23c7…6119`）：`rh_lookup` 重复地址放宽 + 末尾 `sweet_rpmh_bt_power()` |
| `sweet_ufs.c` | 改后 `bsd/dev/sweet_ufs.c`（840 行，+6 / `c71635f2…d8b5`）：`sweet_wifi_init()` 后调 `sweet_bt_init()` |
| `bsd-conf-files.txt` | 改后 `bsd/conf/files`（+1 行：`bsd/dev/sweet_bt.c standard` 放在 `sweet_wifi.c` 后） |
| `w1-preview.diff` | 1,342,401 B 完整 unified diff（新增 3 文件 + 改 3 文件），`patch -p1` 可干净应用到 0188 树副本 |
| `mk_btfw.py` / `mk_draft.py` | 固件头生成脚本 / 草稿与 diff 生成脚本（可重跑；锚点失配即报错） |
| `fwcheck.py` | 固件 TLV 头本地校验（PASS，见 §4） |
| `verify.sh` / `synchk.sh` / `warnchk.sh` / `showdiff.sh` | scratch 应用验证 / 语法 / `-Wall -Wextra` / diff 查看；只操作 `/root/work/w3/btw1/` 或只读，**不碰源树** |
| `sweet_bt.base.c`、`src-w3/`、`extract136.py` 等 | 输入基线：0137 后 apollo `sweet_bt.c`（1,283 行）；0188 时点 w3 三文件快照（sha256 与 live 树一致：rpmh `be307b9c…90f7`、ufs `44417d88…4971`、conf/files `7445b11c…096e`） |

来源：aTechGeekDev/ios-apollo `0136-apollo-bluetooth-qca6390.patch`、`0137-apollo-bt-address-order.patch`（本地副本 `%TEMP%\bt-plan\apollo\`；apollo NOTES 记录 0136 首次 CI 错为 `thread_terminate` 未声明、0137 修 BD_ADDR 先读后写）。

## 2. 改动清单

**`bsd/dev/sweet_bt.c`（新，1,283 → 1,006 行）**
- 删 W2：step 6 段（`bt_control_connect/disconnect/send/getopt/setopt/worker`、`bt_control_start`、`SweetBluetoothPublish`/`SweetBluetoothSetReady` extern、`ctl_register` 等 ≈290 行）、`kauth/kern_control/kpi_mbuf/termios/ttycom/locks` 头、`BT_TX_QUEUE`；`bt_chip()` 去掉 `steps == 6` 分支与"radio stays up"路径（现在始终拉低 BT_EN、停 UART、返回 false）；`bt_run()` 无 step-6 启动；`sweetbt` 钳到 5。
- 固件：`bt_file("patch"/"nvm")` 返回 `sweet_bt_patch`/`sweet_bt_nvm`（`sizeof`），不再读 `/sweet-bt`；加 `#include "sweet_bt_fw_data.h"`；`/chosen mac-address-bluetooth0` 的 `SecureDTLookupEntry` 读取保留。
- 保留 steps 1–5 全部硬件逻辑：GCC/TLMM 映射（GCC 0x100000、TLMM north 0xf900000、SE6 0x998000）、GPIO16–19 qup6、GPIO21 BT_EN、GPIO124 SW_CTRL、GENI UART 115200、loopback、H4 收包、IBS、`bt_qca_firmware()`（QCA6390 product 0x10/ROM 0x200/SoC 0x400a0200、patch mode 3、NVM、`0xfc17`→`0x0c03`、`0x1001` 版本、`0x1002` 命令、地址读/写、`bt_radio_scan()` 3 s LE + 4 s inquiry）；0137 顺序（先 `0x1009` 读、再 `0xfc14` 写）；`bt_chip_awake` 等 IBS/扫描状态保留。
- 不含：iokit/conf、`SweetBluetooth.cpp`、`sweetbtbaud`/921600（W3）、0141/0142/0143/0145 等 W2/W3 补丁；`sweetbtlog` 在 0136 源码里**并无解析**（M11 §3.1 所列 boot-arg 可能是后加；本包所有 `SWEET BT:` 日志无条件打印，`sweetbtlog=1` 传了无害）。

**`bsd/dev/sweet_rpmh.c`（+70 行；w3 是 post-0139 版，不含 apollo 0126）**
- `rh_lookup()`：移植 0126 重复地址放宽——同 `res` 在多个 slave 头重复时仅同址允许（`matches && *address != addr` → `conflicting addresses` + `rh_flush()` + `EINVAL`）；末尾 `matches != 1` → `matches == 0`。**未**移植 0126 的 `rh_free()` AMC_EN 放宽（w3 严格版在 pdrm00 WiFi/触控已工作；0126 基于更老的 rpmh；若 W1 卡在 free 首先补这里）。
- 末尾新增 `sweet_rpmh_bt_power()`：`{smpa6,950},{smpa5,1900},{smpc8,1350},{ldoa16,3025}`；`rh_lock`（`__atomic_exchange_n`）、`rh_poisoned` 拒绝、每路 `rh_map()`→`rh_lookup(res,&address)`→`rh_send(address,mv)`；w3 的 `rh_send` 为**两参数**、HPM raw mode 7（apollo 0126 是三参数 `rh_send(addr,mv,false)`），四路统一 mode 7（WiFi 已证 smpa6/smpa5/smpc8，ldoa16 首次）；失败打印 `SWEET RPMH: Bluetooth <res> at <mv> mV failed errno=<e>` + `Bluetooth rails failed errno=<e>` + flush；成功每路 `SWEET RPMH: Bluetooth <res> at least <mv> mV`；不释放票（BT_EN 拉低即可）。日志措辞与 apollo `RPMh votes ... done` 不同。

**`bsd/dev/sweet_ufs.c`（+6）**
- extern `void sweet_bt_init(void);`；`sweet_wifi_init();` 后、`return 0;` 前加 `sweet_bt_init();`（带注释）。该处还有 `sweet_adsp_init`/`sweet_audio_init`，未动。

**`bsd/conf/files`（+1）**
- `sweet_wifi.c standard` 后加 `bsd/dev/sweet_bt.c standard`（按 w3 的排列；apollo 在其树内相邻位置）。

**`bsd/dev/sweet_bt.h`**：0136/0137 原样，W1 无修改；只含 inline H4/校验/NVM 辅助，无 W2 依赖。

## 3. 并入下一号补丁

- 推荐：`patch -p1 --forward < .tmp/bt-w1-draft/w1-preview.diff`（对 0188 后的 `/root/work/w3/xnu`；编号以主线为准，如 0189）。`verify.sh` 在 live 0188 树副本上实测：rc=0、6 文件 `cmp` 全等、`diff -rq` 只差这 6 个文件。
- 若 0189 前 w3 又有改动：看 `src-w3/` 三文件 sha256 是否仍等于当前树；变了就更新 `src-w3/` 后重跑 `python3 mk_btfw.py && python3 mk_draft.py`（精确锚点，失败会报错）。手工叠加见 README §2。
- 构建/启动（主代理/CI 执行，本子代理未做）：照常出 kernel + 现有 root30，cmdline 末尾加 `sweetbt=5`（`sweetwifi=12` 等保持）；建议先 `sweetbt=4` 再 5。`sweetbt=6` 被钳到 5；`sweetbtlog=1` 无作用；`sweetbtdelay=10` 可推迟到 UFS mount 后 10 s；`sweetbtswctrl=1` 令 SW_CTRL 输出高。

## 4. 本地已验证 / 未验证

已做：
- **应用**：`w1-preview.diff` 到 live 0188 树 scratch 副本 `/root/work/w3/btw1/applytest` → `patch rc=0`、6 文件与草稿一致、delta 恰好 6 文件；live `/root/work/w3/xnu` 未动（无 `sweet_bt*`；3 文件 sha256 与 `src-w3/` 快照一致）。
- **语法**：WSL clang 18 `-fsyntax-only`（XNU 同款 flags：`-target arm64-apple-darwin23 -nostdinc -ffreestanding -fno-builtin -DAPPLE -DKERNEL -DKERNEL_PRIVATE -DXNU_KERNEL_PRIVATE -DPRIVATE -D__MACHO__=1 -DARM64_BOARD_CONFIG_SWEET -D__arm64__ -DCURRENT_MACHINE_CONFIG_LC=Sweet`，含 `/root/work/w3/ipcr/{fakeinc,inc}` 等）对 `sweet_rpmh.c`/`sweet_ufs.c`/`sweet_bt.c`：rc=0、0 error；`-Wall -Wextra -Wno-unused-parameter -Wno-sign-compare` 后我方文件 0 warning。**非 Apple clang、无链接、无 XNU 构建系统。**
- **固件 TLV**（`fwcheck.py` PASS）：`htbtfw20.tlv` 205,836 B：type 1、u24=205,832=size−4、mode `patch[14]`=3、product `patch[16..17]`=0x10、ROM `patch[18..19]`=0x200，build 字段 0x4509；`htnv20.bin` 5,815 B：type 2、u24=5,811、51 条记录完整、恰一条 id 17 HCI transport（baud 字节现 0x11，运行期改为 0/115200）。
- 0136/0137 基线：apollo `sweet_bt.c` 1,283 行；0136 只改 `sweet_bt.c/.h`、`sweet_rpmh.c`（+bt_power）、`sweet_ufs.c`（调用）、`bsd/conf/files`、`iokit/conf/files.arm64`、`SweetBluetooth.cpp`；0137 只改 `sweet_bt.c` 的地址顺序与两行日志。

未验证（必须 CI/实机）：
- Apple clang 编译/链接：`thread_set_thread_name`（extern；apollo 曾因 `thread_terminate` 未声明 CI 失败，已 extern）、`PE_parse_boot_argn`、`SecureDTLookupEntry/GetProperty`、`kernel_thread_start` 等符号在 w3 链接期是否都存在；`bsd/conf/files` 是否收 `sweet_bt.c`。
- 镜像体积：本包 +1.28 MB；同目录已有 0176 的 `sweet_wifi_amss_full.h` 22 MB + `sweet_wifi_amss.h` 2.6 MB（`sweet_wifi.c` 直接 `#include`），量级不是新问题，仍需看 kernel 体积与 `fastboot boot` 接受度。
- **任何硬件行为**（RPMh ldoa16/TCS、GPIO/SW_CTRL、GENI、固件下载时序、扫描）。

## 5. 预计日志（照 M11 §5 W1 判据；措辞以草稿源码为准）

`sweetbt=5` 顺序：`SWEET BT: steps 1..5` → step 1 GCC/gpio 读数 → `SWEET BT: step 2: the UART's clocks after ... us: ...` / `GENI ...` → `SWEET BT: step 3: loopback WORKS: 8 of 8 bytes in ... us`（源码 `%s` 是 `WORKS`/`FAILED`；M11 的 `ok` 是概括）→ `SWEET RPMH: Bluetooth smpa6 at least 950 mV` / smpa5 1900 / smpc8 1350 / ldoa16 3025 → `SWEET BT: step 4: BT_EN high; SW_CTRL reads 0`（或 1）→ `SWEET BT: step 4: THE CHIP ANSWERS from its ROM: HCI 0x9, manufacturer 29, subversion 0x…` → `SWEET BT: QCA product 0x10, ROM 0x200, SoC 0x400a0200, patch 0x…`（M11 写 0x4509；apollo 实测 0xd2b；以 ROM 回答为准）→ `SWEET BT: firmware: patch 205836 bytes, NVM 5815 bytes, at 115200 baud (about 20 s)` → `SWEET BT: firmware record type 1 taken: 205832 bytes, 848 segments`（按 243 B/段估算）→ `… record type 2 taken: 5811 bytes, 24 segments` → `SWEET BT: THE FIRMWARE RUNS: HCI 0xb, LMP 0xb, subversion 0x…`（apollo 0x27ec）→ `SWEET BT: the chip's address: its own (the ADT has none for Bluetooth)`（pdrm00 ADT 无该属性时的预期；有则先打印 `the ADT's address given to the chip: errno 0`）→ `SWEET BT: LE scan: N advertisements heard (stop: 0)` → `SWEET BT: classic inquiry: M answers…; in-band sleep: X wakes, Y sleeps` → `SWEET BT: THE RADIO HEARS: N LE advertisements, M classic devices` → `SWEET BT: step 5: errno 0; BT_EN low again` → `SWEET BT: done: steps 1..5`。
- `sweetbt=4`：到 ROM 应答后 `SWEET BT: step 4: errno 0; BT_EN low again`、`done: steps 1..4`。
- 失败首现：`SWEET BT: step 4: clocks or rails failed: errno <e>`；`SWEET RPMH: Bluetooth <res> at <mv> mV failed errno=<e>` / `Bluetooth rails failed errno=<e>`；`SWEET RPMH: no empty idle ACTIVE TCS; leaving inherited state intact`；`SWEET BT: HCI 0x… timed out`；`the patch is for product … ROM …`；`firmware record type … refused`；`the chip's address is not one a device can have`。

## 6. CI/实机风险点（按阻塞顺序）

1. **构建/链接（首要）**：见 §4；`sweet_bt.h` 与 `sweet_bt_fw_data.h` 从 `bsd/dev/` 同目录 include（先例 `sweet_wifi.c` → `sweet_wifi_amss.h`）；`<pexpert/device_tree.h>`/`thread.h` 原型语法检查通过。
2. **RPMh**：w3 2 参数 `rh_send` + HPM mode 7；`ldoa16` 首次 w3 投（DT `pm8150_l16`：0x2e2480–0x326a40 µV、init-mode 2；apollo 同 3025 mV）；若 `rh_free` 严格条件不满足/无空 TCS → 打印后失败，届时按 §2 补 apollo 0126 的 AMC_EN 放宽；`rh_lookup` 放宽仅接受同址重复、冲突 EINVAL；`rh_send` 超时会把 TCS 隔离（w3 既有逻辑）→ 后续 RPMh 使用者（WiFi/触控）可能受影响，留意 `SWEET RPMH: timeout; TCS quarantined...`。
3. **GPIO**：BT_EN GPIO21 由 pdrm00 DTS `qca,bt-reset-gpio` 证实；**SW_CTRL GPIO124 不在 pdrm00 DTS**（M11 §1.2），默认作输入只读，0/1 都可；ROM 无应答先试 `sweetbtswctrl=1` 或 `sweetbt=3` 看 loopback。
4. **时序**：205,836 B @115200 ≈ 18–20 s 下载 + 3 s LE + 4 s inquiry；`sweetbt=4`/`sweetbt=5` 拆分定位；`sweetbtdelay=` 只推迟线程启动，不改变下载超时。
5. **地址**：ADT 无 `mac-address-bluetooth0` → 0137 后接受芯片自身 BD_ADDR；若全零/组播 → `the chip's address is not one a device can have`，临时 `0xfc14` 写 WiFi MAC+1 或给 ADT 加属性。
6. **W1 无 step 6 / 无用户态**：`sweetbt=5` 成功后 radio 被拉低、UART 停，bluetoothd 仍不可用（W2 才接 H4 kernel control/IOKit）；`sweetbtlog` 未解析（全部无条件打印）。

## 7. 回退（零副作用论证）

- **不传 `sweetbt=`（或 =0）**：`sweet_bt_init()` 仅 3 次 `PE_parse_boot_argn` 后 `if (!bt_steps) return;`——不建线程、不映射寄存器、不动 GPIO/RPMh/UART、不读 ADT；`sweet_ufs.c` 只多一次函数调用。新增仅镜像内 1.28 MB 只读数据 + `rh_lookup` 放宽（唯一项行为等价；既有 WiFi/触控调用不变）。无 ADT/rootfs/bootloader 改动。
- 最坏回退：不传参数出 kernel 或去掉该补丁；cmdline 其余参数照旧。若上电阶段异常：`sweetbt=3`（时钟+环回）→ `sweetbt=4`（+上电/ROM）→ `sweetbt=5`；`sweetbtdelay=10` 后移线程。
- 已知 M11 §5 的回退条目与本节一致；本包未新增任何自动运行的全局 hook。

## 8. 依赖与适配点（apollo 专有函数核查）

- 外部专有依赖只有 `sweet_rpmh_bt_power()`（已在 w3 `sweet_rpmh.c` 实现）与 W2 的 `SweetBluetoothPublish`/`SweetBluetoothSetReady`（随 step 6 删除）；其余为 XNU 公共接口（`ml_io_map`、`PE_parse_boot_argn`、`SecureDTLookupEntry/GetProperty`、`kernel_thread_start`、`thread_set_thread_name`、`thread_terminate`、`thread_deallocate`、`current_thread`、`delay`、`printf`、`memcpy/memset/strcmp`）。语法检查已验证头文件与原型在 w3 现有树+ipcr stub 下可过。
- `sweet_bt.h` 无 apollo 头依赖；`sweet_bt_fw_data.h` 只被 `sweet_bt.c` 包含。
- 0126 的 `rh_free` AMC_EN 放宽未移植；0135/0141/0142/0143/0145、`sweet_bt_inject.c`、`SweetBluetooth.cpp` 属 W2/W3 或 WiFi，不在本包。
- W2 接续：取回 `SweetBluetooth.cpp`、`iokit/conf/files.arm64`、step 6 段 + step-6 includes/externs、`bt_chip` 返回 true/保持时钟路径、`sweetbt=6` 与钳位；`sweet_bt.h` 与 `bt_chip_awake`/IBS 已在草稿保留，可减少合并冲突；其余见 M11 §5 W2/W3（0141/0142/0143/0145、libsweet-bt、注入）。

## 9. 待主代理决定 / 未做

- 未出 0189 补丁、未 commit、未入 w3 树（按任务边界）。是否把固件头随补丁进树（+1.28 MB diff）或拆成单独 patch/走 ADT（需给 `ref-tools/mkadt.py` 加 `--bt-fw`）由主代理权衡；前者零 ADT 改动、与 0176 WiFi 固件同路，推荐。
- 未做 Apple clang 构建、未做任何上机/CI；§5 日志为预测，`patch` 值/版本号/段数/地址文案以实机为准。
- 未核 `sweet_bt.c` 与 w3 其它未合并补丁的交互（本包只对 0188 快照验证；若 0189 前有改动见 §3 重生成）。
