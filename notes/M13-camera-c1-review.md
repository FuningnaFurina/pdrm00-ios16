# M13 相机 C1 实现复核报告（`sweet_cam.c` / 0192）

- 复核日期：2026-12-30（Asia/Shanghai）
- 复核对象：`camera-c1-impl` 交付的 C1（相机 ID 读取）实现与补丁
- 权威设计：`notes/M13-camera-c1-plan.md`（542 行）
- 复核方式：静态逐行复核 + 原素材对照 + `clang -fsyntax-only` 复跑 + 补丁干跑 + 可达性/写路径分析 + CI 状态查询
- 复核约束：只读源码；未修改源码、未 commit/push、未提交 CI、未接触手机/USB。本报告是唯一写入仓库的文件。

## 0. 结论

**PASS-with-fixes（有条件通过）：P0 = 0，P1 = 1，P2 = 2，P3 = 2。**

实现的核心数据表与安全设计是可靠的：22 个 pin/tile、MCLK3/MCLK4 与 slot4/slot3 的交叉映射、PM8008 地址/LDO 基址/公式、7 路 rail 与 DVIG/VAF 映射、白名单、mode 1 纯只读、mode 2 不写 PMIC/不开时钟/不动 reset、mode 0 完全静默、ID 判据，均与计划书、`device-report/fdt.dts`、`pinctrl-sm8250.c`、`hk_camera.c`、`instantnoodle_camera.c` 一致；`-Werror` 严格语法检查和补丁干跑通过。

但 **mode 3 的 OCP（过流）处理有一处 P1 逻辑缺陷**：`READY` 判断先于 `OCP`，会把它当作成功并继续；且 OCP 不会按计划立即停止，而是继续轮询。mode 3 上机前必须修复。另有 2 个 P2（chip enable 回滚缺口、LDO 下电失败后丢失 ownership）和 2 个 P3（I2C 全局 30 ms 超时与文档措辞）。修复 P1 与两个 P2（P3 可选）后再提交 0192。

### 0.1 必须先读：CI 状态已变化（2026-12-30 22:27 快照）

交接背景里写的“`5097e944` 的 run 52752585920 排队中”**已经过时**：

- 2026-12-30 14:17:42Z（本地 22:17:42），`main` 出现新 push `980278b1`（`ci: add runner input (default macos-15); allows macos-15-intel fallback when arm64 macOS runners are starved`）。
- `compare/5097e944...980278b1`：`status=ahead`，`ahead_by=2`，`behind_by=0`；新增文件仅 `.github/workflows/xnu.yml` 与 `notes/next-session.md`。`980278b1` 是 `5097e944` 的后代，**包含 0191+prebuilt 修复**。
- run 133（`52752585920`，`5097e944`，push）在 attempt 7 被新 push 取消（`completed/cancelled`，updated 14:17:43Z）。
- run 134（`52768228502`，`980278b1`，push）被随后同 commit 的 workflow_dispatch 取代（`cancelled`）。
- run 135（`52768272679`，`980278b1`，workflow_dispatch）在 22:27 与 22:31 复查时仍 `in_progress`，build job 于 14:18:23Z 开始。

**行动要求**：不要再等/盯着已取消的 run 133。当前应等 **run 135（`980278b1`）** 或之后最新 run 绿灯。**现在不要 push 0192 或任何 xnu 改动**：向 `main` push 会触发新 run 并取消正在跑的 run 135。等 run 135 成功并确认 0191 在树内后，再提交修完 P1/P2 的 0192；若 run 135 失败，先看日志，不能把 0192 叠上去。本复核没有触发/取消任何 CI。

## 1. 对象、哈希与证据

### 1.1 交付物与实测哈希

| 文件 | 行数/大小 | sha256 |
|---|---|---|
| `xnu/patches/0192-sweet-cam-c1.patch` | 2378 行 / 80234 B | `6350cdf0d24f6d76db88b3526c889df526483145db42400aaa461980e06c01d8` |
| `.tmp/camera-c1-impl/sweet_cam.c` | 2337 行 | `340370f319807bfd9050674c29bc2da4fe5ebec6550a45eef3ac25058cda397a` |
| `.tmp/camera-c1-impl/notes-for-main.md` | 384 行 | `a163a4043d9ff876cee92a72f24ab2d079d6488baee67ff2084fc5d96e35ff28` |
| `.tmp/camera-c1-impl/integration.diff` | 31 行 | `fc82476e41db913b9025cd05694709fae098c38171912894a15d7280be9e7c06` |
| `.tmp/camera-c1-impl/sweet_ufs.c` | — | `6ca57612...`（cam19 树内同文件一致） |

- `.tmp/camera-c1-impl/sweet_cam.c` 与结果树 `/root/work/w3/cam19/bsd/dev/sweet_cam.c` 相同（`diff` 为空）；0192 内嵌的 `sweet_cam.c` 与交付源码一致（`patch_verify.log`：`patch tree identical to cam19`、`cmp OK`）。
- `/root/work/w3/xnu` 未被本次实现改动；`/root/work/w3/cam19` 是基于 `cam19-pre`（post-0191）的结果树。`cam19`/`cam19-pre` 不是 git 仓库，因此 `git apply --check` 不在该树上执行；`patch_verify.log` 是在 clean copy 上做的，结果为 ALL PASS。

### 1.2 对照材料（均已实际读取）

- `device-report/fdt.dts`：sensor0–4 节点、PM8008 节点、phandle 解析。
- `%TEMP%\pinctrl-sm8250.c`：`C:\Users\Elysia\AppData\Local\Temp\pinctrl-sm8250.c`，存在（44967 B）；TLMM tile 与 pinmux groups。
- `%TEMP%\instcamsrc\hk_camera.c`：存在（161516 B）；redwood PM8008 LDO ready/OCP/下电参考，约 760–819 行。
- `%TEMP%\instcamsrc\instantnoodle_i2c.c`：存在；约 159–162 行 `instantnoodle_gpio_function()`（OE 语义参考）。
- `/root/work/w3/haptic19/bsd/dev/sweet_haptic.c`：pin、I2C、PMIC/RPMh 使用情况与接入先例。
- `notes/M13-camera-c1-plan.md`（权威设计）、`.tmp/camera-c1-impl/notes-for-main.md`、`selfcheck.log`、`patch_verify.log`、`callgraph.log`、`reachability.txt`。

### 1.3 复核边界（重要）

本次没有手机/USB/真机，没有完整 XNU 构建/链接/启动，也没有提交 CI；`PASS-with-fixes` 只代表**静态、构建语法、补丁与可达性层面**的通过，不替代真机验证。以下内容仍只能靠上机确认：PM8008 实际电源时序、sensor 实际 ID、MCLK 抖动/时钟建立、bootloader 遗留状态、0191 的 16 MB io_map 真机无 panic。

## 2. 问题清单（按严重度）

### P0

无。未发现会破坏既有 UFS/haptic/boot 路径、在 mode 0/1/2 产生 PMIC 写、或默认路径无条件执行危险操作的问题。

### P1-1（必须修）LDO 轮询先判 READY、后判 OCP；OCP 既不当作错误立即返回，也不立即停止

- **位置**：`.tmp/camera-c1-impl/sweet_cam.c:914-941`（`cam_wait_ldo_ready`）；关键判断在 `:926-932`，末返回在 `:940`。对照计划 `notes/M13-camera-c1-plan.md:277`、`:394`；参考 `hk_camera.c:760-803`。
- **问题**：
  - `:926` 先判断 `(status & 0x80) != 0`（READY），成立即 `return 0`；`:930` 才判断 `(status & 0x20) != 0`（OCP）。因此 `READY=1, OCP=1` 会直接当成功返回，后面的 OCP 分支永远看不到。
  - 即使单独看到 OCP，`:930-933` 只是 `cam_wait_ms(2); continue;`，最多继续 10 轮；计划的“OCP bit5=1 → 停，不要反复 retry”没有被实现。OCP 不伴随 READY 时，末返回 `last_rc==0 ? -ETIMEDOUT`，错误文本也只是 `timeout`，会把“过流”误诊为“超时”（`status_out` 里虽有原始值）。
- **为什么是问题**：OCP 表示 LDO 过流/短路/负载异常；此时 READY 可能仍为 1（或刚升起），不能当作电源正常。计划与 redwood 参考都把它当故障路径：`hk_camera.c` 在 OCP 时等 2 ms 重读一次，仍置位就 `give_up` 并返回 false，且 OCP 检查先于 ready 成功。当前实现可能带故障继续释放 reset、读 ID，得到伪 ID/不稳定结果；更严重时让 PM8008 LDO 长时间处于过流重复尝试，存在器件/供电风险。此缺陷只在 mode 3 的异常电源路径可达（mode 1/2 不调用），正常无 OCP 的 PASS 路径不受影响，因此定为 P1 而不是 P0。
- **建议修法**：
  1. `status == 0xff` 仍按无应答重试；
  2. 在任何 ready 成功判断之前先检查 `(status & 0x20)`：打印 OCP（含 `n/mv/status/i`），`cam_wait_ms(2)` 后重读 **一次**；仍为 OCP 则设置 `*status_out` 并返回 `-EIO`（不要返回 0，也不要落到 `-ETIMEDOUT`）；
  3. 仅当 `OCP == 0 && READY != 0` 才 `return 0`；
  4. 其他状态按原间隔继续，最多 10 次；最后一次为 OCP 时同样返回 OCP 错误。
  - 建议再在日志/错误文本中区分 `OCP` 与 `timeout`，便于真机定位。
- **验证建议**：静态审阅 + 构造伪 status 的单元测试/桩（或代码走查），确认 `0xa0`（READY|OCP）返回错误、`0x80` 成功、`0x20` 只重试一次后失败、`0xff` 重试、`0x00` 超时。

### P2-1（建议修）`MISC_CHIP_ENABLE` 的回滚标记只在写回读成功后设置，存在“已写入但回滚不了”的间隙

- **位置**：`.tmp/camera-c1-impl/sweet_cam.c:1099-1105`（`pm_cam_chip_enable`），`:1123-1145`（`cam_restore_chip_enable`，`:1129-1138`），`:2198-2202`（失败路径调用恢复），`:887-904`（`pm_write_reg` 重试逻辑）。
- **问题**：
  - `:1100` 调 `pm_write_reg(0x08,0x0950, enable|1)`；该函数 `:887-901` 是“写一次 + 读回比较”，最多 4 次。若 I2C 写已 ACK、bit0 已置 1，但读回失败/不等，`pm_write_reg` 最终返回非 0。
  - 此时 `:1101-1104` 打印 ERROR 并 return FALSE，`cam_chip_en_changed = TRUE`（`:1105`）没执行。随后 `cam_run_mode3` 的 `cam_restore_chip_enable()` 在 `:1129` 看到 flag=FALSE 直接返回，不会把可能已置位的 bit0 写回原值。
  - 另外 `:1132-1133` 在写调用后、检查 rc 前就把 `cam_chip_en_changed` 清 FALSE；若 restore 本身失败（`:1134-1138`），没有重试机会，也丢失“未恢复”状态。
  - 对照 LDO 路径 `:1010-1013`：ENABLE 写尝试后无论回读是否成功都置 `enabled_by_us=TRUE`，说明作者理解此模式，chip enable 路径漏了。
- **为什么是问题**：这是“先写后回读”协议固有的不确定窗口。写成功但回读失败时，实际芯片可能已经使能，而实现认为未改、放弃回滚。典型收尾仍会通过 `cam_pins_restore_all()` 把 EN gpio112 恢复原状，若原 EN 为低则 PM8008 随之掉电，实际残留风险被削弱；但这是依赖 EN 的副作用，不是正确的状态恢复；若 EN 原本为高/或恢复失败，`MISC_CHIP_ENABLE` 会留在 1，违背“按进入前状态回滚”的契约，也会让后续诊断看到错误状态。定为 P2。
- **建议修法**：
  - 在 `pm_cam_chip_enable()` 进入 `(enable & 1)==0` 分支后、调用 `pm_write_reg` **之前**置 `cam_chip_en_changed = TRUE`；这样即使写返回失败，失败路径也会尝试幂等恢复写 `cam_chip_en_orig`（原 bit0=0）。
  - `cam_restore_chip_enable()` 改成先写、读回确认 bit0 回到 `cam_chip_en_orig & 1`，成功后才清 `cam_chip_en_changed`；失败保留 flag 并允许 `cam_run_mode3` 重试/最终显式报告“teardown incomplete”。
  - 日志区分 `enable attempted` 与 `enable confirmed`。

### P2-2（建议修）PM8008 LDO 下电失败后仍清 `enabled_by_us`，导致残留上电且失去最终清理机会

- **位置**：`.tmp/camera-c1-impl/sweet_cam.c:1040-1074`（`pm_cam_ldo_off`），关键在 `:1062-1067`；`cam_slot_power_off` 在 `:1453-1479`；`cam_run_mode3` 收尾在 `:2224-2230`。
- **问题**：
  - `pm_cam_ldo_off()` 在 `enabled_by_us` 为真时读 ENABLE；若读失败（`:1062-1064`）或写 clear bit7 失败（`:1057-1059`），只打印 ERROR，随后仍无条件执行 `:1066-1068`：`enabled_by_us=FALSE; pre_on=FALSE; return;`。调用方 `cam_slot_power_off()` 无从得知失败（函数返回 void），也没有重试或全局最终 sweep。
  - 后果：本 run 打开过的 LDO 实际可能仍开着，但记录已被清掉。共享 l4 的 s1（ultrawide）→ s4（macro）顺序中，下一次 `pm_cam_ldo_on(l4,2800)` 会读到 ENABLE bit7=1，把它当 pre-existing/pre_on，**不再写、也不在 s4 结束时关**；其他槽的 rail 也会残留。`cam_print_summary()` 只打印 ID 结果，`PASS 5/5` 可能同时伴随 teardown ERROR 和相机电源未下电。
  - 影响同样被 `cam_pins_restore_all()` 恢复 EN gpio112 所缓解（原 EN 低时 PM8008 整体掉电）；但若 EN 原本为高、或 EN 恢复失败，残留就是真实的。而且按“进入前没改就保留，否则关掉”的约定，去掉 ownership 本身就使约定无法兑现。定为 P2（仅 I2C/读回失败路径）。
- **建议修法**：
  - `pm_cam_ldo_off()` 改为返回 `int`。只有读到 ENABLE 且 bit7=0，或写 `enable & ~0x80` 后读回 bit7=0，才清 `enabled_by_us`；读失败、写失败、回读失败都保留 flag。
  - `cam_slot_power_off()` 将失败汇总返回；`cam_run_mode3()` 在 `cam_print_summary()` 前对仍为 `enabled_by_us` 的 LDO 做一次最终 sweep（带有限重试），并把“teardown incomplete / rails possibly on”打印到摘要和返回日志中。
  - 注意保持 `pre_on` 的语义：pre-existing rail 永不改写；不要为了清理而误关别人的电源。

### P3-1（可选修）I2C 的 25 ms 是“每次 SCL 高轮询上限”，不是计划的“单次读 ≤30 ms 总预算”

- **位置**：`.tmp/camera-c1-impl/sweet_cam.c:98`（`CAM_I2C_SCL_POLLS=25000`）、`:580-592`（`cam_scl_high`）、`:595-611`（start）、`:626-640`（tx）、`:713-761`（`cam_i2c_read_io`）；计划 `notes/M13-camera-c1-plan.md:262`。
- **问题**：计划写“所有上层重试 4 次、1 ms 间隔；总超时保护（单次读 ≤ 30 ms）”。实现只在每次 `cam_scl_high()` 内部做 25 ms 轮询；一次 I2C 读包含 start、地址、寄存器、repeated start、读字节、stop 等**多次** `cam_scl_high()`。若从机间歇性拉伸/卡低，多次 25 ms 会累加，单次读超过 30 ms；再加上上层 4 次重试（PM 路径还有 `pm_read_reg` 4 次），总耗时可达数百 ms 量级。正常 100 kHz 时序约百 µs，完全没问题。
- **为什么是问题**：对照计划属于偏差；I2C 卡死/故障时可能长时间占用内核线程（虽不是中断上下文），影响启动时序与超时诊断。定为 P3。
- **建议修法**：给 `cam_i2c_read_io/write_io` 加一个总 deadline（如 30 ms），在每次 `cam_scl_high` 前/每字节前检查剩余预算并提前返回 `-ETIMEDOUT`；保留 25 ms 单次 stretch 上限作为内层保护。不改变正常路径时序。

### P3-2（文档修）实现与 `notes-for-main.md`/自证标签有两处措辞不一致

- **位置**：`.tmp/camera-c1-impl/notes-for-main.md:176` 对比 `sweet_cam.c:2218-2220`；`.tmp/camera-c1-impl/reachability.txt` 的 mode2 标签；`notes/M13-camera-c1-plan.md:193` 对比 `sweet_cam.c:2241-2243`。
- **问题**：
  1. notes #12 写“GDSC/时钟使能失败直接放弃该槽…不尝试其它槽”，但代码 `:2218-2220` 仅在 `sweetcam_scan=0` 时 break；默认 `scan=1` 会继续后续槽。代码行为更健壮，文档写反了。
  2. `reachability.txt` 打印 `MODE2_NO_PMIC_CLOCK_RESET_PROOF=OK (... no pinmux change)`，但 mode2 为了 bit-bang 确实临时写 TLMM pinmux（`cam_wr32`），最后再恢复；精确说法应为“无持久 pinmux 改动；I2C 期间临时切换并恢复”。代码本身没问题，标签会误导审阅者。
  3. 计划 `:193` 写 `sweetcam_noi2c` 是“look 模式下连 probe 的 I2C 都跳过”；实现是 mode 2 下 skip 并回落 `cam_look_dump()`，mode 1 本来无 I2C。实现合理，规则文字应统一。
- **建议修法**：只改文档/自证输出（不要求改逻辑）。#12 改为“scan=1 继续其它槽；scan=0 首个失败即停”；reach 标签改为“no persistent pinmux change”；`noi2c` 说明为“mode 2 跳过 I2C、按 mode 1 dump”。

### 2.4 已排除的疑点（非缺陷）

- **ID 诊断中 `last_rc=0`**：`cam_probe_data:1494-1556` 里 ACK 但 raw 不匹配时 `last_rc=0` 是“最后传输成功但值不匹配”的正确语义；`res->pass` 仍为 FALSE。这符合计划要求打印 raw 以便区分“总线不通”和“值不对”，不是漏判。
- **pin 恢复 `p->io & 2u`**：`sweet_cam.c:529,556` 只恢复 IO bit1（输出锁存）；IO bit0 是只读 pad 输入，不应写回。先写 IO（latch）再写 CFG 也避免输出毛刺。正确。
- **`cam_pin_func` 未设置 OE=1**：`sweet_cam.c:466-475` 只清 pinmux 到 `cam_mclk`（fn1），与 instantnoodle 参考 `instantnoodle_i2c.c:159-162`（`instantnoodle_gpio_function` 同样不置 OE；`configure()` 另行处理 OE）一致；MCLK 由 CAMCC 直接输出，不依赖 TLMM OE。正确。
- **`cam_mclk_up` 失败回滚**：`:1333-1365` 在 RCG 不更新/branch 不亮时调用 `cam_mclk_down()`；该函数只回滚 `touched` 且非 `was_on` 的项，pre-on 不碰。正确。
- **`sweet_ufs.c` 接入与 haptic 共存**：camera 在 `sweet_haptic_init()` 之后启动独立线程；haptic 使用 gpio60/61/47/72、自有 bit-bang、无 PM8008/RPMh；相机 22 pin 不含这些，且 PMIC I2C 独立。仅日志可能交错，无共享状态竞争。
- **`sweetcam_nopd=1` 跳过 pin/chip enable 恢复**：`cam_run_mode3:2224-2229` 是显式 debug-only 分支，并打印 WARNING；默认 0 正常恢复。可接受，但上机时不要无人值守使用。

## 3. 逐项核对表

### 3.1 pin / TLMM tile 映射（22/22 通过）

TLMM 公式：`addr = tile_base + gpio * 0x1000`；`CFG @ +0`，`IO @ +4`。SOUTH 基址 `0x0f500000`，NORTH 基址 `0x0f900000`。对照：`pinctrl-sm8250.c` 的 `PIN(n, TLMM_SOUTH/NORTH)` 提取结果、`fdt.dts` 各 sensor 节点 `gpios`（十六进制）、`sweet_haptic.c:4-5` 的 south 例子（与 `0x0f500000` 一致）。实现表见 `sweet_cam.c:160-173,305-341`。

| 用途 | GPIO | tile | CFG 物理地址（IO=+4） | DTS / pinctrl 证据 | 结果 |
|---|---:|---|---|---|---|
| reset s0 `CAM_RESET0` | 90 (0x5a) | SOUTH | `0x0f55a000` | fdt s0 `gpios` 末项 `0x5a`；pinctrl PIN(90,SOUTH) | 一致 |
| reset s1 `CAM_RESET1` | 78 (0x4e) | NORTH | `0x0f94e000` | fdt s1 `gpios` `0x4e`；pinctrl | 一致 |
| reset s2 `CAM_RESET2` | 76 (0x4c) | SOUTH | `0x0f54c000` | fdt s2 `gpios` `0x4c`；pinctrl | 一致 |
| reset s3 `CAM_RESET3` | 92 (0x5c) | NORTH | `0x0f95c000` | fdt s3 `gpios` `0x5c`；pinctrl | 一致 |
| reset s4 `CAM_RESET4` | 130 (0x82) | SOUTH | `0x0f582000` | fdt s4 `gpios` `0x82`；pinctrl | 一致 |
| `CAMIF_MCLK0` | 94 (0x5e) | NORTH | `0x0f95e000` | fdt s0 `gpios` `0x5e` + pinctrl `cam_mclk_groups` | 一致 |
| `CAMIF_MCLK1` | 95 (0x5f) | NORTH | `0x0f95f000` | fdt s1 `gpios` `0x5f`；pinctrl | 一致 |
| `CAMIF_MCLK2` | 96 (0x60) | NORTH | `0x0f960000` | fdt s2 `gpios` `0x60`；pinctrl | 一致 |
| `CAMIF_MCLK3`（→slot4） | 97 (0x61) | NORTH | `0x0f961000` | fdt s4 `gpios` `0x61`；pinctrl | 一致（注意不是 slot3） |
| `CAMIF_MCLK4`（→slot3） | 98 (0x62) | NORTH | `0x0f962000` | fdt s3 `gpios` `0x62`；pinctrl | 一致（注意不是 slot4） |
| CCI bus0 SDA / SCL | 101 / 102 | NORTH | `0x0f965000` / `0x0f966000` | pinctrl `cci_i2c` groups（0） | 一致 |
| CCI bus1 SDA / SCL | 103 / 104 | NORTH | `0x0f967000` / `0x0f968000` | pinctrl `cci_i2c` groups（1） | 一致 |
| CCI bus2 SDA / SCL | 105 / 106 | NORTH | `0x0f969000` / `0x0f96a000` | pinctrl `cci_i2c` groups（2） | 一致 |
| CCI bus3 SDA / SCL | 107 / 108 | NORTH | `0x0f96b000` / `0x0f96c000` | pinctrl `cci_i2c` groups（3）；sensor2 备选 bus | 一致 |
| PM8008 EN | 112 (0x70) | NORTH | `0x0f970000` | 计划 §1.5；pinctrl PIN(112,NORTH)（cci_timer3/async） | 一致；mode3 拉高，退出恢复 |
| PM8008 I2C SDA | 115 (0x73) | NORTH | `0x0f973000` | 计划 §1.5；pinctrl `qup2_groups` | 一致；qup2/GPIO bit-bang |
| PM8008 I2C SCL | 116 (0x74) | NORTH | `0x0f974000` | 计划 §1.5；pinctrl `qup2_groups` | 一致 |
| `DVIG0`/DVIG 1.1 V EN | 125 (0x7d) | SOUTH | `0x0f57d000` | 计划 §1.5；s0/s2 `cam_vdig-supply` 指向 gpio125 的 fixed regulator（phandle `0x64d`） | 一致；s0/s2 才驱动 |
| 合计 | 22 | 5 SOUTH + 17 NORTH | — | — | 22/22 通过；无 WEST |

说明：`pinctrl-sm8250.c` 中 76/90/125/130 为 SOUTH，其余为 NORTH；与实现 `:310-341` 完全一致。表中未使用的 pin 不会被写（`cam_pin_phys()` 返回 0）。

### 3.2 MCLK 索引 / RCG / CBCR / GPIO（5/5 通过）

RCG 寄存器块内偏移：CMD `+0x0`、CFG `+0x4`、M `+0x8`、N `+0xc`、D `+0x10`；实现实际上只写 CFG 与 CMD。`cam_mclks[]` 见 `sweet_cam.c:140-146`；映射来自 `cam_slots[]` `:148-155`。

| MCLK idx | 实际给 | RCG (camcc) | CBCR (camcc) | GPIO | 核对 |
|---:|---|---|---|---:|---|
| 0 | slot0 main | `0x5000` | `0x5018` | 94 | fdt s0 `CAMIF_MCLK0`；表一致 |
| 1 | slot1 ultrawide | `0x501c` | `0x5034` | 95 | fdt s1 `CAMIF_MCLK1`；表一致 |
| 2 | slot2 front | `0x5038` | `0x5050` | 96 | fdt s2 `CAMIF_MCLK2`；表一致 |
| 3 | **slot4 macro** | `0x5054` | `0x506c` | 97 | fdt s4 `CAMIF_MCLK3`；**MCLK3→slot4 正确** |
| 4 | **slot3 tele** | `0x5070` | `0x5088` | 98 | fdt s3 `CAMIF_MCLK4`；**MCLK4→slot3 正确** |

- 5 槽 reset 与 MCLK 没有按 slot 序号硬编：`cam_slots[s].mclk_idx` 分别是 s0=0、s1=1、s2=2、s3=4、s4=3；`cam_mclks[idx].pin` 94–98。已逐项核对。
- MCLK 产生：`cam_mclk_up:1310-1373` 写 CFG `(cfg & ~0x371f) | 1`（source 晶振、divider 1 → 19.2 MHz）、CMD_UPDATE 并轮询清零；CBCR 置 bit0 并轮询 bit31 off=0；最后把 GPIO 配为 fn1（`CAM_CAM_MCLK_FN`、pull none、2 mA）。与 instantnoodle 参考、计划一致。pre-on（CBCR bit0=1 且 bit31=0）则原样复用、不碰；下电恢复 CFG/CBCR/pin（`:1254-1302`）。

### 3.3 slot / CCI / rail / DVIG / VAF 总表（5/5 通过）

`cam_slots[]:148-155`；scan 顺序 `cam_slot_order={2,0,1,3,4}` `:157`；tier 逻辑 `cam_slot_power_on:1403-1446`、`cam_run_slot:2048-2154`。

| slot | 角色 | addr | 主 bus / 扫描顺序 | reset | MCLK | PHY | VANA / VDIG / CUSTOM1 | DVIG0 | T2 VAF | 核对 |
|---:|---|---:|---|---|---:|---:|---:|---|---|---|---|
| 0 | main | `0x10` | 0 / `0,1,2,3` | 90 | 0 | 2 | l3 2900 / — / l5 1800 | 是（gpio125） | `ldoc9` 2800 | DTS s0：l3、l5、VANA/CUSTOM1、csiphy2、MCLK0/RESET0；一致 |
| 1 | ultrawide | `0x1a` | 1 / `1,0,2,3` | 78 | 1 | 0 | l4 2800 / l1 1050 / — | 否 | — | DTS s1：l4、l1、csiphy0、MCLK1/RESET1；一致 |
| 2 | front | `0x10` | 1 / `1,3,0,2` | 76 | 2 | 4 | l6 2900 / — / — | 是（gpio125） | — | DTS s2：l6、csiphy4、cci-master1/device0、MCLK2/RESET2；一致 |
| 3 | tele | `0x2d` | 2 / `2,0,1,3` | 92 | **4** | 1 | l7 2800 / l2 1050 / — | 否 | `ldoc5` 2800 | DTS s3：l7、l2、csiphy1、cci-master0/device1、MCLK4/RESET3；一致 |
| 4 | macro | `0x3d` | 2 / `2,0,1,3` | 130 | **3** | 3 | l4 2800 / — / — | 否 | — | DTS s4：l4、csiphy3、cci-device1/master0、MCLK3/RESET4；一致 |

**共享电源/时钟**：
- VIO：`ldoa15` 1.8 V，在 T1 起；所有槽过 T1 时投票一次，缓存 `cam_rpmh_ldoa15_done`。
- T0 = PM8008 LDO + DVIG0（如需）；T1 = T0 + ldoa15；T2 = T1 + VAF（仅 s0→ldoc9、s3→ldoc5）。
- DVIG0 1.1 V 由 gpio125 控制，s0/s2 需要；不是 PM8008 的 l*。
- PM8008 EN 由 gpio112（pull-up、输出高）在 mode3 开始时拉高；退出恢复原 CFG/IO。
- l4 由 s1/s4 共享；顺序执行，理论上前一槽已关；P2-2 指出失败路径的 ownership 漏洞。

**PM8008 rail → 消费方对照**（DTS phandle 与计划一致）：

| rail | 目标电压 | 消费方 | 用途 |
|---|---:|---|---|
| l1 | 1050 mV | s1（ultrawide） | VDIG |
| l2 | 1050 mV | s3（tele） | VDIG |
| l3 | 2900 mV | s0（main） | VANA |
| l4 | 2800 mV | s1（ultrawide）、s4（macro） | VANA |
| l5 | 1800 mV | s0（main） | CUSTOM1 / 1.8 V |
| l6 | 2900 mV | s2（front） | VANA |
| l7 | 2800 mV | s3（tele） | VANA |

### 3.4 PM8008 寄存器 / 公式 / 位（除 P1 外均通过）

| 项目 | 计划 / 参考 | 实现 | 核对 |
|---|---|---|---|
| I2C 地址 | chip `0x08`，LDO `0x09`，7-bit | `CAM:77-78`；`pm_read/write` 用 7-bit + R/W | 与 DTS `@8`/`@9` 一致 |
| 寄存器地址宽度 | 2 字节，大端 `[hi,lo]` | `pm_read_reg:854`、`pm_write_reg:888` 均 `reg_bytes=2`；I2C 先发高字节 | 一致（`0x0950` 发 `0x09,0x50`；`0x0016` 发 `0x00,0x16`） |
| REVID | `0x0100`，4 字节，chip 地址 | `PM8008_REVID 0x0100`；`pm_cam_chip_enable:1084` 读 4B | 一致 |
| CHIP_ENABLE | `0x0950`，bit0 | `PM8008_CHIP_ENABLE 0x0950`；读-改-写 OR 1，读回 | 地址/位正确；回滚缺口见 P2-1 |
| LDO 基址 | `0x4000 + 0x100*(n-1)` | `PM8008_LDO_BASE(n)` `:81` | 一致 |
| l1…l7 基址 | 0x4000/4100/4200/4300/4400/4500/4600 | 同左 | 一致 |
| STATUS1 | `+0x08`；bit7 READY、bit5 OCP、bit1:0 mode | `PM8008_LDO_STATUS1 0x08`、`READY 0x80`、`OCP 0x20` `:82-89` | 位定义正确；判定顺序/停止逻辑见 P1-1 |
| VSET_LB | `+0x40 = mv & 0xff` | `:1000`；`PM8008_LDO_VSET_LB 0x40` | 一致（例：2900=0xB54→0x54/0x0b） |
| VSET_UB | `+0x41 = (mv>>8) & 0xff` | `:1002-1003`；`0x41` | 一致（1800=0x708→0x08/0x07；2800=0xAF0；1050=0x41A） |
| MODE_CTL1 | `+0x45`；`[2:0]` 7=normal，保留高位 | `:1006-1007`：`(mode & ~7) \| 7` | 一致 |
| ENABLE | `+0x46`；bit7 使能 | 开：`enable \| 0x80` `:1010`；关：`enable & ~0x80` `:1051-1053`；回读 | 一致（P2-2 为失败后状态处理） |
| READY 轮询 | ≤10 次；间隔 `20 + mv*1000/38400 + 1` µs；`0xff` 重试 | `:917` 公式、`:921-938` 10 次、`:926` 等 | 间隔/次数一致（例 2900 mV：96 µs） |
| 写后回读 | 每字节写后读回；失败重试 4 次、1 ms | `pm_write_reg:887-901`；读/写均 `CAM_IO_TRIES=4` | 一致 |
| l6 地址 | `0x4500`（DTS 笔误 `@4400`） | 使用 0x4500 | **正确** |
| l7 地址 | `0x4600`（DTS 笔误 `@4400`） | 使用 0x4600 | **正确** |

**DTS 笔误证据**（`device-report/fdt.dts`）：`l5@4400` 的 `reg="D"`（27652）、`l6@4400` 的 `reg="E"`（27662）、`l7@4400` 的 `reg="F"`（27672）。unit-address 三处都写成 `@4400`，但 `reg` 字母 D/E/F 对应 0x4400/0x4500/0x4600；实现没有照抄 unit-address，而是使用公式，避免把 l6 误写成 0x4400（会碰到 l5）/ l7 误写成 0x4500（会碰到 l6）。

### 3.5 写白名单与写入口（通过；共 29 个可写寄存器）

`cam_pm_reg_writable():828-846`；唯一写入口 `pm_write_reg():871-905`；`cam_i2c_write_io()` 唯一调用点是 `pm_write_reg:888`（grep 已核对）。`pm_write_reg` 的**双闸**：
1. `cam_mode != 3 || cam_pmic != 1` → `-EPERM`（`:877-881`）；
2. `!cam_pm_reg_writable(addr, reg)` → `-EPERM`（`:882-886`）。

| 设备地址 | 允许的寄存器（绝对地址） | 数量 | 用途 / 调用点 |
|---|---|---:|---|
| `0x08` | `0x0950` | 1 | `pm_cam_chip_enable:1100`、`cam_restore_chip_enable:1132` |
| `0x09` l1 (`0x4000`) | `0x4040, 0x4041, 0x4045, 0x4046` | 4 | `pm_cam_ldo_on:1000-1011`、`pm_cam_ldo_off:1053`（仅 +0x46） |
| `0x09` l2 (`0x4100`) | `0x4140, 0x4141, 0x4145, 0x4146` | 4 | 同上 |
| `0x09` l3 (`0x4200`) | `0x4240, 0x4241, 0x4245, 0x4246` | 4 | 同上 |
| `0x09` l4 (`0x4300`) | `0x4340, 0x4341, 0x4345, 0x4346` | 4 | 同上 |
| `0x09` l5 (`0x4400`) | `0x4440, 0x4441, 0x4445, 0x4446` | 4 | 同上 |
| `0x09` l6 (`0x4500`) | `0x4540, 0x4541, 0x4545, 0x4546` | 4 | 同上 |
| `0x09` l7 (`0x4600`) | `0x4640, 0x4641, 0x4645, 0x4646` | 4 | 同上 |
| 合计 | — | **29** | — |

核对结果：所有写调用都在白名单内；`REVID 0x0100` 仅读，不在白名单；没有额外“厂商/私有”寄存器写；没有直接 `cam_wr32` 写 PMIC（`cam_wr32` 仅用于 TLMM 与 CAMCC 时钟寄存器）；mode 1/2 不可达 `pm_write_reg`。把 `cam_pmic=1` 不加 `sweetcam=3` 时，`pm_write_reg` 仍拒绝；`sweetcam=3` 无 `sweetcam_pmic=1` 时根本不会创建线程/映射，见 3.8。

### 3.6 模式与 dump 核对（mode 0/1/2/3 隔离通过）

| 模式 | 行为 | 写路径 | 可达性/核对 |
|---|---|---|---|
| 0（默认/无参数） | `sweet_cam_init:2267-2270`：`cam_mode=0`，无参数或 0 立即 return；发生在默认值赋值、printf、gate、thread 之前 | 无 | 完全静默、无 map/thread/print；**通过** |
| 1 `sweetcam=1` | 单线程 `cam_look_dump:1892-1931`；映射 4 页；打印 GCC `0x0010b008`、CAMCC `0xc16c/0xc144/0xc148`、5 组 MCLK RCG/CBCR 全量、22 pin CFG/IO 解码（含 fn/pull/drive/OE/in）；无 I2C | 无 | 可达 10 函数；PMIC/RPMh 写 NONE、MMIO 写 NONE、pin 写 NONE；`MODE1_READONLY_PROOF=OK`；**通过** |
| 2 `sweetcam=2` | `cam_probe_dump:1941-2001`：保存 22 pin → 读 PM8008 REVID、CHIP_ENABLE、l1..l7 VSET/MODE/ENABLE/STATUS1 → 恢复 PM EN/SDA/SCL → 每槽只探 nominal/forced 主 bus 当前状态一次 → 恢复 22 pin；可选 `noi2c=1` 回落 mode1 dump | 不写 PMIC、不写时钟/GDSC/AHB、不碰 reset、不调 RPMh；仅临时写 TLMM pinmux 做 bit-bang（CCI 101–108、PM 115/116，及保存/恢复 112/115/116 等），最后恢复 | 可达 34 函数；PMIC/RPMh 写 NONE、clock/power ops NONE；`cam_probe_dump` 不调用 `pm_write_reg`；**通过**（注意临时 pin 写不是“零 MMIO 写”） |
| 3 `sweetcam=3` | 需 `sweetcam_pmic=1`；`cam_run_mode3:2181-2231`：EN gpio112 高 → chip_enable → 按 `{2,0,1,3,4}` 逐槽上电/ID/下电 → 恢复 chip enable 和 pins；默认收尾关 MCLK/reset/rail | PMIC 白名单写、RPMh 投票、TLMM/CAMCC 时钟与 pinmux、reset/EN/DVIG | 可达 58 函数；授权/白名单门均在；**有条件通过**，须先修 P1-1/P2 |
| `sweetcam_nopd=1` | mode3 每槽不关电源/MCLK、不拉低 reset，并且结束时跳过 chip_enable/pins 恢复；显式 WARNING（`:2148-2150,2224-2229`） | 保留现场 | 仅调试、需有人值守；默认 `nopd=0` 收尾；**可接受** |
| `sweetcam_noi2c=1` | 仅 mode2 生效：打印提示后走 `cam_look_dump()`（`:2241-2243`） | 无 I2C | 实现合理；与计划 `:193` 的“look 模式”措辞不一致，列入 P3-2 |
| `sweetcam_dump=1` | 仅 slot4 所有总线都失败后，在最后一条 bus 上读 OV02B10 寄存器 `0x00..0x0f`（8-bit 地址，1B），最多 16 读（`:1773-1791,1834-1836`） | 只读 | 符合“失败 fallback”意图；无 I2C 写；**通过** |

**`cam_probe_dump` 细节**：PM8008 成功读 REVID 才 dump LDO；REVID 无应答时打印提示并继续进行 CCI 当前状态 ID；PM8008 线在 CCI 探测前恢复；每槽只探一条 bus（`cam_bus>=0` 强制，否则 `bus_primary`），不做备选扫描（notes 偏离 #3）；所有 pin 在末尾恢复。当前-state 探测不要求 PMIC 已上电；无应答是正常结果。

### 3.7 时钟 / GDSC / AHB / RPMh 核对（通过）

| 项目 | 地址 / 偏移 | 实现 / 行为 | 核对 |
|---|---|---|---|
| GCC camera AHB CBCR | `0x0010b008`（映射 `0x0010b000` + 0x8） | `cam_ahb_up:1175-1201`：已在（bit0=1, bit31=0）则复用；否则 `v\|1`，轮询 bit31=0，最多 1000×1 ms | 与计划 L352 的 `0x10b008`、instantnoodle 一致；失败返回 FALSE |
| CAMCC GDSC CBCR | `0xc16c` | `cam_gdsc_up:1203-1248`：若 off 或未使能则 `v\|1` 并等 bit31=0；最多 1000 ms | 与 instantnoodle 一致 |
| TITAN_TOP_GDSCR | `0xc144` | 若已 on（bit0=0 && bit31=1）复用；否则清 bit0 collapse，等 `0xc148` bit16 up | 一致 |
| TITAN_TOP_GDSC_CFG | `0xc148` | 轮询 bit16 up，最多 1000×1 ms | 一致 |
| MCLK RCG / CBCR | `0x5000/0x5018`、`0x501c/0x5034`、`0x5038/0x5050`、`0x5054/0x506c`、`0x5070/0x5088` | `cam_mclk_up:1310-1373`、`cam_mclk_down:1254-1302`，见 3.2 | 与计划/instantnoodle 一致 |
| 上电顺序 | AHB → GDSC → MCLK → reset low（1 ms）→ [tier: PM8008 rails → DVIG0 → T1 ldoa15 → T2 VAF] → reset high → delay → ID | `cam_run_slot:2072-2123`、`cam_slot_power_on:1403-1446` | 符合计划 L347；失败时尚未上 rail 的直接返回，已上 rail 的由 `cam_slot_power_off` 清理 |
| 下电顺序 | reset low（1 ms）→ 逆向关 LDO（CUSTOM1, VDIG, VANA）→ DVIG0 low → MCLK down（恢复 RCG/CBCR/pin） | `cam_slot_power_off:1453-1479` | 与计划 L291 一致；共享 rail/pre-on 按 ownership 处理（P2-2 为失败路径缺口） |
| RPMh 投票 | `cam_rpmh_vote:1378-1395` → `sweet_rpmh_vreg_enable(res, mv)`；`ldoa15=1800`（T1）、`ldoc9=2800`（s0 T2）、`ldoc5=2800`（s3 T2）；1 ms settling；缓存 done，投票保持到重启（无 release API） | `:1429-1443` | 参数名/电压/失败处理（打印 ERROR 并返回 FALSE，不误报成功）一致；仅 mode3 可达；**通过** |

- `MCLK` 失败时 `cam_mclk_up` 先回滚自己；`cam_run_slot` 跳过该槽并返回，不释放 reset（`reset` 未拉低），不继续 power-on。AHB/GDSC 保持，供后续槽复用；符合计划 L349。
- `cam_ahb_up`/`cam_gdsc_up` 的轮询 1000 次 × 1 ms；与 instantnoodle 的 1000 ms 超时一致（参考中也有 500 ms 版本，量级可接受）。
- RPMh 缓存/恢复没有 release 路径：这是既有 `sweet_rpmh` API 限制，计划也注明“投票全局只做一次”；不要求 C1 释放。

### 3.8 sensor ID 判据 / 探针 / 优先级（通过）

实现：`cam_probe_data:1489-1557`、`cam_probe_ov02b10:1567-1640`、`cam_read_id_on_bus:1646-1738`、`cam_slot_identify:1794-1838`、`cam_slot_bus_order:1745-1771`。每个探针最多 4 次、间隔 1 ms；一次 bus 的探针失败后，如果 `scan=1` 才换下一 bus；命中的首个接受值即 PASS。1 字节读结果 `one_byte=TRUE`。

| slot | addr | 探针 | 接受值 / 判定 | 结果 |
|---:|---:|---|---|---|
| 0 main | `0x10` | 16-bit reg `0x0016`，2B；失败后 1B 诊断 | 2B：`0x0766`→IMX766、`0x0686`→IMX686；1B 只打印 raw，不 PASS | 与计划 §2.5 一致；无其它接受值 |
| 1 ultrawide | `0x1a` | 16-bit reg `0x0016`，2B | `0x0481`→IMX481 | 一致；无 1B 探针 |
| 2 front | `0x10` | 2B@`0x0016`；失败后 1B@`0x0016`；再失败 1B@`0x0017` | 2B：`0x0615`→IMX615、`0x0616`→IMX616；1B@`0x0016`：`0x06`（高字节）或 `0x15`/`0x16`（低字节）均接受；1B@`0x0017`：`0x15`/`0x16` | 与计划 L315-316 一致；接受 IMX615/616 均合法 |
| 3 tele | `0x2d` | 16-bit reg `0x0000`，2B；失败后 1B 诊断 | 2B：`0x30d5`→S5K3M5；1B 只打印 raw | 一致 |
| 4 macro | `0x3d` | 五读固定顺序（8-bit reg 0x02 1B → 0x03 1B → 0x02 2B → 16-bit 0x0302 1B → 0x02 1B 诊断） | 命中：`0x03`=0x2b；或 `0x02` 2B=0x002b；或 `0x0302` 1B=0x2b；或 `0x02` 1B=0x00 且 `0x03`=0x2b（被后者蕴含）。不把任意寄存器 0x2b 当命中；五读全部执行。优先 2B 命中报告 `0x002b`，否则 1B 报告 `0x2b` | 与计划 L299-303、L316 一致；无放宽 |

- **bus 顺序**：`sweetcam_bus` 强制时只用该 bus；否则 primary 优先，`scan=1` 时追加其余 bus；slot2 明确 `{1,3,0,2}`（sensor2 双总线：自身 bus1 + 备选 bus3 第二），其余为 primary 后按 0..3 顺序补全。`scan=0` 只试 primary（slot2 只试 bus1，不试 bus3；计划 L350 建议对 sensor2 扫到 bus3 时应保持默认 `scan=1`）。**通过**。
- **slot 顺序**：`{2,0,1,3,4}`（前摄先行）符合计划 L187/§2.3.6；`sweetcam_slot=0..4` 只跑该槽；`sweetcam_slot` 默认 -1。**通过**。
- 探测失败/raw 不匹配时的 `last_rc`：见 2.4，不是缺陷。所有探针均未使用 3A/4A 等“宽泛值”或把 0x0000/0xffff 当通过。

### 3.9 安全门 / 写路径 / 参数核对（通过）

| 检查项 | 证据 | 结论 |
|---|---|---|
| `sweetcam` 默认 0 | `sweet_cam_init:2267-2270`；无参数直接 return | 无 printf、无 map、无 thread、无默认值赋值副作用；**通过** |
| 非法参数 | `:2271-2274`（mode 非 1..3）；`:2305-2311`（slot ∉ -1..4、bus ∉ -1..3）；`:2313-2316`（rpmh ∉ 0..2）；`:2317-2323`（delay 钳位 0..5000）；`:2324-2327` 归一化 | 校验在 thread 启动之前；非法输入不落写路径；**通过** |
| mode3 授权硬闸 | `:2299-2303`：`if (cam_mode == 3 && cam_pmic != 1) { printf(refused); return; }` | 在 slot/bus 校验、thread、map 之前；无 map/写/thread；**通过** |
| 写入口双闸 | `pm_write_reg:877-886`：`cam_mode != 3 || cam_pmic != 1` 与白名单 | 缺一拒绝并打印；**通过** |
| 写白名单 | `cam_pm_reg_writable:828-846`；见 3.5 | 29 个寄存器，无越界；**通过** |
| 写后读回 | `pm_write_reg:887-904`，重试 4 次 | 正常路径每字节写后读回；**通过**（失败处理的 P2 见 2） |
| mode1 纯只读 | 可达图 10 函数；无 `cam_wr32`/无 `pm_write_reg`/无 RPMh；`cam_pin_dump` 仅 `cam_rd32` | **通过** |
| mode2 不写 PMIC/不开时钟/不动 reset | 可达图 34 函数，不含 `pm_write_reg`/`cam_mclk_up`/`cam_gdsc_up`/`cam_ahb_up`/`cam_rpmh_vote`/`cam_pin_func`/`cam_pin_push_pull`；无 reset 写 | **通过**；临时 TLMM pinmux 写用于 bit-bang，末尾全部恢复 |
| mode2 写路径边界 | `cam_probe_dump:1941-2001` 调 `pm_read_reg`（只读）、`pm_cam_dump_ldos`（只读）、`cam_read_id_on_bus`（只读 I2C + pinmux） | **通过** |
| RPMh 仅 mode3 | 唯一调用 `sweet_rpmh_vreg_enable` 在 `cam_rpmh_vote:1386`；仅 `cam_slot_power_on:1430-1442` 调用；tier<1 不投 | **通过**；投票失败返回 FALSE 并打印 |
| `sweetcam_nopd` 语义 | 默认 0；1 = 不关 MCLK/不拉低 reset/不关 rail + 跳过 pin/chip 恢复；WARNING | 符合 notes；**通过**（调试危险，文档已标） |
| 参数名/默认值 | `sweetcam_pmic=0`、`slot=-1`、`bus=-1`、`scan=1`、`rpmh=1`、`delay=20`、`nopd=0`、`noi2c=0`、`dump=0`；`cam_delay_ms` 上限 5000 | 与计划表 L185-193 一致；**通过** |
| 附加日志/参数 | 额外打印 `sweetcam_pmic/...`、`sweetcam_dump`、tier 诊断等 | 默认不变；不改变写路径；可接受（偏离 #10） |
| `sweet_rpmh_vreg_enable` 是否已声明/链接 | `sweet_cam.c:47` extern；`bsd/dev/sweet_rpmh.c` 内定义（非 static），已有原型 | 既有符号；待 CI 全链接确认 |

## 4. 构建、补丁与接入核对

### 4.1 补丁结构 / 0191 关系

- `0192` 只改 3 个文件：`bsd/conf/files`（在 `sweet_haptic.c` 后追加 `sweet_cam.c`，cam19 `conf/files:133`）、`bsd/dev/sweet_ufs.c`（extern `:61`、`sweet_haptic_init()` 后调用 `sweet_cam_init()` `:683`）、新增 `bsd/dev/sweet_cam.c`（2337 行）。`integration.diff` 与补丁一致。
- `0191`（`xnu/patches/0191-sweet-io-map-16mb.patch`）只涉及 `osfmk/arm/io_map.c` 的 io_map 容量；0192 的文件集合与其无交集，0192 不调用 0191 新符号，也不依赖其上下文。**结论：0192 可独立于 0191 做文本应用与编译；运行期必须 0191。**
  - 实际干跑：在 post-0191 的 `/root/work/w3/cam19-pre` 与 `/root/work/w3/xnu` 上 `patch -p1 --dry-run` 均无 hunk 失败。没有 pre-0191 树可再跑一次，但 diff 文件集/上下文独立足以判定无文本依赖。
  - 运行期证据：`cam_map_all:1844-1861` 一次映射 `0x0f500000`、`0x0f900000` 两个 1 MB tile，`0x0ad00000` 64 KB CAMCC，`0x0010b000` 4 KB GCC，总计 **2,166,784 B**。旧 8 MB io_map 无法覆盖 `0x0f500000`/`0x0f900000`/`0x0010b000` 等；无 0191 时会映射失败并打印 `is 0191 16 MB io_map in this kernel?`，不会进入后续上电写。**不要在没有 0191 的镜像上启用**，也不要在 0191 CI 未绿时提交 0192。

### 4.2 条件编译、头文件、类型、链接

| 检查点 | 结果 |
|---|---|
| `#if defined(ARM64_BOARD_CONFIG_SWEET)` 守卫 | `sweet_cam.c:28` 开头、`:2337` 结尾；`sweet_ufs.c` 整文件也在 `:21-850` 守卫内，与 haptic 同模式；其他 board 不会编入/引用 |
| `conf/files` 位置 | 紧跟 `sweet_haptic.c`、`standard`，cam19 的 `bsd/conf/files:133`；H1 同模式，不破坏既有行 |
| `uio_setresid` 类 H1 教训 | 未使用；无隐式声明扫描漏项 |
| `thread_set_thread_name` | 在 WSL XNU 头文件下有声明，`-Werror` 通过（H1 教训已规避） |
| `thread_terminate` | `sweet_cam.c:45` 显式 extern（头文件未声明）；`osfmk/kern/thread_act.c:251` 有定义，符号存在 |
| `ml_io_map` | `sweet_cam.c:43` 显式 extern；链接期由 osfmk 提供；返回 `vm_offset_t` |
| `sweet_rpmh_vreg_enable` | `sweet_cam.c:47` extern；`bsd/dev/sweet_rpmh.c:407` 定义、`:27` 原型 |
| `delay` / `delay_for_interval` | `#include <kern/clock.h>`；WSL `-Werror` 通过；`delay(4)` 是 4 µs（对照 `osfmk/kern/clock.c:1632-1636`）；`delay_for_interval(us, NSEC_PER_USEC)` 同参考 |
| 新头文件/Makefile | 无；只改 `conf/files` 与新 `.c` |
| 未定义函数 | 未发现；所有非 static 外部符号均已有定义/声明（全链接仍需 CI 验证） |
| `sweet_ufs.c` 接入 | `extern void sweet_cam_init(void);` 在文件顶部（diff hunk `@@ -58,6 +58,7`）；调用在 `sweet_haptic_init()` 之后、`return 0` 之前（`@@ -676,6 +677,10`）；haptic 与 camera 线程并发启动，无共享数据，仅日志交错 |

### 4.3 编译/检查结果

- `.tmp/camera-c1-impl/selfcheck.log`：
  - `clang -fsyntax-only`（H1 flags，plain + strict）：`sweet_cam.c`/`sweet_ufs.c` 均 `rc=0 errors=0 warnings=0`。
  - 静态 callgraph：395 函数，34866 B；mode1 10 函数、mode2 34 函数、mode3 58 函数。
  - `reachability.txt`：mode1 `MODE1_READONLY_PROOF=OK`；mode2 `MODE2_NO_PMIC_CLOCK_RESET_PROOF=OK`（但文字“no pinmux change”不精确，见 P3-2）。
- **复核重跑**：在 `.tmp/camera-c1-impl` 的 `check.sh` flags 基础上追加 `-Werror`（Ubuntu clang 18.1.3），`sweet_cam.c` 与 `sweet_ufs.c` 均 `rc=0`、无诊断（0 error / 0 warning）。这是对所有启用的 warning 升级为错误的通过。
- CI 日志实际 flags（`logs/ci-job-0191-full.log`）：
  - `:1427`、`:1434` 是 dtrace/libelf 的 x86_64 编译，带 `-Werror -Wshadow`；与内核 camera 文件无关。
  - 真正的内核编译行（如 `:16480`、`:16555`、`:17135`）使用 `-Weverything` + 大量 `-Wno-error=...`，**命令行中没有全局 `-Werror`**（只对个别 warning 设 no-error）；未找到 0190 日志，无法比较 0190 的 flags。
  - 因此不能仅凭“CI 未开全局 Werror”放松要求；复核的 strict+`-Werror` 是更强的语法层证据。仍缺 Apple clang 版本差异、完整 XNU 链接、以及 0192 提交后的 CI 构建。
- 补丁验证（`patch_verify.log`）：`patch tree identical to cam19`、`cmp OK` 三文件、`ALL PATCH VALIDATION CHECKS PASSED`；clean copy 的 `git apply --check` 通过。`cam19` 本身非 git 仓库；未把验证树里的旧 `*.orig`（`sweet_amfi.c.orig`/`sweet_touch.c.orig`）当成本补丁遗留。

### 4.4 与 `sweet_haptic.c` 的一致性

- `sweet_haptic.c:4-5` 明示 GPIO 60/61/47/72（south）全部由 haptic 自用；`sweet_haptic.c` 无 `PM8008`/`pm8008`/`rpmh` 引用；不碰相机 22 pins。相机 22 pins 无 47/60/61/72。并发启动无共享 pin/PMIC/总线/变量。
- 接入位置与 haptic 一致：UFS mount 路径 init、`conf/files` 顺序、独立 kernel thread、`thread_set_thread_name`、日志前缀、boot-arg `PE_parse_boot_argn` 风格。`sweet_cam_init()` 返回值 void，与 haptic 一致；失败只打印/拒绝，不影响 UFS 挂载。**通过**。

## 5. 偏离清单（对照 `notes-for-main.md` §2）

| # | 偏离项 | 代码/风险复核 | 判定 |
|---:|---|---|---|
| 1 | MCLK/reset 按槽局部操作，不在入口统一先关所有 MCLK/reset 低（计划 L290 字面） | 每槽 `cam_mclk_up`/reset low 再操作，pre-on MCLK 不抢；下电恢复；未实测 bootloader 遗留态。偏离有合理动机（不抢别人时钟），但未做真机验证 | **可接受，需记录** |
| 2 | LDO 已开（pre-on）不改写，只读复用 | 保守、避免降别人电压；若电压/模式不符只 WARNING、ID 可能失败，不造成写入风险 | **可接受** |
| 3 | mode2 不扫备选 bus | mode2 只探 primary/forced 一次；`scan` 仅 mode3；计划“当前状态尝试一次”可解释 | **可接受** |
| 4 | mode2 结束恢复所有 pin | 在 PM8008 dump 后先恢复 112/115/116，再探测 CCI，最后全恢复；更安全，且 mode2 结果不残留 pinmux | **可接受** |
| 5 | 探针 NACK 也重试（最多 4 次） | 正常路径无误报；最坏耗时增加；与“4 次重试”计划一致或更宽容 | **可接受** |
| 6 | OV02B10 采用五读 + 优先级判定，不扩大接受值 | 五读全执行，仅固定寄存器命中；不把任意 0x2b 当 OV；2B 命中优先；与计划一致 | **可接受** |
| 7 | IMX615/616 增加 0x16 接受项，并接受 1B 0x0016 高/低字节与 0x0017 | 计划允许 615/616 两种；0x16 是合法型号；无其它 sensor 误报（s0 期望 0x0766/0x0686、s1 0x0481、s3 0x30d5、s4 0x002b） | **可接受** |
| 8 | `scan=0` = 只探 primary，失败即结束该槽总线尝试；`slot` 仅跑指定槽 | 与计划参数语义一致；`slot2` 在 scan=0 时不试 bus3，使用时需注意（默认 scan=1） | **可接受** |
| 9 | tier 按槽升级（同一槽 T0→T1→T2）而非“全局先 T0 全部槽，再 T1 重试失败槽”；`cam_tier_reached` 让后续槽从已成功 tier 起 | 单槽能跑通、后槽复用高 tier；投票缓存；无 release API；计划 L289 本身写“成功即停在该 tier 供后续槽沿用”，两种语义混用。无功能阻断，但真机上某槽以高 tier 成功会跳过后续槽的 T0 观察，C1 诊断数据需知情 | **可接受，需记录/真机确认** |
| 10 | 增加 `sweetcam_dump` 与额外日志/汇总字段 | 默认 0，不改变默认路径/写权限；`dump` 只读；日志更利于 C1 | **可接受** |
| 11 | mode1 额外读 `0xc16c`/`0xc148`（计划 L352 只列 0xc144、0x10b008、MCLK、pins） | 只读；用于诊断 GDSC 全状态；无副作用 | **可接受** |
| 12 | 失败处理：notes 称“GDSC/时钟失败直接放弃该槽…不尝试其它槽” | 实际 `cam_scan=1` 时 `cam_run_mode3:2218-2220` 继续后续槽；更健壮但文档写反（P3-2）。AHB/GDSC/MCLK 未上电时无 rail 泄漏，返回前不释放 reset（reset 未拉低），合理 | **可接受（文档须修）** |

补充：计划 L193 的 `sweetcam_noi2c` 写成“look 模式跳过 I2C”，实现是 mode2 下跳过并回退 mode1 dump；实现语义更实用，建议只改文档（P3-2）。

## 6. 提交 CI / 上机建议

### 6.1 提交顺序

1. **先等 0191 CI 绿**：当前等待对象是 run 135（`980278b1`，`in_progress`）或之后最新 run，不是已取消的 run 133（`5097e944`）。确认 `980278b1` 的树包含 0191 + prebuilt 修复，并查看 0191 的构建/链接结果。
2. **修 P1-1**（必须）与 **P2-1/P2-2**（建议，改动小），同步修 P3-2 文档；P3-1 若时间允许一并加总 deadline。
3. 重新生成 `sweet_cam.c`/`0192-sweet-cam-c1.patch`，更新哈希；重跑 strict+`-Werror` 与补丁干跑。
4. **等 run 135 完成、且不在 CI 活跃窗口时**再 commit/push 0192；避免 push 取消 in-progress run。若 run 135 失败，先处理失败原因。
5. 0192 CI 成功后，再进入真机验证；本复核不建议在 P1 修复前让 mode3 上机。

### 6.2 上机步骤（在 0191 已进镜像且 CI 绿之后）

1. **mode 1**（零写）：`sweetcam=1`。核对：`GCC 0x10b008`、`camcc 0xc144/0xc148/0xc16c`、5 组 MCLK、22 pin 地址读数是否合理；115/116、112 初态；是否已有 MCLK 开启（pre-on 识别）。
2. **mode 2**（只读 bit-bang）：`sweetcam=2`；可选 `sweetcam_noi2c=1` 对照纯看寄存器。核对 PM8008 REVID/CHIP_ENABLE/LDO 状态；若 PM8008 无应答，对照 EN gpio112 初态；不要把无应答当代码故障。
3. **mode 3 首测**：先修 P1/P2，且需要用户明确授权（PMIC 写 + RPMh 投票 + 上电）。建议：
   - 先单槽、T0，最小变量：`sweetcam=3 sweetcam_pmic=1 sweetcam_slot=2 sweetcam_rpmh=0`（前摄；只上 l6+DVIG0，不投 RPMh）。
   - 正常后再 `sweetcam=3 sweetcam_pmic=1 sweetcam_slot=2`（观察 T0→T1 ldoa15）。
   - 再按 `sweetcam_slot` 单槽验证 main（含 VAF ldoc9）、tele（含 VAF ldoc5），最后 `sweetcam=3 sweetcam_pmic=1` 全槽（默认顺序 2,0,1,3,4，scan=1）。
   - 不建议首测使用 `sweetcam_nopd=1`（会保留上电/pin 状态）；仅在有人值守、明确要抓状态时用，并在结束前确认电源已下。
4. 观察串口日志：`SWEET CAM:` 前缀的 tier/rail/ready/OCP、reset、MCLK、ID raw、summary。若出现 OCP，当前未修版本会继续；修复后应立即停。

## 7. 实际运行的命令与输出摘录

以下均为本次复核实际执行或从交付日志中直接读取；CI 查询时间为 2026-12-30 22:23–22:27（Asia/Shanghai）。PowerShell 下 `$?` 不是命令退出码，干跑也没有用 `$LASTEXITCODE` 另取；以无 hunk 失败和既有 `patch_verify.log` 为准，不把输出里的 `True` 当数字 rc。

### 7.1 哈希/行数

```text
$ wsl bash -lc 'cd .../hackios-pdrm00 && sha256sum xnu/patches/0192-sweet-cam-c1.patch .tmp/camera-c1-impl/sweet_cam.c .tmp/camera-c1-impl/integration.diff .tmp/camera-c1-impl/notes-for-main.md'
6350cdf0d24f6d76db88b3526c889df526483145db42400aaa461980e06c01d8  xnu/patches/0192-sweet-cam-c1.patch
340370f319807bfd9050674c29bc2da4fe5ebec6550a45eef3ac25058cda397a  .tmp/camera-c1-impl/sweet_cam.c
fc82476e41db913b9025cd05694709fae098c38171912894a15d7280be9e7c06  .tmp/camera-c1-impl/integration.diff
a163a4043d9ff876cee92a72f24ab2d079d6488baee67ff2084fc5d96e35ff28  .tmp/camera-c1-impl/notes-for-main.md
```

`0192-sweet-cam-c1.patch` = 2378 行 / 80234 B；`.tmp/camera-c1-impl/sweet_cam.c` = 2337 行；`notes/M13-camera-c1-plan.md` = 542 行；`notes-for-main.md` = 384 行。

### 7.2 补丁干跑（22:25 重跑）

```text
$ wsl bash -lc "cd /root/work/w3/cam19-pre && patch -p1 --dry-run < .../xnu/patches/0192-sweet-cam-c1.patch"
checking file bsd/conf/files
checking file bsd/dev/sweet_cam.c
checking file bsd/dev/sweet_ufs.c
# 无 reject / 无 hunk failure

$ wsl bash -lc "cd /root/work/w3/xnu && patch -p1 --dry-run < .../xnu/patches/0192-sweet-cam-c1.patch"
checking file bsd/conf/files
checking file bsd/dev/sweet_cam.c
checking file bsd/dev/sweet_ufs.c
```

`patch_verify.log` 尾（交付日志）：

```text
patch tree identical to cam19
cmp OK ...
ALL PATCH VALIDATION CHECKS PASSED
```

### 7.3 编译/自检（交付日志 + 复核重跑）

```text
$ cat .tmp/camera-c1-impl/selfcheck.log   # 节选
Ubuntu clang version 18.1.3 (1ubuntu1)
plain: bsd/dev/sweet_cam.c rc=0 errors=0 warnings=0
plain: bsd/dev/sweet_ufs.c rc=0 errors=0 warnings=0
strict: bsd/dev/sweet_cam.c rc=0 errors=0 warnings=0
strict: bsd/dev/sweet_ufs.c rc=0 errors=0 warnings=0
analyzer rc=0
callgraph functions: 395, bytes: 34866
=== reach(cam_look_dump): 10 functions
    PMIC/RPMh writes: NONE
    MMIO writes:      NONE
    pin writes:       NONE
    MODE1_READONLY_PROOF=OK (no write sink reachable)
=== reach(cam_probe_dump): 34 functions
    PMIC/RPMh writes: NONE
    clock/power ops:  NONE
    MODE2_NO_PMIC_CLOCK_RESET_PROOF=OK (...)
```

复核重跑（`check.sh` 的 H1 flags + `-Werror`，clang 18.1.3）结果：`sweet_cam.c: rc=0，0 diagnostics`；`sweet_ufs.c: rc=0，0 diagnostics`。

CI 日志 flags 摘录（非本次执行，读取 `logs/ci-job-0191-full.log`）：

```text
# dtrace/libelf 的 x86_64 编译（与 camera 无关）
... -Werror -Wshadow ...
# XNU kernel 编译（存在 -Weverything，但无全局 -Werror）
... -Weverything -Wno-error=... ...
```

### 7.4 原素材/参考对照

```text
$ grep -nE 'pm8008|PM8008|rpmh|RPMh' /root/work/w3/haptic19/bsd/dev/sweet_haptic.c
# 无匹配；haptic 引脚见 sweet_haptic.c:4-5（gpio60/61/47/72）
```

```text
$ nl -ba %TEMP%/instcamsrc/instantnoodle_i2c.c | sed -n '155,165p'
159  instantnoodle_gpio_function(struct instantnoodle_pin p, unsigned function, unsigned pull, unsigned ma)
161      wr(pin_base(p), pull | (function & 0xf) << 2 | (ma / 2 - 1) << 6);
```

`device-report/fdt.dts` 关键行（节选）：sensor0 25978–26017；sensor2 26269–26304；sensor3 26306–26343；sensor4 26345–26379；PM8008 `@8` 27538、chip@900 27553、`@9` 27592、regulator 27601；`l5@4400 reg="D"` 27652、`l6@4400 reg="E"` 27662、`l7@4400 reg="F"` 27672。

### 7.5 CI 状态（GitHub API，22:23–22:27 快照）

| run | id | sha | 事件 | 状态 | 备注 |
|---:|---|---|---|---|---|
| 133 | 52752585920 | `5097e944` | push | completed / **cancelled**（attempt 7） | updated 14:17:43Z；被 980278b1 新 push 取消 |
| 134 | 52768228502 | `980278b1` | push | completed / cancelled | 被同 commit 的 workflow_dispatch 取代 |
| 135 | 52768272679 | `980278b1` | workflow_dispatch | **in_progress**（attempt 1） | build started 14:18:23Z；22:27 仍运行 |

`compare/5097e944...980278b1`：`status=ahead, ahead_by=2, behind_by=0, total_commits=2`；files 仅 `.github/workflows/xnu.yml`、`notes/next-session.md`；commits 为 notes 更新 + ci runner input。因此 `980278b1` 包含 `5097e944` 的 0191+prebuilt 修复。

## 8. 最终判断

- **可以进入“修完再提交 CI”的阶段**：数据表、电源/时钟映射、ID 判据、白名单和模式隔离都对；实现质量明显高于“能跑就行”的原型，且自动可达性证明覆盖了关键安全属性。
- **不能直接按现状提交上机 mode 3**：P1-1 必须先修；P2-1/P2-2 强烈建议一起修；P3 两项为稳健性/文档项。
- **不等待/不取消 run 135**：下次 push 前务必确认 CI 空闲且 0191 绿灯；本次复核没有做任何 commit/push/CI 操作。
- **所有结论以本报告记录的静态/构建证据为限**；`sweetcam=1/2` 的零写属性来自可达性分析与代码审阅，仍建议在 0191 镜像上先跑 mode1 证实。
