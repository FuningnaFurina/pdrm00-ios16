# M11-BT-W2/W3 — QCA6390 蓝牙 W2/W3 前瞻设计与落地方案

> 2026-12-30 · 只读前瞻研究，未改代码、未碰手机/USB/adb/fastboot/CI；唯一写入：本文件。
> 基线：`0189-sweet-bt-w1.patch` 已提交且 CI 成功；`m7c11`（k66，含 0188+0189，cmdline 含 `sweetbt=5`）已构建，**待现场测试**（见 `notes/next-session.md` 19:10 段）。
> 先读：`notes/M11-bt-plan.md`（总计划）、`notes/M11-bt-w1-draft.md`（W1 草稿）。
> 证据等级：**[已核实]** = 本次读 apollo 补丁/源码或只读 QEMU 量到；**[推断]** = 由 apollo 行为、plist 或源码推断；**[待实测]** = 必须 CI/真机确认。

---

## 0. 结论（TL;DR）

1. **W2 不是“写一个 `/dev/hakios-bt`”**。W2 是三条并行但互相咬合的链：
   - **内核 H4 端点**：stream kernel control **`com.sweet.bluetooth`**（`socket(AF_SYSTEM, SOCK_STREAM, SYSPROTO_CONTROL)` + `CTLIOCGINFO`，不是 `/dev` 设备节点）+ 一个 1 ms 轮询的 `bt_control_worker`；同时发布 IOKit 节点：`IOService` **name `bluetooth`**（`SweetBluetooth.cpp`），属性 `local-mac-address`、`SweetBluetoothSupportedCommands`、`transport-speed`、`SweetBluetoothReady`、`compatible="qca,qca6390"`。
   - **用户态注入 + `libsweet-bt.dylib`**：给 `bluetoothd` 设 `BT_HCI_TRANSPORT=H4:POSIX:com.sweet.bluetooth,115200` 并修补其内存中的 H4 transport 表；把 **BlueTool 的 `main()` 换成自己的 XPC responder**。
   - **内核本地应答/修正**：0141（Broadcom `0xfcxx` vendor、`0x0c5a`/`0x0c5b`、Supported Commands octet 18 `|=0x0c`、`sweetbtfake=`）、0142（`transport-speed` 4 字节 OSData）、0143（本地答 `0x204a`，防 extended advertising 禁 legacy 扫描）。0145（921600）和 0144（定时 sync）是 W3 的“可用/持久”补丁。
2. **“必须替换 BlueTool”是硬约束，不是优化**。Apple 原版 BlueTool 只会驱动 Apple 自己的传输，打不开 `com.sweet.bluetooth`；apollo 的 boot 69–73 证明：只把 `bluetoothd` 读 `result` 的旧权宜 gate（`0x272580`）改成 0，会卡在 controller init/power-on，最终必须由 `libsweet-bt` 在 BlueTool 进程内接管 `main`、以 `com.apple.BlueTool` 注册 XPC，`RunBuiltinScript boot/init` 在控制器就绪时回 0，`deepsleep` 回 0（否则 “Clean power off failed” → `abort()`）。
3. **root30 现状（只读 QEMU 已核实）与 M11 总计划的早期假设不同**：root30 的 `com.apple.bluetoothd.plist`、`com.apple.BlueTool.plist` 都在且**未被禁用**；`disabled.plist` 没禁 bluetoothd/BlueTool，也没有 `fairplayd.H2` 条目；`/usr/local` 不存在。**因此 apollo 的 `bt-on`/`launchd-disabled-bt` 那一套不需要照搬**；W2 启动侧只需（a）root30 放 `/usr/local/lib/libsweet-bt.dylib`，（b）cmdline 加 `sweetinject=...`、`sweetnull=...`。不要改 `disabled.plist`。
4. **20H392 用户态偏移与 root30 对上了**（本次逐个量过）：`bluetoothd` H4 transport 表 `0x844228`（`0x844850` 指向它）、旧权宜 gate `0x272580`、`BlueTool` LC_MAIN entryoff `0x1c110`、首字 `0xd10143ff`、`_os_log_impl` GOT `0x7f5438`——全部与 apollo 20H392 的库一致。`sweet_bt_inject.c` 可直接用；库仍应自检（见 §3.4）。
5. **W2 首轮不要开 921600**：0190（W2 内核）+ 0191（注入）先以 `sweetbtbaud=115200` 跑通；0145（0192）作为下一道门。即使 W3 切到 921600，**用户态 env 与 IOKit `transport-speed` 永远保持 115200**；0145 实际**仍然只接受 termios 115200**（只改注释）。
6. **建议补丁拆分**（编号以当时下一个可用号为准；截至 0189，下列逻辑号 0190–0193）：
   - `0190-sweet-bt-w2-h4`：W1 之上加 step 6（`com.sweet.bluetooth` + `bt_control_worker`/callbacks）+ `SweetBluetooth.cpp` + 0141 + 0142 + 0143（**不含** 0145/0144）。
   - `0191-sweet-bt-inject`：0114 的 BT 注入部分（`kern_exec.c` + `sweet_amfi.c`；可选带 0124 的 `0x60`）。与 0190 可并行，互不依赖。
   - `0192-sweet-bt-w3-speed`：0145（依赖 0190；把 0190 里的 2 参数 NVM helper 改为 3 参数）。
   - `0193-sweet-sync`：0144（独立，W3 持久化）。
   - 不建议把 0190 和 0191 合成一个补丁：出问题时无法区分“内核 H4 没通”还是“注入没生效”。
7. **工作量**：W2 内核约 650–780 行（step6 ~400 + 0141/0143 ~170 + C++ ~90），1.5–2.5 天；注入补丁 ~100–120 行 + lib 构建/root30 准备 1–1.5 天（可并行）；W3 切速 0.5–1 天、sync 0.25–0.5 天；端到端音频/重启 0.5–1 天。总计约 **4–6 个工作日 / 4–8 次 boot**（含排错回退），与 `M11-bt-plan` 的 W2 3–5 天、W3 0.5–2 天估算一致。

---

## 1. 当前基线与 root30 实测

### 1.1 W1（0189）状态

- `xnu/patches/0189-sweet-bt-w1.patch`（1,342,800 B）已提交；`w3/xnu` 现场树已应用；CI run 52731347272 attempt 2 成功；`m7c11`（k66）已构建，cmdline 末尾含 `sweetbt=5`。
- 0189 共 6 个文件：新增 `bsd/dev/sweet_bt.c`（34,650 B）、`sweet_bt.h`（3,995 B）、`sweet_bt_fw_data.h`（1,284,575 B）；改 `bsd/conf/files`（`sweet_bt.c standard`）、`bsd/dev/sweet_rpmh.c`（`sweet_rpmh_bt_power()` 四路轨 + `rh_lookup` 放宽）、`bsd/dev/sweet_ufs.c`（`sweet_wifi_init()` 后 `sweet_bt_init()`）。
- W1 的 `sweet_bt.c` 共 1006 行（`.tmp/bt-w1-draft/sweet_bt.c`，与 0189 字节一致）；`sweet_bt.h` 149 行。**没有** step6、`SweetBluetooth.cpp`、0141/0143 本地应答、0145 速度、0144 sync、任何注入机制。
- 当前 m7c11 的 W1 验证仍是 W2 的必要前提：若 W1 的 step 5（固件/扫描）都未过，W2 不应先烧一轮 boot；但 **0190/0191 的源码移植与静态校验可立即并行开始**，不必等手机。

### 1.2 root30 只读 QEMU 实测（本次新增，回答“当前盘上是什么样”）

方法：WSL 中只读挂载 `/root/work/ios16/root30.img`（另备 `/mnt/d/hackios-images/ios16-root30.img`），用 QEMU 读 HFS+，不写镜像、不碰手机。以下是 2026-12-30 的结果。

| 项目 | 实测结果 | 对 W2 的含义 |
|---|---|---|
| `/usr/sbin/BlueTool` | **存在**，9,760,944 B；md5 `aef4ae9257d270466bdec11b719ff1ff`；sha256 `5eec00a4a2a710688bc5ee453c1f3c875966374258b3d455f4347a7458cbff90` | 不需要替换这个文件；由 lib 在进程内接管 `main()` |
| `/System/Library/LaunchDaemons/com.apple.BlueTool.plist` | **存在**（bplist，269 B）。Label `com.apple.BlueTool`；`ProgramArguments=["/usr/sbin/BlueTool","-R"]`；`UserName=mobile`；`MachServices=["com.apple.BlueTool"]`；`EnablePressuredExit=true`；`POSIXSpawnType=Adaptive`；`ThrottleInterval=0` | launchd 按 XPC 需求拉起 BlueTool；`sweetinject` 目标名 `BlueTool` 对得上；`deepsleep` 必须回 0 |
| `/System/Library/LaunchDaemons/com.apple.bluetoothd.plist` | **存在**（bplist，1187 B）。Label `com.apple.bluetoothd`；`ProgramArguments=["/usr/sbin/bluetoothd"]`；`UserName=mobile`；`RunAtLoad=true`；`KeepAlive={SuccessfulExit=false}`；`POSIXSpawnType=Interactive`；`EnableTransactions=true`；`MachServices` 含 `com.apple.bluetooth.connections` / `com.apple.bluetooth.discovery` / `com.apple.server.bluetooth*` 等 | **没有直接写 BlueTool 路径**；BlueTool 由 bluetoothd 通过 XPC 服务名按需触发。**不必改 plist** |
| `/usr/sbin/bluetoothd` | **存在**，8,948,576 B；md5 `72616c96969fa8fba5c6ee7767f6ac92`；sha256 `8b7c0a0bea51544db82269d7f2775ab7996b8740927283428c4753e032df3a8f` | 不改文件；由 lib 在进程内修 H4 transport 表 |
| `/System/Library/LaunchDaemons/disabled.plist` | 459 B；**未禁用 bluetoothd 与 BlueTool**。仅见 `magicswitchd.companion`、`otpaird`、`dhcp6d`、`bootpd`、`relevanced`=true、`ftp-proxy-embedded`=false；**无 `fairplayd.H2` 项** | 早期 M11 计划假设要像 apollo 一样“bt-on”解除禁用；**本 root30 不需要，不要套用 apollo 的 disabled.plist 覆盖** |
| `/usr/local` | **不存在**（因此 `/usr/local/lib` 不存在） | W2 需创建 `/usr/local/lib/` 并放 `libsweet-bt.dylib`；W2 在 root30 上只需新增这一个库文件，不动其它 root30 文件 |
| `/usr/lib/libvmhook.dylib` | 存在 | 与本任务无关，说明 root30 已带用户态 hook，但无 `sweetinject` |
| `/usr/libexec/bluetoothuserd` | 存在，240,752 B；md5 `72f3c650bcbd97c418b8ad92c77b372b` | W2 不需要动；等 W3 端到端再看是否可关 |
| `/System/Library/xpc/launchd.plist` | 含 `com.apple.BlueTool`、`com.apple.bluetoothd` 等服务声明 | 与 plist 一致，XPC 名可用 |

补充证据：

- 之前的 root30 串口日志（`logs/serial-root29*`）里 `bluetoothd` 被 launchd 反复 `exec`，而 `BlueTool` 0 次命中；说明 root30 **本来就在尝试启动 bluetoothd**，不需要 bt-on 才启用。BlueTool 未出现是因为 bluetoothd 尚未走到/或 XPC 未成功（早期日志里可见 `XPCServiceConnection (com.apple.BlueTool) finalized` 循环的迹象，**[待实测]** 当前 root30 的具体行号/次数以实机为准）。
- `fairplayd.H2` 在当前 `disabled.plist` 里不存在；apollo 的 `bt-on.txt`/`launchd-disabled-bt.plist` 是早期需要（禁 fairplayd.H2 并确保 bluetoothd 不被禁），**不是 W2 的功能前置**。若未来重建 root30 后 `disabled.plist` 发生变化，再按 §3.3/§6 复核。

### 1.3 20H392 偏移逐项核对（root30 二进制，只读）

| 对照点 | 地址/值 | 实测 | 结论 |
|---|---|---|---|
| `bluetoothd` H4 transport 表项 | `0x844228` 起：id=1、name ptr→`"H4"`、`+0x60` 槽=0；`0x844850` qword 指向该表 | 字节吻合；`+0x60` 为 0 | **[已核实]** 与 apollo 20H392 同构；`fix_h4_transport()` 可原位填槽 |
| 旧权宜 `result` gate | `0x272580` 首字 `0x940fbb92`（`bl 0x...`）；后一条 `0xaa0003f4` | 字节吻合 | **[已核实]** 仅作后备对照；W2 不依赖此 patch |
| `_os_log_impl` GOT 槽 | `0x7f5438` qword `0x8010000000000287` | 非零 chained pointer | **[已核实]** 槽存在且已绑定；库会 `dlsym` 比对后才 hook（`sweetbtlog=1` 诊断用） |
| `BlueTool` LC_MAIN entryoff | `0x1c110`；首字 `0xd10143ff` | 完全一致；4 对齐 | **[已核实]** 库仍按 Mach-O header 动态找入口，不靠硬编码 |
| `BlueTool` 大小/哈希 | 9,760,944 B / md5 `aef4ae...` | 见 §1.2 | **[已核实]** |

结论：`sweet_bt_inject.c` 里 20H392 的硬编码偏移可以直接沿用；但库必须保留“首字/表项自检，失败就打印并不改内存”的安全逻辑。若以后 root30 重建换 OS build，先重跑上述四项核对。

### 1.4 w3 树可用性核对

- `/root/work/w3/xnu` 已到 0189；存在 `bsd/dev/sweet_bt.c/h`、`sweet_bt_fw_data.h`。**没有** `iokit/Kernel/arm/SweetBluetooth.cpp`，`iokit/conf/files.arm64` 无 SweetBluetooth 行。
- `bsd/conf/files`：`kern_control.c optional networking`、`kpi_mbuf.c optional sockets`、`kpi_socket.c optional sockets`；`bsd/sys/kern_control.h`、`kpi_mbuf.h`、`termios.h`、`ttycom.h` 都在。WiFi 已在用 socket/网络栈，但 `networking`/`sockets` 是否进入本内核配置 **需第一次 CI 链接日志确认**（**[待实测]**；若未编入，需查 build config 而不是硬改补丁）。
- `bsd/kern/sweet_amfi.c` 目前有 `sweet_amfi_policy_register()`（约 448 行；注册 `"SWEET AMFI"` 与 `"Sandbox"`），includes 里**没有** `pexpert/pexpert.h`、未解析 `sweetinject`。`bsd/kern/kern_exec.c` 的 `exec_extract_strings` 约在 5583 行、env 循环 `ip_envc++` 在 5751 行、NULL 槽注释在 5754 行、前向声明约 376 行。
- `sync_internal` **可用**：`bsd/vfs/vfs_syscalls.c:238` 声明 `__private_extern__ int sync_internal(void);`，3251 行定义；`sweet_ufs.c` 已 extern `hz`，已用 `tsleep`/`kernel_thread_start`/`PE_parse_boot_argn`；`sweet_log_start` 在 807 行、`sweet_ufs_init` 在 591 行（661 行调用 log start）。
- `sweetnull` 已存在于 w3 `bsd/dev/mem.c:160`（默认名单只有 `backboardd,SpringBoard`，128 B 缓冲）；`sweetbtlog`/`sweetinject` 在当前内核源码里没有解析点。
- 当前 `m7c11` cmdline 已带 `rootrw=1`/`ufsrw=1` 类参数（沿用现有设置）；0144 的线程要求 `su.writable` 为真。

---

## 2. W2 目标架构（先把“谁跟谁说话”画清）

```
 bluetoothd（root30, mobile）
   ├─ 环境（由 libsweet-bt 注入）:
   │     BT_HCI_TRANSPORT=H4:POSIX:com.sweet.bluetooth,115200
   │     BT_BAUDRATE=115200
   ├─ 1) socket(AF_SYSTEM, SOCK_STREAM, SYSPROTO_CONTROL)
   │     ioctl(CTLIOCGINFO "com.sweet.bluetooth") + connect
   │  2) HCI H4 字节流  ────────────────►  kernel control "com.sweet.bluetooth"
   │                                             │
   │                                   bsd/dev/sweet_bt.c
   │                                   bt_control_worker（1 ms 轮询）
   │                                     ├─ TX ring → sweet_bt_h4_push → bt_uart_tx → SE6 → QCA6390
   │                                     ├─ RX bt_rx_frame → ctl_enqueuedata → bluetoothd
   │                                     ├─ 本地答 0xfcxx / 0x0c5a / 0x0c5b / 0x204a
   │                                     └─ IBS 0xfd/0xfe/0xfc
   │
   ├─ 3) IOKit registry（名字 "bluetooth"，SweetBluetooth.cpp）
   │     local-mac-address / SweetBluetoothSupportedCommands /
   │     transport-speed (4B OSData 00 c2 01 00) / SweetBluetoothReady
   │
   └─ XPC 服务 com.apple.BlueTool
          │  launchd 按需拉起 /usr/sbin/BlueTool（libsweet-bt 已注入）
          ▼
       libsweet-bt 的 bluetool_main（LC_MAIN 接管，Apple BlueTool 永不运行）
          RunBuiltinScript "boot"/"init" → controller_ready() → 0 / ENODEV / EIO
          "deepsleep" → 0
          其它 → ENOTSUP
```

要点：

- **只有一个线程碰 UART**：step6 的 `bt_control_worker`。用户的 `send`/`setopt`/`getopt`/`connect` 回调只入队或改状态；Bluetoothd 读到的 H4 事件由 worker 统一 `ctl_enqueuedata`。
- **H4 数据面与控制面不经过 IOKit**：IOKit 节点只提供“控制器是谁/支持什么/就绪没有”的属性；真正字节流走 kernel control。所以没有 `/dev/hakios-bt`、也不需要设备节点权限。
- **BlueTool 与内核之间没有直接通道**：lib 的 BlueTool responder 只回答“控制器是否 ready”；真正的 firmware 下载/上电已经在 W1 的 `bt_chip()` 中完成，内核保持 radio up。BlueTool 回 0 只是让 bluetoothd 继续走 HCI 初始化。
- **关/开 BT 不重新上电**：内核 `sweetbt=6` 下 radio 保持上电；关闭时 BlueTool 的 `deepsleep` 回 0，bluetoothd 断开 H4 并认为已下电；再打开时重新 `RunBuiltinScript boot/init` 也回 0 并经 H4 重连。apollo boot 78 实证可行。

---

## 3. W2 逐项设计

### 3.1 H4 传输通道（内核 `com.sweet.bluetooth`）

**代码来源**：`.tmp/bt-w1-draft/sweet_bt.base.c:744–1022`（apollo 完整版 step6，含 `bt_control_*` 和 `bt_control_worker`）；W1 的 `.tmp/bt-w1-draft/sweet_bt.c` 只到 step5。0141 修改 worker/start，0143 只改本地应答表；**0145 对 worker 只改一行注释**，所以 W2 的 step6 移植与 0145 可以解耦。

**数据结构与常量**

- `#define BT_TX_QUEUE 65536`（W1 的 step6 块需要的“发送环形缓冲”；2 的幂，`bt_tx_queue[BT_TX_QUEUE]`，索引用 `& (BT_TX_QUEUE - 1)`）。
- `static LCK_GRP_DECLARE(bt_control_group, "sweet-bt");`、`static LCK_MTX_DECLARE(bt_control_lock, "sweet-bt-control", &bt_control_group);`
- `static kern_ctl_ref bt_control; static vm_offset_t bt_control_uart; static uint32_t bt_control_unit, bt_control_generation;`
- `static uint8_t bt_tx_queue[BT_TX_QUEUE]; static unsigned bt_tx_head, bt_tx_tail;`
- `static bool bt_control_fault; static struct termios bt_control_termios;`
- 还需要 `#include <sys/kern_control.h>`、`<kpi_mbuf.h>`、`<sys/mbuf.h>`、`<sys/termios.h>`、`<sys/ttycom.h>`、`<sys/kauth.h>`、`<sys/lock.h>` 等（按 base 的 step6 include 块整体搬）；`extern int SweetBluetoothPublish(const uint8_t address[6], const uint8_t commands[64]); extern void SweetBluetoothSetReady(bool ready);`。
- `sweet_bt.h` 里已有的 `sweet_bt_h4_push()`/`SWEET_BT_H4_MAX`/`sweet_bt_cc_status()` 直接复用；**不要另写一套 H4 解析器**。

**`kern_ctl_reg` 回调（`bt_control_*`）**

| 回调 | 行为（apollo 完整版） | 备注 |
|---|---|---|
| `bt_control_connect(ref, sockaddr_ctl *addr, void **info)` | 仅允许 `kauth_cred_getuid(kauth_cred_get())` ∈ {0, 501}；`bt_control_fault ? EIO : bt_control_unit ? EBUSY : 0`；成功置 `bt_control_unit = addr->sc_unit`（单位号）、`bt_control_generation++`，清 tx ring；日志 `SWEET BT: H4: connected (uid %u, unit %u)` | bluetoothd 以 mobile(501) 连；不要限制 socket 路径/额外权限 |
| `bt_control_disconnect(ref, unit, info, reason)` | 清 `bt_control_unit`/generation/tx ring；日志 `SWEET BT: H4: disconnected (unit %u)` | 关闭 BT 走这里；不拉低 BT_EN、不 quiesce UART |
| `bt_control_send(ref, unit, mbuf_t m, flags)` | 取 `mbuf_pkthdr_len`；长度必须 ≤ `BT_TX_QUEUE - (head - tail)`，否则 ENOSPC/EMSGSIZE；每次 `mbuf_copydata` 256 B 入环；`mbuf_freem(m)`；写 `head` | 回调只入队；不直接写 UART |
| `bt_control_getopt(ref, unit, opt, data)` | `TIOCGETA` → 返回 `bt_control_termios`；`TIOCMGET` → `TIOCM_CTS|TIOCM_DSR|TIOCM_CAR`（0x...；表示“载波/CTS 有效”）；未知 → `ENOPROTOOPT`；缓冲不足 → `EMSGSIZE` | H4:POSIX 用 TIOCMGET 检查“有设备”，所以必须回 CTS/DSR/CAR；不能返回 0 |
| `bt_control_setopt(ref, unit, opt, data)` | `TIOCSETA/TIOCSETAW/TIOCSETAF`：检查 `c_ispeed/c_ospeed` 必须为 115200，保存 termios；`TIOCSDTR/TIOCMSET/TIOCMBIS/TIOCMBIC/TIOCFLUSH` 当 no-op 返回 0；未知 → `ENOPROTOOPT` | 0145 后仍只接受 115200；这是设计，不是 bug |

**`bt_control_worker`（唯一 UART 所有者，1 ms 轮询）**

1. 每轮先锁 `bt_control_lock`，读 `unit`/`fault`；若 `bt_control_generation` 变了，说明重新连过：重置 `tx`、`receive_length`、`commands`（0141 加 `answered`）、`waking` 等局部状态。
2. 从 tx ring 逐字节取出喂 `sweet_bt_h4_push(&tx, byte)`；若 `state < 0`（非法字节/超长）、`state == 2`（host 发来 IBS 字节）或 `tx.used && tx.bytes[0] == 4`（host 发来 event）→ `bt_control_fault = true`，打印 `SWEET BT: H4: what the host sent is not H4; the endpoint stops`。**fault 是粘性的**，只能 reboot 恢复；所以任何异常都先看这条。
3. 解锁后，若 `unit && !fault && tx.complete`：
   - **0141 本地应答优先**：若 `bt_answer_here`，调 `sweet_bt_local_answer(tx.bytes, tx.used, bt_answer_extra, bt_answer_extras, local)`；命中且 `receive_length == 0` 时，计 `answered++`（前 128 条打印 `SWEET BT: iOS: HCI %#x (%u bytes) answered here, not sent to the chip`），`memcpy(receive, local, answer)`，`receive_length = answer`，清 `tx`。**本地答不会唤醒芯片**（也不消耗真实 HCI credit；CC 的 `ev[3]=1` 表示可再发一条）。
   - 否则若 `!bt_chip_awake`：发 `0xfd` IBS 唤醒字节，启动 1000 ms deadline；直到 `bt_chip_awake` 才发下一次（第一次发 0xfd，之后等在 deadline，超时 → `ETIMEDOUT` → fault）。
   - 否则（awake）：`waking=false`；Command 计数 <128 时打印 `SWEET BT: iOS: HCI %#x (%u bytes)`；`bt_uart_tx(uart, tx.bytes, tx.used)`；清 tx。
4. RX：若 `!error && !receive_length`，`bt_rx_frame(uart, receive, sizeof receive, &receive_length, false)`（`events_only=false`：所有 HCI event/ACL 都交给 bluetoothd）；`state < 0` → error。若收到 `0x0e` 且 status 非 0 → 打印 `SWEET BT: iOS: HCI %#x refused by the chip: status %#x`；0141 加 Command Status（`event[1]==0x0f`）错误日志 `refused by the chip (Command Status): %#x`（opcode 在 `receive+5`）；0141/0143 加 `sweet_bt_fix_supported_commands(receive, receive_length)` 日志（octet 18）。**注意**：`refused by the chip` 是诊断信息，不自动改成 fault；大量出现时看 opcode。
5. `bt_service_ibs(uart)` 每轮调用。
6. 若 error 且尚未 fault：置 `bt_control_fault=true`，`SweetBluetoothSetReady(false)`，打印 `SWEET BT: H4: the UART failed (errno %d); the endpoint stops`。
7. 若 `receive_length` 非 0：`ctl_enqueuedata(bt_control, unit, receive, receive_length, 0)`；若返回非 `ENOBUFS` 则清零，`ENOBUFS` 保留到下一轮重试（socket 缓冲满时反压）。**注意 `ctl_enqueuedata` 不在 `bt_control_lock` 下调用**（socket 回调会拿锁）。
8. `delay(1000)`（1 ms）。不注册中断、不用线程唤醒。

**`bt_control_start(uart)` 顺序（0136 + 0141）**

1. `bzero(&registration)`；`strlcpy(ctl_name,"com.sweet.bluetooth")`；`ctl_flags = CTL_FLAG_REG_SOCK_STREAM`；`ctl_sendsize = ctl_recvsize = BT_TX_QUEUE`；挂 `connect/disconnect/send/getopt/setopt`。
2. **0141**：在 `ctl_register` 前解析 `sweetbtvsc`（默认 1）与 `sweetbtfake=`（最多 8 个 hex opcode），打印 `SWEET BT: bluetoothd's vendor, erroneous-data-reporting and 0x204a commands answered here, %u more opcode(s)`（或 `sent to the chip (sweetbtvsc=0)`）。`bt_control_termios` 初始化 `CS8|CREAD|CLOCAL`、`c_ispeed=c_ospeed=115200`。
3. `ctl_register(&registration, &bt_control)`；失败返回。
4. `SweetBluetoothPublish(bt_address, bt_commands)`；失败则 `ctl_deregister`。
5. `bt_control_uart = uart; bt_chip_awake = false; SweetBluetoothSetReady(true);`
6. `kernel_thread_start(bt_control_worker, NULL, &thread)`；失败则 Ready false + `ctl_deregister` + EIO；成功则 `thread_set_thread_name(thread, "sweet-bt-h4"); thread_deallocate(thread);`。
7. 打印 `SWEET BT: THE RADIO IS UP for iOS: H4 at com.sweet.bluetooth, registry entry "bluetooth"`；返回 0。

**H4 缓冲与边界**

- `SWEET_BT_H4_MAX = 4096`；host 侧 H4 command/ACL/SCO/ISO 都支持；单个 ACL 最多 4096 B。worker 的 `receive[]` 也是 4096。
- TX ring 64 KiB；socket 层 `ctl_sendsize = 64 KiB`；`send` 只复制，不阻塞 UART。`link` 层如果一次塞超过 ring 剩余空间会报 `ENOSPC`（检查 `mbuf_pkthdr_len`）；正常 bluetoothd 的 ACL 包远小于 64 KiB。
- 115200 时约 11.5 KB/s；921600 时理论 ~92 KB/s（~92 B/ms）。1 ms 轮询 + 128 B RX FIFO 在 921600 下余量约 1.4 ms；**不要用 3.2 Mbaud**（1 ms 轮询会溢出；apollo 未做）。若 W3 遇 A2DP 卡顿，先查这个余量而不是先怀疑蓝牙协议。
- `bt_uart_tx` 的发送超时按最慢 115200 的 `length*180 + 10000` 估算，切到 921600 只是等得更久，不会更早失败；不用改。

### 3.2 IOKit 节点：`SweetBluetooth` / 服务名 `bluetooth`

**不是 `/dev/hakios-bt`，也不是 `/dev/` 节点**。新增 `iokit/Kernel/arm/SweetBluetooth.cpp`（0136 的 82 行 + 0142 的 4 字节修正；直接用最终版），并在 `iokit/conf/files.arm64` 加一行：

```
iokit/Kernel/arm/SweetBluetooth.cpp                              optional iokitcpp
```

**属性（`SweetBluetoothPublish(address, commands)`）**

| 属性 | 值 | 说明 |
|---|---|---|
| 节点名 | `setName("bluetooth")`；`registerService()` | bluetoothd 按服务名 `bluetooth` 查 |
| `local-mac-address` | 6 B `OSData`，`bt_address` | 必须在 `bt_qca_firmware()` 从 `0x1009` 读到；`bt_address` 是**显示序**（首字节在前）；`0xfc14` 写芯片时按 0137 的 QCA 大端修正 |
| `SweetBluetoothSupportedCommands` | 64 B `OSData`，`bt_commands` | `0x1002` 的 64 字节快照；**见 §9 的 bit18 待核实项** |
| `transport-speed` | 4 B `OSData` = `{0x00, 0xc2, 0x01, 0x00}`（小端 115200） | **0142 必须是 OSData**；OSNumber 会让 bluetoothd 抛 `-[__NSCFNumber getBytes:range:]`（apollo boot 74） |
| `compatible` | `"qca,qca6390"` | 固定 |
| `SweetBluetoothReady` | `false` 初始；start 成功/失败时 `SweetBluetoothSetReady()` 翻转 | lib 的 `controller_ready()` 查它 |

- 生命周期：`new IOService` → `init` → `setName` → `setProperty` → `attach(platform)` → `start(platform)` → `registerService()` → 保存 `static IOService *bluetooth_service`；失败按 0136 的顺序 `detach/release`。`SweetBluetoothSetReady(bool)` 只改 `SweetBluetoothReady`，空指针安全。
- `SweetBluetoothPublish` 只能在 `bt_control_start()` 里调用一次；返回 `EEXIST` 表示已发布（防止重复 `sweetbt`）。`IOLog("SweetBluetooth: the registry entry \"bluetooth\" is published\n")` 是成功判据。
- 当前 w3 无 `SweetBluetooth.cpp`；`iokit/conf/files.arm64` 有 Sweet* 其它文件，但没有它；新增即可。注意 `iokitcpp` 的编译选项由现有 `Sweet*.cpp` 提供，照抄 `-Weverything` 忽略 pragma 的既有做法。
- 建议 0190 直接写 0142 的最终版（OSData），不要先原样搬 0136 的 OSNumber 再改；否则第一轮会踩 boot 74 的坑。

### 3.3 BlueTool 替换（为什么必须、怎么替换、root30 现状）

**为什么必须替换**

- Apple 的 `bluetoothd` 初始化时通过 XPC 服务 `com.apple.BlueTool` 让 BlueTool 完成 transport 的 `boot`/`init`（驱动/固件/上电）。原版 BlueTool 是 Apple 硬件传输（Broadcom/Apple）的实现，**不会去打开 `com.sweet.bluetooth`，也无法驱动 QCA6390**。
- apollo boot 69–70：Apple BlueTool 打不开 UART → bluetoothd 重启循环；先试“patch bluetoothd 读 `result` 的 gate（`0x272580`）”只让它不再等 BlueTool 失败，但 boot 71–73 仍卡在 power-on/controller init，最终改为 **lib 接管 BlueTool 的 `main()`**。所以旧权宜 `sweetbtpatch` 只可用于诊断，不是 W2 方案。
- 我们的 W1 已经在 `bt_chip()` 里把固件下完、把 radio 留在 HCI 模式；W2 的 BlueTool stand-in **不需要做任何 HCI**，只要在控制器 ready 时让 bluetoothd 的 XPC 调用得到 `result=0`。

**如何替换（`sweet_bt_inject.c` 的 BlueTool 分支）**

1. 注入到 `/usr/sbin/BlueTool` 进程（见 §3.4）。库构造器按 `getprogname()` 识别为 `BlueTool`。
2. 通过 Mach-O `LC_MAIN` 找主 image 入口（不是盲写硬编码）；20H392 核对值 `entryoff=0x1c110`、首字 `0xd10143ff`（库会自检；若首字不符，打印并退回原版）。在入口处写入 trampoline（`ldr x16, #8; br x16; .quad bluetool_main`，16 字节；注意需要先让入口页可写再恢复）。
3. `bluetool_main` 以 `com.apple.BlueTool` 注册 XPC Mach service（`xpc_connection_create_mach_service` + listener，uid 0/501 允许），读取 `RunBuiltinScript` 之类请求：
   - `"boot"` 或 `"init"`：调 `controller_ready()`；ready 返回 0；否则 `ENODEV`/`EIO`。
   - `"deepsleep"`：返回 **0**（必须；非 0 会让 bluetoothd `Clean power off failed` → `abort()`，apollo boot 77）。
   - 其它：`ENOTSUP`。
   - XPC reply 字典 key `"result"`（lib 内约定；不要改 key 名）。
4. `controller_ready()` 判据：IOKit registry 的 `SweetBluetoothReady` 为真 **且** `CTLIOCGINFO` 能找到 `com.sweet.bluetooth`。只有两者都过才回 0；这能避免 bluetoothd 在 H4 端点未起好前开始发 HCI。
5. `sweetbtool=0`：跳过接管，按原版 BlueTool 跑（调试/对照用；正常路径绝不设）。`sweetbtpatch=1`：旧的 `0x272580` gate 权宜（仅 lib 内调试选项，默认关；W2 不依赖）。
6. 日志（stderr → `sweetnull=...BlueTool` 才上 console）：
   - `sweet-bt: BlueTool: main() at ... now goes to our responder`
   - `BlueTool (ours): RunBuiltinScript boot -> result 0`
   - `BlueTool (ours): RunBuiltinScript init -> result 0`
   - `BlueTool (ours): deepsleep -> result 0`
   - `BlueTool (ours): ... unknown command ...`（非预期命令，ENOTSUP 可能被 bluetoothd 忽略）

**root30 现状与替换的关系**

- root30 `/usr/sbin/BlueTool` 存在、LaunchDaemon plist 存在、MachServices 声明 `com.apple.BlueTool`、`ProgramArguments=["/usr/sbin/BlueTool","-R"]`；不需要动这个二进制或 plist。launchd 在 bluetoothd 发 XPC 请求时会按 plist 拉起 BlueTool；注入的 lib 在 BlueTool 进程里先于 `main` 运行并接管。
- 如果 launchd 走的是 `posix_spawn`/exec，`sweetinject` 的 `kern_exec` hook 也能覆盖；关键判据是 lib 是否被加载（`sweet-bt:` 日志）。若完全看不到 lib 日志而 BlueTool 在跑 → 先查注入，不要怀疑 plist。
- **A2 备选（不推荐）**：离线改 root30 的 BlueTool/bluetoothd（替换二进制或改 launchd plist）。问题是每次 root30 重建要重打、要处理代码签名/AMFI、二进制偏移变体；且 `bluetoothd` 的 H4 表仍需在内存中填槽，纯改文件不能解决“关 BT 崩”。A1（`sweetinject` + lib）是主线，唯一风险是注入机制，但 apollo 已验证。
- **root30 上需要动的东西（W2）**：仅新增 `/usr/local/lib/libsweet-bt.dylib`（以及 `/usr/local/lib/` 目录）；不动 `/usr/sbin/BlueTool`、`/usr/sbin/bluetoothd`、`/System/Library/LaunchDaemons/*`。root30 的备份与 TWRP 流程沿用既有；本次研究未执行。

### 3.4 `libsweet-bt.dylib` 的注入方式

**库本身（apollo 现成，可直接用）**

- 源：`aTechGeekDev/ios-apollo/userland/bt-inject/sweet_bt_inject.c`（当前 613 行 / 23,755 B；MIT；M11 总计划里记的 561 行是旧计数，以源码为准）。
- 构造器（`__attribute__((constructor))`）按 `getprogname()`：
  - **`bluetoothd`**：
    1. `setenv("BT_HCI_TRANSPORT", "H4:POSIX:com.sweet.bluetooth,115200", 1)`、`setenv("BT_BAUDRATE", "115200", 1)`（`sweetbthci=0` 可跳过——仅调试）。
    2. `fix_h4_transport()`：在内存中定位 `bluetoothd` 的 H4 transport 表项：`0x844228` 处 id=1、name ptr→`"H4"`、槽 `+0x60`（stack-stopped handler）为 NULL → 填入库内 `h4_stack_stopped()`；必须检查 `name` 和槽，避免改错。没有它，关闭 BT 会跳 pc 0（apollo boot 76）。
    3. `sweetbtlog=1`：hook `_os_log_impl` 的 GOT（`0x7f5438`）：把 `dlsym(RTLD_DEFAULT,"_os_log_impl")` 与槽目标对比；不等则打印 `os_log GOT %p != _os_log_impl %p; not hooking` 并保持原样。成功后把 bluetoothd 的 os_log 以 `sweet-bt: bluetoothd: ...` 形式打到 stderr；只影响日志，不影响功能。
    4. `sweetbtool=0` 只禁 BlueTool 分支，不影响 bluetoothd 分支。
  - **`BlueTool`**：走 §3.3 的 `take_over_main` / XPC responder。
  - 其它进程：直接返回（库可安全注入多个进程）。
- **不修改 root30 二进制**；所有修改都是进程内存中的一次性操作（entry trampoline、H4 表 +0x60、GOT）。`sweetbtpatch=1` 的 0x272580 只读权宜 gate 不写，不要与 `fix_h4_transport` 混淆。

**构建**

apollo `.github/workflows/bt.yml`（macos-15）的命令可照抄到本仓库的 workflow（本轮按约束未动 CI/未写 workflow）：

```sh
xcrun --sdk iphoneos --show-sdk-path
xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=16.0 \
  -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)" \
  -O2 -Wall -Wextra -Werror -dynamiclib \
  -install_name /usr/local/lib/libsweet-bt.dylib \
  -framework IOKit -framework CoreFoundation \
  -o libsweet-bt.dylib sweet_bt_inject.c
codesign -s - -f libsweet-bt.dylib
```

产物命名 `libsweet-bt.dylib`，ad-hoc 签名；`file` 应为 Mach-O 64-bit arm64 dylib；对照 apollo 的 sha256/大小（**[待实测]** 我们构建后记录）。不需要 `entitlements`/`Info.plist`。

**内核注入机制（0191：移植 apollo 0114 + 可选 0124）**

- `bsd/kern/sweet_amfi.c`：
  - 加 `#include <pexpert/pexpert.h>`（`PE_parse_boot_argn`）；
  - 仿 apollo 0114：新增 `sweet_amfi_dyld_ops`（`mpo_check_syscall_unix` 的 dyld policy 分支），`sweet_amfi_dyld_conf` 的 `mpc_name = "AMFI"`、`mpc_ops = &sweet_amfi_dyld_ops`（其余字段、flags 和注册参数按 apollo 0114 原文；w3 的 MAC policy 结构需对照 `bsd/kern/sweet_amfi.c` 现有 `sweet_amfi_mac_ops`）。
  - `sweet_amfi_dyld_syscall()`：当 `call == 0x5a`（`AMFI_SYSCALL_CHECK_DYLD_POLICY`）且 bootarg `sweetinject` 存在时，返回 `0xffULL`（`AMFI_DYLD_OUTPUT_ALLOW_ALL`）；否则走原逻辑/拒绝。
  - 在 `sweet_amfi_policy_register()`（w3 约 448 行）里 `mac_policy_register(&sweet_amfi_dyld_conf, &sweet_amfi_dyld_handle, NULL)`；失败则打印并保持原逻辑。w3 现在已注册 `"SWEET AMFI"` 与 `"Sandbox"`，新增 `"AMFI"` 是不同 policy 名，不冲突。
  - 对 0114 原文里其他子系统（CoreAnimation bridge/GPU 等）的 hunk **不搬**；只搬 AMFI dyld policy 与 `kern_exec` 注入两处。
- `bsd/kern/kern_exec.c`：
  - 加 `sweet_exec_inject(struct image_params *imgp, char *env, size_t size)`（或 apollo 0114 的签名），在 `exec_extract_strings` 之后、env 循环结束附近调用。
  - 解析 bootarg `sweetinject=`：格式 `LIBRARY:NAME[,NAME...][;LIBRARY:NAME[,NAME...]]`；对每个目标名匹配 `imgp->ip_ndp->ni_cnd.cn_name`/`imgp->ip_vp` 的 basename（按 apollo 实现，匹配 `getprogname()` 语义），命中则 `exec_add_user_string(imgp, "DYLD_INSERT_LIBRARIES", library, size)`（或现有 helper）。
  - 插入位置：w3 `exec_extract_strings` 在约 5583 行；env 循环 `ip_envc++` 在 5751 行；`/* Save space for envv[] NULL terminator */` 在 5754 行。**按 w3 实际上下文改，不要用 apollo 行号硬 apply**；确保注入串在 `envv[]` NULL 之前、`exec_extract_strings`/`exec_add_user_string` 的 `size` 与 argspace 逻辑一致（这是 0114 最易出错处）。
  - 我们只需要 `bluetoothd,BlueTool` 两个目标；`sweetinject` 总长 65 字符，远小于 bootarg buffer；bootarg 只在有 `sweetinject=` 时才启用 AMFI 0x5a 放行。
- **0124 可选**：`AMFI_SYSCALL_BOOTARG_STATE 0x60`，返回 `state=0x86`（`sweetamfistate=0` 则 ENOPOLICY），供 lsd/installd 检查；对 BT 非必需。建议与 0114 一起作为 0191 的可选第二块，但**不要把 0191 的成败绑在它上**：先只带 0114 的 0x5a + exec 注入，若出现 `status 628`/extensions 检查问题再加 0x60。
- 依赖：`sweetinject` 必须让 `bluetoothd` 和 `BlueTool` 的所有 exec（launchd 启动、bluetoothd 通过 XPC 拉起 BlueTool）都命中。若只命中 bluetoothd 而 BlueTool 无日志，查：launchd 启动 BlueTool 时环境里是否已有 `DYLD_INSERT_LIBRARIES`（AMFI 允许）、目标名是否是 `BlueTool` 而非 `BlueToolHelper`、`sweetnull` 是否包含 `BlueTool`。

**root30 安装与启动参数**

- root30 仅新增：`/usr/local/lib/libsweet-bt.dylib`（`/usr/local` 原本不存在；创建目录，文件 0644，属主按 root30 常规 `mobile:mobile` 或 `root:wheel` 均可，apollo 用 `/usr/local/lib/`）。保留原始 root30 备份；用 TWRP/既有 root30 写入流程，不写 boot/system/super。
- 启动 cmdline 在现有 m7c11 参数基础上**追加**（保留 `sweetwifi=12`、`apollo_audio=5` 等）：
  ```
  sweetbt=6 sweetbtbaud=115200 sweetbtlog=1
  sweetinject=/usr/local/lib/libsweet-bt.dylib:bluetoothd,BlueTool
  sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool
  ```
  - `sweetnull` 字符串 `sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool` 共 52 字符，远小于 128；不要加空格。W1 当前默认名单只有 backboardd/SpringBoard，不加 `bluetoothd,BlueTool` 就看不到 `sweet-bt:` 日志（功能仍可能正常，但无法验证）。
  - `sweetbtlog=1` 只控制 bluetoothd 的 os_log hook；BlueTool 的 `say()` 永远走 stderr，靠 `sweetnull` 上 console；内核 W1/W2 的 `SWEET BT:` 日志是无条件 printf。
  - `sweetbtbaud=115200` 在 W2 阶段是显式的“先不切速”；0192 合入后默认变成 921600，届时**不传该参数**就是 921600，想回退必须显式传 115200。
  - 不传 `sweetinject` 则 lib 不会加载；不传 `sweetnull` 则可能日志缺失；`sweetbtool=0` 仅调试；不要传 `sweetbtpatch=1`，除非做 A2 对照。

### 3.5 0141–0145 逐个补丁改动摘要

| 补丁 | 文件/规模 | 改了什么 | 关键行为/常量 |
|---|---|---|---|
| **0136**（基线） | `bsd/dev/sweet_bt.c` 新增约 1,280 行、`sweet_bt.h` 149 行、`SweetBluetooth.cpp` 82 行；`sweet_rpmh.c`、`sweet_ufs.c`、`bsd/conf/files`、`iokit/conf/files.arm64` | 全部核心（上电/时钟/UART/固件/扫描/step6 H4/IOKit） | W1 0189 已取 step1–5 + `sweet_bt_fw_data.h`；step6 与 C++ 留到 0190 |
| **0137** | `sweet_bt.c` 小改 | BD_ADDR 字节序/写回修正 | 0xfc14 按 QCA 大端发；地址显示序；W1 已含 |
| **0141** | `sweet_bt.c` +154/−3；`sweet_bt.h` +109 | 本地应答 + Supported Commands 修正 + 启动参数 | 见下 |
| **0142** | `SweetBluetooth.cpp` +12/−1 | `transport-speed` 改为 4 B OSData | 4 字节 `{0x00,0xc2,0x01,0x00}`=115200 LE；防 `__NSCFNumber getBytes:` 崩 |
| **0143** | `sweet_bt.c` +16/−7，`sweet_bt.h` 小改 | 把 `0x204a` 加入本地应答 | `0x204a` 回 status 0 + size 0（8 B）；防 extended advertising 后拒 `0x2007`/`0x200b`（0x0c）导致 restart reason 712 |
| **0144**（W3） | `sweet_ufs.c` +47 | 定时 `sync_internal()` | 见 §4.1；默认 10 s，`sweetsync=0` 关 |
| **0145**（W3） | `sweet_bt.c` +180/−49；`sweet_bt.h` +48 | 921600 切速 + 失败回退 + NVM tag17 | 见 §4.2；`sweetbtbaud` 默认 921600；仍只接受 termios 115200 |

**0141 细目（W2 必带）**

- `sweet_bt.h` 末尾新增、`sweet_bt.c` 需要 include 的：
  - `#define SWEET_BT_LOCAL_EVENT_MAX 16u`；
  - `sweet_bt_local_answer(cmd, n, extra, nextra, ev)`：只处理 host H4 command（`n>=4 && cmd[0]==1 && (size_t)cmd[3]+4==n`）；`op = cmd[1] | cmd[2]<<8`；命中条件 = `(op & 0xfc00)==0xfc00`（Broadcom 风格 vendor 段）**或** `op==0x0c5a` / `0x0c5b` **或** `extra[]`（`sweetbtfake=`，最多 8 个）。命中后：
    - 填 Command Complete：`ev[0]=4, ev[1]=0x0e, ev[3]=1, ev[4]=cmd[1], ev[5]=cmd[2]`；
    - vendor：`ev[7] = n>4 ? cmd[4] : 0`，`len = 7+1+8 = 16`（status 后回显首参数 + 8 个 0；否则 bluetoothd 的 `aci_vsc` 会 assert）；
    - `0x0c5a`：`len=8`（status 0 + setting 0）；`0x0c5b`：`len=7`（status 0 only）；其它 extra：`len=7`；
    - `ev[2]=len-3`；返回长度；未命中返回 0（照常发给芯片）。
  - `sweet_bt_fix_supported_commands(e,n)`：仅当 `n==7+64` 且 `sweet_bt_cc_status(e,n,0x1002)==0` 时，`e[7+18] |= 0x0c`（Read/Write Default Erroneous Data Reporting 位 2/3），返回 1；日志打印 `Supported Commands given octet 18 = %#x`（原 0x83 → 0x8f）。
  - `sweet_bt_parse_opcodes(s,out,max)`：解析 `0x` 可选、1–4 hex 位、逗号分隔，最多 max 个；用于 `sweetbtfake=0x0c5b,0x2011`。
- `sweet_bt.c`：新增 `static bool bt_answer_here; static uint16_t bt_answer_extra[8]; static unsigned bt_answer_extras;`；worker 中按 §3.1 的优先顺序做本地应答；接收路径加 Command Status 拒绝日志；`bt_control_start` 解析 `sweetbtvsc`（默认 1）与 `sweetbtfake` 并打印。
- 调试：`sweetbtvsc=0` 把 vendor/0x0c5a/0x0c5b/0x204a 都发芯片（用来确认某个 opcode 是否真的必须本地答）；`sweetbtfake=` 补漏（如某个 0xfcxx 不在自动 vendor 范围或其它可选 opcode）；**`0x0804` Sniff 被拒 0x0c 无害**，不用补。

**0143 细目（W2 必带）**

- `hit = vendor || op==0x0c5a || op==0x0c5b || op==0x204a || extra`；`op==0x204a` 与 `0x0c5a` 同样 `len=8`（status 0 + 一个 0 字节 = list size 0）。
- 原因（0143 注释原文）：`0x204a` 是 LE Read Periodic Advertiser List Size（Bluetooth 5 extended advertising 命令之一，bluetoothd step `0x10b590`, `OI_HCICMD_ReadPeriodicAdvListSize`）。控制器一旦用过 extended advertising 命令，规范要求对 legacy advertising/scanning 命令回 Command Disallowed (0x0c)；bluetoothd 随后用 legacy 模式，QCA6390 拒 `0x2007` 和 LE Set Scan Parameters `0x200b`（0x0c），bluetoothd `Bluetooth error - restarting` reason 712（apollo boot 75）。本地答掉 `0x204a` 是必需，不是可选优化。
- 启动日志：`SWEET BT: bluetoothd's vendor, erroneous-data-reporting and 0x204a commands answered here, 0 more opcode(s)`。

**0142 细目**：见 §3.2 `transport-speed`；包含 `static const uint8_t transport_speed[4] = {0x00,0xc2,0x01,0x00};`；`OSData::withBytes(...,4)`，失败 `ENOMEM` 并 `release` service；不要用 `setProperty("transport-speed", 115200, 32)`。注释明确：Apple 设备树里的属性都是字节；bluetoothd 用 `CFDataGetBytes` 读 4 字节小端。

**0144 / 0145**：见 §4。

### 3.6 需要移植到 w3 的文件 / 函数清单

以下行号均按 **0189 的 `sweet_bt.c`（1006 行）** 与 **`.tmp/bt-w1-draft/sweet_bt.base.c`（1283 行）**；w3 的 `bsd/dev/sweet_bt.c` 与 0189 一致。实施时若 w3 已前进，按函数名重定位。

| 逻辑补丁 | 文件 | 函数/锚点（W1 行号） | 来源/动作 |
|---|---|---|---|
| **0190** | `bsd/dev/sweet_bt.h` | 文件尾（NVM prepare 后，149 行） | 追加 0141 的 109 行（`SWEET_BT_LOCAL_EVENT_MAX`、`sweet_bt_local_answer`、`sweet_bt_fix_supported_commands`、`sweet_bt_parse_opcodes`），再叠加 0143 的 `0x204a`；**先保持 NVM 2 参数**（0145 在 0192 才改 3 参数） |
| **0190** | `bsd/dev/sweet_bt.c` | include 区（约 1–70）、外部声明（约 65） | 加 step6 includes、`extern int SweetBluetoothPublish(...)`、`extern void SweetBluetoothSetReady(bool)`、`BT_TX_QUEUE` 等 |
| **0190** | 同上 | `bt_radio_scan()` 结束（749–750）与 `bt_uart_clock()`（755）之间 | 插入 apollo 完整版 step6（base 744–1022）：`bt_control_connect/disconnect/send/getopt/setopt`、`bt_control_worker`、`bt_control_start`。**不要**把 `bt_control_start` 与 `bt_chip` 顺序搞反 |
| **0190** | 同上 | `bt_chip()`（791；成功点 862–867；`step %u` 打印 871） | 在 `steps >= 5` 固件/扫描之后加 `if ((steps == 6) && !error) { error = bt_control_start(uart); if (!error) return true; }`（放在 `printf("step %u...")` 之前；使成功路径不拉低 BT_EN、不 put_back） |
| **0190** | 同上 | `bt_run()`（905；`bt_chip` 调用 961） | 改成 `if (steps >= 4 && bt_chip(gcc, tlmm, uart, steps)) { return; }`，成功时**不要**恢复 AHB/vote/时钟 |
| **0190** | 同上 | `sweet_bt_init()`（982；clamp 993–995） | clamp `if (bt_steps > 6) bt_steps = 6;`；保留 `sweetbtdelay`/`sweetbtswctrl`；`sweetbtlog` 内核不解析（不要凭空加） |
| **0190** | 同上 | `bt_control_start`（新增） | 叠加 0141 的 `sweetbtvsc`/`sweetbtfake` 启动段；worker 叠加 0141/0143 的本地应答、Command Status 日志、octet18 日志 |
| **0190** | `iokit/Kernel/arm/SweetBluetooth.cpp` | **新文件** | 0136 的 82 行 + 0142 的 4 B OSData（直接写最终版）；`iokit/conf/files.arm64` 加 `... optional iokitcpp` |
| 0190 | `bsd/conf/files`、`bsd/dev/sweet_ufs.c` | 已由 0189 完成 | 不需再改：`sweet_bt.c standard`、`sweet_bt_init()` 调用已存在 |
| **0191** | `bsd/kern/sweet_amfi.c` | `sweet_amfi_policy_register()`（~448）；includes | 加 `pexpert/pexpert.h`；AMFI dyld policy（0x5a allow-all，bootarg `sweetinject` 门控）；注册 `"AMFI"`。可选 0124 的 0x60。**只搬 BT/inject 相关，不搬 GPU bridge 等无关 hunk** |
| **0191** | `bsd/kern/kern_exec.c` | `exec_extract_strings`（~5583）、env 循环（5751）、NULL 槽（5754）、前向声明（~376） | 加 `sweet_exec_inject()` 与 `exec_add_user_string()` 调用，解析 `sweetinject=LIB:name[,name][;...]`；按 w3 行号手改，另需 `#include`/extern 声明 |
| **0191** | repo 外/构建 | `userland/bt-inject/sweet_bt_inject.c`、`.github/workflows/bt.yml`、root30 `/usr/local/lib/libsweet-bt.dylib` | 复用 apollo 库；构建/签名/计算 sha256；root30 只加库；cmdline 加 `sweetinject=`、`sweetnull=`；**不套 bt-on** |
| **0192** | `bsd/dev/sweet_bt.h` | 文件尾（0141 块之后） | 加 `struct sweet_bt_speed`、`sweet_bt_speeds[]`（8 档）、`sweet_bt_speed_for()`；`sweet_bt_qca6390_nvm_prepare` 改 3 参数（`uint8_t qca`），`data[hci+1]=qca` |
| **0192** | `bsd/dev/sweet_bt.c` | 全局（112 附近）；`bt_uart_setup()`（~167）；`bt_uart_tx()`（~413，仅注释）；`bt_qca_firmware()`（~547，NVM 调用/日志）；`bt_control_setopt()`（~864，仅注释）；`bt_uart_clock()`（755）；新增 `bt_set_speed()`；`bt_chip()`（791）；`sweet_bt_init()`（982） | 加 `bt_baud/bt_want/bt_speed/bt_uart_div`；`bt_uart_setup` 用 `(bt_uart_div<<4)|1`；`bt_uart_clock(gcc,speed)`；`bt_set_speed`；`bt_chip` 的 `again:` 重试/回退（见 §4.2）；`sweet_bt_init` 解析 `sweetbtbaud`。**0145 的 `bt_chip` 是按 apollo 完整版写，须手工合到 W1 的 `bt_chip` 上（不是 git apply）** |
| **0193** | `bsd/dev/sweet_ufs.c` | `sweet_log_thread` 后（~804）、`sweet_log_start`（~807） | 加 `sweet_sync_thread()`、`extern int sync_internal(void);`、`SWEET_SYNC_SECS 10`、`sweet_sync_secs`；在 `sweet_log_start` 开头解析 `sweetsync` 并启动线程（见 §4.1） |

**不需要改的**：`bsd/dev/sweet_rpmh.c`（W1 已有 BT 四路轨）、`bsd/dev/sweet_bt_fw_data.h`（固件已内置）、`bsd/dev/sweet_ufs.c` 的 BT init 调用、`iokit` 现有其它文件、root30 的 plist/BlueTool/bluetoothd。

**W1 直接可用、W2 应复用而非重写的接口**：

| W1 符号（`sweet_bt.c` 行号） | W2 用法 |
|---|---|
| `bt_rx_frame()`（372） | worker 的 RX 入口；`events_only=false`；返回 1/0/负错误；`receive_length` 跨轮保留（`ENOBUFS` 时） |
| `bt_uart_tx()`（413） | worker 发 H4 包；发送超时保守按 115200 算，921600 无需改 |
| `bt_service_ibs()`（~430） | worker 每轮调用；`bt_chip_awake`/`bt_ibs_ack_pending` 由 W1 维护；`bt_control_start` 把 `bt_chip_awake=false` |
| `bt_chip_awake`（290） | worker 用它判断是否需要先发 0xfd；首次 false；W1 的 `bt_chip` 在每次上电时重置，W2 成功后需注意 `bt_control_start` 再置 false |
| `sweet_bt_h4_push()`（`sweet_bt.h`） | worker TX 分帧；`SWEET_BT_H4_MAX=4096`；`state==2` 对 host 是错误；`bytes[0]==4` 对 host 是错误 |
| `sweet_bt_cc_status()`（`sweet_bt.h`） | 0141 的 `sweet_bt_fix_supported_commands` 使用；不要重复实现 |
| `bt_address[6]`（293）、`bt_commands[64]`（294） | `SweetBluetoothPublish(bt_address, bt_commands)`；注意 `bt_commands` 是 step5 快照（见 §9） |
| `sweet_bt_qca6390_nvm_prepare(data,n)`（`sweet_bt.h` 115，2 参数） | 0190 继续用 2 参数；0192 才改 3 参数并同步 `bt_qca_firmware` |
| `bt_uart_clock(gcc)`（755，1 参数） | 0190 不改；0192 改 2 参数（只被 `bt_chip` 调用） |
| `bt_chip()`（791） | 0190 加 step6 成功返回；0192 再重构循环；注意 W1 目前所有路径都走到 871 的 `BT_EN low again` + put_back，不能保留 |
| `bt_run()`（905） | 0190 加成功早退；否则 `steps=6` 成功后仍会恢复 AHB/vote，radio 会掉 |
| `sweet_bt_init()`（982） | clamp 5→6；0192 加 `sweetbtbaud` 解析；`sweetbt=0` 仍零副作用 |
| `bt_thread()`（970） | 成功时仍打印 `SWEET BT: done: steps 1..6` 后退出（`bt_chip` 已启动 worker）；**不要把 done 当失败** |

---

## 4. W3：持久化与 921600

### 4.1 0144 — 配对跨重启保留（`sweet_ufs.c` 定时 `sync_internal`）

**为什么必须**：apollo boot 76→77 强制重启后配对设备丢失；keychain（SQLite，自身 fsync）保留，而 bluetoothd 的 paired-device 列表是 preferences plist，`cfprefsd` 未及时落盘。XNU 电源管理在睡眠前调用 `sync_internal()`（`VFS_SYNC(MNT_NOWAIT)` 遍历可写挂载），所以每 10 秒同步一次可解决。

**补丁内容**（可直接按 0144 原文搬到 w3 `sweet_ufs.c`）：

```c
#define SWEET_SYNC_SECS         10u
static uint32_t sweet_sync_secs = SWEET_SYNC_SECS;
extern int sync_internal(void);

static void
sweet_sync_thread(__unused void *arg, __unused wait_result_t wr)
{
    printf("SWEET UFS: file systems synced every %u s (sweetsync)\n", sweet_sync_secs);
    for (;;) {
        (void)tsleep(&sweet_sync_secs, PZERO, "sweetsync", hz * (int)sweet_sync_secs);
        (void)sync_internal();
    }
}
```

在 `sweet_log_start()` 开头（W1 的 `sweet_log_start` 在 w3 `sweet_ufs.c` 约 807 行；`sweet_ufs_init` 在 661 行调用它）：

```c
PE_parse_boot_argn("sweetsync", &sweet_sync_secs, sizeof(sweet_sync_secs));
if (sweet_sync_secs > 3600) {
    sweet_sync_secs = SWEET_SYNC_SECS;
}
if (su.writable && sweet_sync_secs != 0 &&
    kernel_thread_start(sweet_sync_thread, NULL, &thread) == KERN_SUCCESS) {
    thread_deallocate(thread);
}
```

**w3 适配结论**

- `sync_internal` 在 w3 `bsd/vfs/vfs_syscalls.c:238` 声明为 `__private_extern__ int sync_internal(void);`、3251 行定义 → 同内核直接 `extern int` 可链接 **[已核实]**；若 CI 报未定义，先确认是否 `#if` 条件/符号名被裁剪，不要自己写 VFS 遍历。
- `hz`、`tsleep`、`kernel_thread_start`、`PE_parse_boot_argn` 在 `sweet_ufs.c` 现有 include 下可用（W1 日志线程已用）。
- 放在 `sweet_log_start()` 里是因为 `sweet_ufs_init()` 之后已设置 `su.writable`；`sweet_log_thread` 自己持有 `sweet_ufs_lock`，所以 sync 必须独立线程，不能挂在 log 线程里。
- 首次 sync 发生在**启动后 10 秒**（tsleep 先睡后 sync）；配对新设备后至少等 >10 秒再断电测试；可临时 `sweetsync=5` 缩短。`sweetsync=0` 关闭；>3600 回 10。

**验证与风险**

- 判据：`SWEET UFS: file systems synced every 10 s (sweetsync)`；配对后等 ≥10 s，强制重启，bluetoothd 日志出现 `pairedDev list size = 1`（或实际配对设备数），无 `pairing lost`/重新配对提示。
- 风险：每 10 s 调一次全文件系统 sync 会增加 UFS 写/延迟；10 s 是 apollo 实测值，不建议更密；`su.writable=0`（root 只读启动）时线程不启动 → 持久化失效；`sweet_log_start` 若因 `sweetlog=0` 提前 return 也会跳过 sync（0144 特意把 sync 放在 `PE_parse_boot_argn("sweetlog")` 之前，确保日志关闭也启动 sync）。
- 是否会把 WiFi/配置也同步？`sync_internal` 是系统级 VFS sync，属正常电源管理行为，不违反红线；不写 boot/system/super。

### 4.2 0145 — 921600 切速

**目标**：115200 只能约 11.5 KB/s，A2DP AAC 256 kbit/s 会卡（apollo boot 77 实测）；921600 下 ~92 B/ms，1 ms 轮询 + 128 B FIFO 可承受；apollo boot 78 A2DP 流畅。Linux 对 QCA6390 的工作速率是 3.2 Mbaud，但 1 ms 轮询会溢出，不要用。

**速度表（0145 的 `sweet_bt_speeds[]`）**

| baud | QCA index (`qca`) | M | N | div | 说明 |
|---:|---:|---:|---:|---:|---|
| 115200 | 0 | 384 | 15625 | 4 | ROM 起始速率；7.3728 MHz |
| 230400 | 5 | 384 | 15625 | 2 | |
| 460800 | 7 | 384 | 15625 | 1 | |
| **921600** | **10** | **768** | **15625** | **1** | 14.7456 MHz；**默认** |
| 1000000 | 11 | 4 | 75 | 1 | 16 MHz |
| 2000000 | 13 | 8 | 75 | 1 | 32 MHz |
| 3000000 | 14 | 4 | 25 | 1 | 48 MHz |
| 3200000 | 17 | 64 | 375 | 1 | 51.2 MHz；Linux 工作速率，apollo 未用 |

`root = 300 MHz(GPLL0 even) * m/n`，`root = 16 * baud * div`；N/D 写入取反（`~(n-m)` / `~n`），`bt_uart_clock(gcc,speed)` 负责。`bt_uart_div = speed->div`，`bt_uart_setup` 写 `(div<<4)|1` 到 `0x48/0x4c`。

**切换到 921600 的完整步骤（0145 的 `bt_chip` 语义）**

1. 上电/引脚/UART 初始化，先以 **115200**（`bt_speed=&speeds[0]`，`bt_uart_div=4`）运行：清状态、`0x0c03` reset、`0x1001` 读版本（必须 15 字节）。
2. 若 `steps>=5`、这是第一次 attempt、`bt_want != NULL`、且 `bt_want != bt_speed`：调用 `bt_set_speed(gcc, uart, bt_want)`：
   1. **在旧速率 115200** 下发 `0xfc48`，参数 1 字节 `speed->qca`（921600 → `0x0a`），`wait=false`（可能只回 Command Status，不等完整 CC）。
   2. `delay(300000)`（300 ms）让芯片切换；`bt_uart_quiesce(uart)`。
   3. `bt_uart_clock(gcc, speed)`（新 M/N/D）；`bt_speed=speed`、`bt_uart_div=speed->div`；写 `0x48/0x4c` 新 divider。
   4. 清 `bt_rx_packet`/RX 队列；`GENI_S_CMD = (1<<27)|0x80` 开始读；在新速率下发 `0x1001`，要求 15 字节响应；失败返回 `EILSEQ` 等错误。
3. 若 `bt_set_speed` 失败：打印 `SWEET BT: %u baud did not work (errno %d): the chip is started over at 115200`；清 `bt_want=115200`，`goto again` 从断电重启，**本轮 attempt=1 之后不再尝试切速**。
4. 成功：打印 `SWEET BT: the UART now runs at 921600 baud (sweetbtbaud)`；继续 `bt_qca_firmware()`：
   - 先把 NVM 的 tag 17（HCI transport）`data[hci+1]` 设为当前 `bt_speed->qca`（921600→10）；其他 tag 不动；
   - patch/NVM 以 921600 下载；日志 `firmware: patch %u bytes, NVM %u bytes, at %u baud (about %u s)`；
   - 若固件在非 115200 下失败：打印 `SWEET BT: the firmware did not go in at %u baud (errno %d): all again at 115200`；`bt_want=speeds[0]`；`goto again`。
5. `steps==6` 成功后走 `bt_control_start`（在 921600 实际 UART 上）；**bluetoothd 仍以为 115200**。
6. 启动参数：`sweetbtbaud` 默认 921600；解析失败/未知值打印 `sweetbtbaud=%u is not a speed this knows; 115200` 并回退 115200。回退实验时显式传 `sweetbtbaud=115200`；**不传不是 115200**。

**关键风险**

- **用户态速度必须保持 115200**：`BT_HCI_TRANSPORT=...,115200`、`BT_BAUDRATE=115200`、IOKit `transport-speed`=115200、`bt_control_setopt` 仍只接受 115200（0145 只改注释）。谁把 lib 或属性改成 921600，都会和 bluetoothd 的内部状态不一致；实际 UART 速率只由内核 `sweetbtbaud`/`bt_speed` 决定。
- **三处 index 必须一致**：`0xfc48` 参数、NVM tag17 `data[hci+1]`、`sweet_bt_speeds[]` 的 `qca`；`bt_speed` 还必须与实际 UART 时钟/divider 一致。NVM 若没改，固件运行后会回到 115200，H4 失联。
- **失败回退不等于功能失败**：如果 921600 失败，自动回到 115200；此时系统应仍能开关/扫描/配对（只是 A2DP 卡）。判据是 `... did not work ... started over at 115200` 后 `THE RADIO IS UP` 且 H4 connected；若回退路径也失败才是 W3 阻断。
- **不要 W2 第一轮就开**：先 0190+0191 @115200 过 W2，再单独上 0192。这样 `0x204a`/BlueTool/注入问题不会被切速噪声掩盖。
- 921600 下 1 ms 轮询的 FIFO 余量已很紧；若 A2DP 卡：先看 `bt_control_worker` 的 `ENOBUFS`/`receive_length` 保留与轮询调度，别先怪音频。不要尝试 3.2 M。
- `bt_uart_tx` 超时按 115200 最慢情况；921600 会更早发完但循环多等，功能无害。如需优化再单独改（不在 W3 必需）。
- 若 `sweetbtbaud=460800/230400` 等用于调试，也走同一张表；只有 115200/921600 经 apollo 端到端验证。

---

## 5. 与当前 `sweet_bt.c` W1 的接口对接（速查）

| 关注点 | 现状（0189） | W2/W3 要做的 |
|---|---|---|
| **H4 收包** | W1 无 worker；`bt_rx_frame()`/`bt_rx_packet`/`bt_rx_raw` 是内部工具 | step6 worker 自带 `receive[4096]`；调用 `bt_rx_frame(...,events_only=false)`；`ctl_enqueuedata` 返回 `ENOBUFS` 时保留 `receive_length`，下一轮重试。**不要另开 RX 线程** |
| **H4 发包** | W1 无 socket 入口 | `bt_control_send` 只复制入 64 KiB ring；worker 用 `sweet_bt_h4_push` 分帧；只允许 host command/ACL/SCO/ISO；`tx.bytes[0]==4`、IBS 字节、非法字节 → 粘性 fault |
| **IBS** | `bt_service_ibs`、`bt_chip_awake`、`bt_ibs_*` 已有（W1 扫描用） | worker 每轮 `bt_service_ibs`；`start` 置 `bt_chip_awake=false`；首次发包前发 `0xfd`，1 s 超时；不要在 `bt_control_start` 里发 HCI 命令 |
| **回调 vs 线程** | 无 | `connect/disconnect/send/getopt/setopt` 只在锁内改队列/状态；UART 只由 worker 访问；`ctl_enqueuedata` 不在锁内调用 |
| **本地应答** | 无 | 0141+0143 的 header 内联函数在 worker 中拦截；`0xfcxx/0x0c5a/0x0c5b/0x204a` 不再发芯片；不消耗真实 credit（`ev[3]=1`）；`0x0c5b` 回 7 字节，`0x0c5a`/`0x204a` 回 8 字节，vendor 回 16 字节（首参数 + 8 零） |
| **BlueTool** | 无（用户态） | 内核不涉及；lib 接管 `main` 并以 XPC 回 `boot/init/deepsleep`；内核只需 `SweetBluetoothReady` 和 `com.sweet.bluetooth` 可 `CTLIOCGINFO` |
| **IOKit** | 无 | `SweetBluetooth.cpp` 新文件；`bt_control_start` 调 `SweetBluetoothPublish(bt_address, bt_commands)`；成功/失败翻转 Ready |
| **步骤控制** | `sweet_bt_init` clamp 5；`bt_chip` 总 false；`bt_run` 总清理 | clamp 6；`bt_chip` step6 成功 `return true` 且不 put_back；`bt_run` 成功早退；`bt_thread` 的 `done: steps 1..6` 是正常日志 |
| **NVM helper** | 2 参数，固定写 `data[hci+1]=0`（115200） | 0190 保持；0192 改 3 参数并传 `bt_speed->qca`；921600 写 10，回退 115200 写 0 |
| **时钟函数** | `bt_uart_clock(gcc)` 固定 384/15625/4 | 0190 不动；0192 改 `bt_uart_clock(gcc,speed)`，新增 `bt_set_speed`，`bt_uart_div` 全局；`bt_uart_setup` 用 `bt_uart_div` |
| **固件** | `sweet_bt_fw_data.h` 内置，`bt_qca_firmware` 用 `bt_file` 返回静态数组；NVM prepare 2 参 | 无需动固件；0145 只改 NVM prepare 调用/日志与 921600 下载；`sweet_bt_fw_data.h` 不变 |
| **上电** | W1 `bt_rpmh_bt_power`/GPIO/时钟已有 | step6 不新增电源操作；保持 `sweetbt=6` 时成功不拉低 BT_EN、不恢复 rail/clock/AHB vote；失败仍走原 put_back |
| **启动参数** | `sweetbt`/`sweetbtdelay`/`sweetbtswctrl` | 0190 加 `sweetbtvsc`/`sweetbtfake`（在 `bt_control_start`）；0192 加 `sweetbtbaud`（在 `sweet_bt_init`）；`sweetbtlog` 是 lib 参数，内核不解析 |
| **W1 依赖/回归** | WiFi 共享 aon 轨；不传 `sweetbt` 零副作用 | 0190 在 `sweetbt=0` 时仍不跑；只 `sweetbt=6` 才发布 IOKit/keep radio。W2 不改 WiFi；apollo boot78 `sweetwifi=12 + sweetbt=6` 共存 |

---

## 6. 验证判据、阶段门与排错

### 6.1 阶段门

| 门 | 配置 | 必须看到 | 不应看到 / 不通过判据 |
|---|---|---|---|
| **G0 — W1 实测**（前置，当前 m7c11） | 现有 `sweetbt=5` | W1 既有判据（ROM/固件/扫描/`THE RADIO HEARS`）；见 `M11-bt-w1-draft.md` 与 next-session | W1 失败先修 W1；W2 只做源码准备，不烧 W2 boot |
| **G1 — 0190 内核端点（可合并进 G2）** | 0190，`sweetbt=6 sweetbtbaud=115200`，**先不加** `sweetinject` | `SWEET BT: ... answered here, 0 more opcode(s)`；`SWEET BT: THE RADIO IS UP for iOS: H4 at com.sweet.bluetooth, registry entry "bluetooth"`；`SweetBluetooth: the registry entry "bluetooth" is published`；无 panic；BT_EN 保持高 | 无 `THE RADIO IS UP`（查 `step 6: errno`、`ctl_register`、`SweetBluetoothPublish`）；`H4: what the host sent is not H4`（不应出现——若 bluetoothd 没有注入，不应连到 H4；出现说明有东西错误地连了/解析问题） |
| **G2 — W2 完整链路（0190+0191+lib）** | `sweetbt=6 sweetbtbaud=115200 sweetbtlog=1 sweetinject=/usr/local/lib/libsweet-bt.dylib:bluetoothd,BlueTool sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool` | 内核：`THE RADIO IS UP`；`H4: connected (uid 501, unit 1)`；`iOS: HCI 0x... answered here`（vendor/0x0c5a/0x0c5b/0x204a）；`Supported Commands given octet 18 = 0x8f`；用户态：`sweet-bt: bluetoothd: H4 transport's stack-stopped handler filled`、`sweet-bt: BlueTool: main() at ... now goes to our responder`、`sweet-bt: BlueTool (ours): RunBuiltinScript boot -> result 0` / `init -> result 0`；bluetoothd `Stack initialization complete`、`Turning BT on` | `XPCServiceConnection (com.apple.BlueTool) finalized` 循环；`Bluetooth error - restarting`；`CRASH bluetoothd`；`-[__NSCFNumber getBytes:range:]`；`Clean power off failed`；关 BT 时 `pc 0` 崩；`refused by the chip (Command Status): 0xc` 指向 `0x2007/0x200b`/`0x204a` |
| **G3 — 本地应答/legacy LE（G2 内）** | 同上 | `SWEET BT: iOS: HCI 0x204a (4 bytes) answered here, not sent to the chip`；vendor 命令本地答；`Supported Commands ... 0x8f`；没有任何 `0x2007`/`0x200b` refused；蓝牙开关/扫描可见设备 | 有 `0x204a` 却仍 refused `0x2007`/`0x200b` → 0143 未生效或其它命令；bluetoothd restart reason 712 → 查 0143/0141 |
| **G4 — 0192 切速** | 0192 合入后，`sweetbt=6`（不传 `sweetbtbaud`）→ 默认 921600；可选回退 `sweetbtbaud=115200` | `SWEET BT: the UART now runs at 921600 baud (sweetbtbaud)`；`firmware: ... at 921600 baud (about 3 s)`（115200 时约 18 s）；无 `... did not work`/`all again at 115200`；`THE FIRMWARE RUNS`、`THE RADIO IS UP`、`H4: connected`；A2DP 流畅；用户态 env/IOKit 仍 115200 | `did not work`/`all again at 115200` → 自动回退 115200，先保功能再查 M/N/div/NVM index；不要用 3.2 M；若 `0xfc48` 超时但 115200 正常 → 查 `qca` index/时钟表 |
| **G5 — 0193 持久化** | 0193 合入，`sweetbt=6`（921600 或 115200 均可） | `SWEET UFS: file systems synced every 10 s (sweetsync)`；配对后等 >10 s（或 `sweetsync=5`），强制重启；重启后 `pairedDev list size = 1`（或实配数）；无须重新配对 | 配对后重启丢失 → 查 `su.writable`、是否 `sweetsync=0`、是否等够 10 s、`sync_internal` 是否真的运行；`SWEET UFS: ...` 不出现说明线程没起 |
| **G6 — W3 端到端** | 最终 cmdline + root30 | 开关正常；扫描/配对/A2DP；HFP/AVRCP（apollo 实测）；关 BT `deepsleep -> result 0`，无 `CRASH bluetoothd`，0 重启；重启配对保留；音乐不卡 | `0x0804` Sniff refused 0x0c 可忽略；HFP SCO 通话音频未验证（apollo 未测）——不要作为 W3 硬门 |

### 6.2 快速排错表

| 现象 | 最可能原因 | 处理 |
|---|---|---|
| 无 `sweet-bt:` 任何用户态日志 | `sweetinject` 未生效/未传/库路径错/`sweetnull` 缺名字 | 确认 cmdline 三项；`sweetnull` 加 `bluetoothd,BlueTool`；查 `sweetinject` 解析（§3.4）；AMFI policy 是否注册 |
| `XPCServiceConnection (com.apple.BlueTool) finalized` 循环 | lib 未注入 BlueTool / `sweetbtool=0` / BlueTool 先于 lib 启动 | 确认 `sweetinject` 目标名 `BlueTool`；看 `sweet-bt: BlueTool:` 日志；不要设 `sweetbtool=0` |
| `Bluetooth error - restarting` reason 712 + `0x2007`/`0x200b` refused 0x0c | 0143 的 `0x204a` 未本地答 | 核对 `sweet_bt_local_answer` 包含 `0x204a`、`len=8`；看是否被 `sweetbtvsc=0` 关了 |
| `refused by the chip (Command Status): 0xc` 指向其它 opcode | 本地应答表缺 opcode | 看 opcode；用 `sweetbtfake=0xOP` 临时补；若 vendor 范围未覆盖则查 0141；不要盲目把 `sweetbtvsc=0` 留作常态 |
| `-[__NSCFNumber getBytes:range:]` 崩 bluetoothd | `transport-speed` 仍是 OSNumber | 0142 未生效；改成 4 B OSData |
| 关 BT 立即崩，pc 0 | H4 transport 的 `+0x60` stack-stopped 槽未填 | lib 是否注入 bluetoothd、`fix_h4_transport` 是否找到 `H4`/槽（检查 0x844228 表）；日志 `H4 transport's stack-stopped handler filled` |
| 关 BT 时 `Clean power off failed` → abort | BlueTool `deepsleep` 返回非 0/ENOTSUP | lib 的 BlueTool 分支：`deepsleep` 必须回 0；确认 BlueTool 被接管而非原版 |
| `H4: connected` 没有出现 | bluetoothd 未选 H4 transport，或 `BT_HCI_TRANSPORT` 没设 | 确认 lib 的 bluetoothd 分支执行、env 正确；看 `H4 transport's stack-stopped handler filled` |
| 有 `H4: connected` 但 no `THE RADIO IS UP` / 无 IOKit | step6 未成功/`bt_chip` clamp/return 错误 | 看 `step 6: errno`、`SweetBluetooth: ... published`；核对 `bt_chip` 成功分支/`bt_run` 早退/clamp 6 |
| `H4: what the host sent is not H4; the endpoint stops` | host 写入的流分帧不同步/发来 event 或 IBS | 看上游是 bluetoothd 还是测试工具；这条是粘性 fault，重启前不会恢复；不要忽略 |
| `H4: the UART failed (errno ...)` | UART 读/写错误（921600 配置、时钟/rail、IBS） | 先 `sweetbtbaud=115200`；查 M/N/div、NVM、`0xfc48`、供电 |
| W1 正常、W2 `sweetbt=6` 反而某步失败 | 成功路径未正确保留 AHB/vote/BT_EN，或 `bt_control_start` 注册/发布失败 | 看 `step 6: errno`；`ctl_register` 用到的 `networking/sockets` 是否编入；`SweetBluetoothPublish` 是返回 ENOMEM/EIO/EEXIST |
| A2DP 卡、HFP 可连 | 仍在 115200（或 921600 下 FIFO 边沿） | 看 `the UART now runs at 921600 baud`；确认默认不是被 `sweetbtbaud=115200` 覆盖；仍卡则查 1 ms 轮询/ENOBUFS（不改 3.2 M） |
| 重启后配对丢 | 0144 未生效/等不到一个 sync 周期 | 看 `SWEET UFS: file systems synced every 10 s`；`sweetsync=5` 复测并等 >5 s；确认 `su.writable` |

---

## 7. 预计工作量、优先级与风险矩阵

### 7.1 工作分解

| 工作 | 补丁/产物 | 规模 | 预计 | boot | 依赖 |
|---|---|---|---:|---:|---|
| W1 实测验证 | m7c11（已有） | — | 0.5 天（等用户/TWRP） | 1 | 0189 CI 成功 |
| W2 内核 step6 + 本地应答 + IOKit | 0190 | +650–780 行（step6 ~400、0141/0143 ~170、C++ ~90） | 1.5–2.5 天 | 1–2 | 0189；W1 实测为 boot 前置 |
| 注入补丁 + lib + root30 准备 | 0191 + 用户态 | 内核 ~100–120 行；lib 现成 613 行；workflow + root30 | 1–1.5 天 | 1 | 可与 0190 并行；macOS 构建 |
| 921600 切速 | 0192 | +180/−49；~230 行 | 0.5–1 天 | 1 | 0190 |
| 定时 sync/持久化 | 0193 | +47 行 | 0.25–0.5 天 | 1 | 独立 |
| 端到端/音频/重启验收 | — | 0 | 0.5–1 天 | 1–2 | 0190–0193 |
| **合计** | 0190–0193 + lib | **~2,300–2,700 行（W2/W3 新代码，不含 W1 0189）** | **约 4–6 天** | **4–8 轮** | |

### 7.2 优先级

- **P0（当前）**：确认 m7c11 W1 实测；W1 不通过，W2 不能烧机。
- **P1（W2 关键路径）**：0190（内核 H4/IOKit/本地应答）与 0191（注入 + lib/root30）并行准备；两者同时到位后 G2 合测。**没有 0191，0190 只能看内核日志，不能算 W2 可用**。
- **P2（W3 可用性）**：0192（921600，A2DP）与 0193（持久化）。其中 0192 在 W2 通过后做；0193 可更早合入但只在 W3 验收。
- **P3**：HFP SCO 通话音频（可能走 PCM，apollo 未测）、多设备切换、BLE 高级特性——不在 W2/W3 硬门内。

### 7.3 风险矩阵（按优先级）

| # | 风险 | 概率/影响 | 触发征兆 | 规避/兜底 |
|---|---|---|---|---|
| 1 | **BlueTool 替换不生效**（注入/AMFI/目标名） | 高 / 最高 | 无 `sweet-bt:` 日志；XPC finalized 循环；boot 69–73 式 power-on 卡住 | A1 主线先做；先看 lib 日志；`sweetbtool=0` 做对照；A2 离线替换只作最后备选；**不要**只 patch `result` gate |
| 2 | **`0x204a` 未本地答/0143 漏合** | 中 / 高 | restart reason 712；`0x2007`/`0x200b` refused 0x0c | 把 0143 纳入 0190 的验收；G3 必看 |
| 3 | **0114 注入在 w3 不工作**（`kern_exec` 上下文、AMFI policy 注册、`DYLD_INSERT_LIBRARIES` 被 launchd 丢弃） | 中 / 高 | bluetoothd 无 lib 日志；BlueTool 原版 | 单独 0191，先静态检查/CI；确认 `sweetinject` 被解析；查 `sweetamfistate`（若带 0124）；对照 0114 原始 hunk；**保留 A2 兜底但不能当 W2 主线** |
| 4 | **w3 未编入 `networking`/`sockets`，`ctl_register`/`mbuf` 链接失败** | 中 / 高 | 首次 CI 链接错误（`ctl_register`/`mbuf_*` 未定义） | 首轮 CI 先只编 0190；查 build config；不要硬写无意义 stub；`bsd/conf/files` 已有 optional，需确认配置 |
| 5 | **W1 状态机合并回归**：`bt_chip` 成功仍 put_back、`bt_run` 仍恢复 vote、clamp 仍 5 | 中 / 高 | `THE RADIO IS UP` 后马上掉电；无 H4；或 `sweetbt=6` 被夹成 5 | 按 §3.6 锚点改；G1 专门验 `THE RADIO IS UP`；代码评审看 `return true` 位置 |
| 6 | **H4 表/BlueTool 偏移不匹配** | 低（已核对）/ 高 | 关 BT pc 0；BlueTool 无接管日志 | 已核实 root30 偏移；库保留自检；root30 重建后重跑 §1.3 核对 |
| 7 | **`transport-speed` 属性类型/IOKit 发布失败** | 低 / 高 | `__NSCFNumber getBytes:` 崩；无 `SweetBluetooth: published` | 直接写 0142 OSData 最终版；核对 `SweetBluetoothPublish` 返回值/日志 |
| 8 | **921600 切速失败/失联** | 中 / 中 | `did not work`、`all again at 115200`；`0xfc48` 超时；固件后无响应 | 自动回退 115200；首轮 `sweetbtbaud=115200`；核对 `sweet_bt_speeds[]`、NVM tag17、`bt_uart_div`；不要用 3.2 M |
| 9 | **配对不持久** | 中 / 中 | 重启后 `pairedDev list size` 变 0 | 0193 独立线程；等 >10 s；`sweetsync=5` 复测；确认 `su.writable` |
| 10 | **root30 加库/权限/签名** | 低 / 中 | lib 没加载；`sweetinject` 找不到文件 | 建 `/usr/local/lib`；0644；ad-hoc codesign；sha256 校验；保留备份；不要动其它 root30 文件 |
| 11 | **`sweetnull` 日志盲区** | 中 / 低 | 功能可能正常但无 `sweet-bt:` 日志；无法验收 | cmdline 精确加 `sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool`（52 字符）；`sweetbtlog=1` 只管道 os_log；BlueTool `say` 需 sweetnull |
| 12 | **`sweetbtlog`/os_log GOT hook 自检失败** | 低 / 低 | `os_log GOT %p != _os_log_impl %p; not hooking` | 仅丢诊断日志，不影响功能；`sweetnull` 下仍有内核/`say` 日志；可后续重定位 GOT |
| 13 | **`bt_commands` 快照未修 octet 18 的潜在属性问题** | 低 / 中（apollo 未踩） | bluetoothd 启动卡在 supported commands/status 628（若发生） | 见 §9；先按 apollo 原样；若发生，在 `SweetBluetoothPublish` 前对 `bt_commands[18] |= 0x0c` 做一次最小验证 |
| 14 | **root30 重建/禁用项变化** | 低 / 中 | bluetoothd 未被拉起/BlueTool plist 缺失 | 当前 root30 已核对；重建后复核 §1.2；`bt-on` 仅在确实被禁用时按需加，默认不加 |
| 15 | **HFP SCO 通话音频** | 中 / 低（非硬门） | HFP 已连但通话无音频 | apollo 未测；可能走 PCM；W3 端到端不以此阻断 |

---

## 8. “W2 首个可落地步骤”清单（给主代理下一步开子代理/开工用）

> 目标：在 W1 m7c11 实测（或同时）期间，先把 **0190 + 0191 + lib/root30 + 首轮 boot** 准备到“可执行、可判据、可回退”的状态。以下 A 阶段完全不碰手机。

### A. 无需手机的准备工作（建议并行 2 个子任务）

**A1（子代理/主代理）— 0190 内核补丁（约 1–2 天）**

1. 在 `/root/work/w3/xnu` 上以 0189 为基线建工作副本；备份 `sweet_bt.c`/`sweet_bt.h`/`iokit/conf/files.arm64`；记录 md5。
2. `sweet_bt.h`：在现文件末尾追加 0141 的 4 个 helper（可直接从 `%TEMP%\bt-plan\apollo\0141-...patch` 的 `sweet_bt.h` hunk 取），再叠加 0143 对 `0x204a` 的三处改动；**此阶段保持 `sweet_bt_qca6390_nvm_prepare` 2 参数**。
3. `sweet_bt.c`：
   - include 区加 step6 所需内核头与 `SweetBluetoothPublish/SetReady` extern、`BT_TX_QUEUE` 等；
   - 在 `bt_radio_scan()` 结束（约 750 行）后、`bt_uart_clock()` 前，插入 `.tmp/bt-w1-draft/sweet_bt.base.c` 的 744–1022 行 step6 块（`bt_control_connect` … `bt_control_start`）；
   - 按 0141 改 worker/start（本地应答、Command Status 日志、octet18、`sweetbtvsc`/`sweetbtfake`），再按 0143 加 `0x204a`；
   - `bt_chip()`：在 862–867 的 `if (steps >= 5)` 之后加 `if (!error && steps == 6) { error = bt_control_start(uart); if (!error) return true; }`（务必在 871 的 `BT_EN low again` 前）；失败路径保持原 printf/put_back；
   - `bt_run()`：`if (steps >= 4 && bt_chip(gcc, tlmm, uart, steps)) return;`；
   - `sweet_bt_init()`：clamp 5→6；
   - 不加入 0145 的 `bt_baud`/`bt_uart_clock` 改签名；保持 W1 现有 `sweet_bt_qca6390_nvm_prepare` 调用 2 参数。
4. 新增 `iokit/Kernel/arm/SweetBluetooth.cpp`（直接写 0136 + 0142 最终版：`transport-speed` 4 B OSData）；`iokit/conf/files.arm64` 加 `iokit/Kernel/arm/SweetBluetooth.cpp optional iokitcpp`。
5. 生成 `0190-sweet-bt-w2-h4` 补丁；在 0189 预态副本上 `patch -p1 --forward`/`git apply --check`；逐文件 identical 校验；**静态检查四项**：`bt_control_start` 是否在 `bt_chip` 前有原型、`BT_TX_QUEUE` 是否定义、`bt_run` 成功早退、clamp 6。**不要 commit**（由主代理统一处理）。
6. 交付：补丁路径、行数、预态/identical 验证记录、首轮预期日志（§6.1 G1/G2）。

**A2（另一子代理/主代理）— 0191 注入 + lib/root30（约 1 天）**

1. 从 apollo 0114 提取 **仅 BT 相关**：
   - `bsd/kern/sweet_amfi.c`：加 `<pexpert/pexpert.h>`、AMFI dyld policy（0x5a，`sweetinject` 门控，flags 0xff）、在 `sweet_amfi_policy_register()` 注册 `"AMFI"`；按 w3 现有 `sweet_amfi_mac_ops`/`sweet_sandbox_mac_ops` 结构适配；可选 0124 的 0x60。
   - `bsd/kern/kern_exec.c`：`sweet_exec_inject()` + `exec_add_user_string()`；解析 `sweetinject=LIB:name[,name][;...]`；插在 w3 env 循环 `ip_envc++`（5751）附近、envv NULL 槽（5754）之前；确认 `exec_extract_strings` 前向声明/argspace。
   - 不搬 0114 的 GPU/CA 注入 hunk；生成 `0191-sweet-bt-inject` 补丁；在 0189 预态上 dryrun/identical；**不要 commit**。
2. lib：把 apollo `userland/bt-inject/sweet_bt_inject.c`（613 行）原样引入项目（后续可放 `userland/bt-inject/`）；把 apollo `bt.yml` 的编译/codesign 步骤作为新 workflow 或本机构建说明（本轮研究未动 CI/workflow，需主代理执行）；产出 `libsweet-bt.dylib`，记录大小/sha256；`file` 确认 arm64 Mach-O dylib；检查 `codesign -dv`。
3. root30 准备（待主代理安排 TWRP/写入时）：备份当前 root30；建 `/usr/local/lib`；放 `libsweet-bt.dylib`（0644）；**不要**加 `bt-on.txt`/不要替换 BlueTool/bluetoothd/plist；记录 `/usr/sbin/BlueTool`、`bluetoothd` 哈希未变。
4. 写好首轮/回退 cmdline 字符串（见 §3.4）并核对字符数；确认现有 m7c11 cmdline 中 `sweetwifi`/`apollo_audio`/`rootrw`/`ufsrw` 等保留；告知主代理 `sweetbt=6 sweetbtbaud=115200` 是 W2 首轮参数。
5. 列出 W2 首轮日志验收清单（§6.1 G2/G3）和排错表（§6.2），交给主代理/测试执行人。

**A3（可选，最先做）— 预演 G0**

- 如果手机/用户就绪：先按 `next-session` 用 `tools\round29w21.ps1` 跑 m7c11（W1）；把 W1 日志中 ROM 版本、固件/扫描结果和 `step 5` 的 errno 记录下来；确认无 panic、WiFi 正常。W1 的 `step 3 loopback`/`step 4 ROM`/`step 5 THE RADIO HEARS` 任一失败，先按 `M11-bt-w1-draft.md` 排查，不进入 G2。

### B. 真机首轮 W2（等 0190 + 0191 + lib 都就绪后）

1. **首轮建议一次合测**（0190 + 0191 + lib）：`sweetbt=6 sweetbtbaud=115200 sweetbtlog=1 sweetinject=... sweetnull=...`；capture 串口（沿用 `round29w21` 的 wait-TWRP → fastboot boot → capture 流程；只 boot，不刷盘）。
2. 按 G2/G3 清单核对：
   - 内核：`THE RADIO IS UP`、`H4: connected (uid 501, unit 1)`、`answered here`（含 `0x204a`）、`octet 18 = 0x8f`、无 `refused` 的 `0x2007/0x200b`；
   - 用户态：`H4 transport's stack-stopped handler filled`、`BlueTool: main() at ...`、`RunBuiltinScript boot/init -> result 0`、`Stack initialization complete`、`Turning BT on`；
   - 交互：设置里蓝牙开关能开、扫描可见设备、能配对；关 BT 不崩、无 `CRASH`/restart；`deepsleep -> result 0`。
3. 如果失败：先按 §6.2 排错；**不要**改 0145 的 921600，也**不要**改 root30 plist；若怀疑内核与注入相互掩盖，退回只 0190 的一轮看 `THE RADIO IS UP`。
4. W2 通过后：
   - 合入 0192（先 CI/静态校验），以默认 `sweetbt=6`（921600）boot；按 G4 验收；若 `did not work`，记录并显式 `sweetbtbaud=115200` 先保功能；
   - 合入 0193，按 G5 验收（`sweetsync=5` 可加速测试），再做强制重启后配对保留；
   - 最后按 G6 做端到端（开关/扫描/配对/A2DP/AVRCP/HFP、重启保留、关开稳定）。
5. 每次失败只回退一个变量：先 `sweetbtbaud=115200`；再回退 0192；再检查 root30 lib/plist 未变；始终保留不传 `sweetbt`/不传 `sweetinject` 的零副作用回退。

---

## 9. 待核实 / 开放问题（不要当成已验证）

1. **`sweet_bt_inject.c` 的 BlueTool XPC 细节**：本次只从 apollo 源码/笔记归纳，未在本机运行；尤其 `RunBuiltinScript` 的消息字段、`result` key、`controller_ready()` 的 IOKit 查询方式，以实际源码为准（可再读 `%TEMP%\bt-plan\apollo\` 或 GitHub 原文件核对）。**[待实测]**
2. **w3 `networking`/`sockets` 是否进入本配置**：`bsd/conf/files` 是 optional；WiFi 已在跑，但首次 0190 CI 才能确认 `ctl_register`/`mbuf_*` 链接成功。若失败，查 `xnu` 构建配置/`build` 日志，不要靠加 stub。**[待实测]**
3. **`bt_commands` 快照的 octet 18**：`SweetBluetoothPublish` 传的是 step5 从 `0x1002` 读到的原始 `bt_commands`；0141 只修 step6 收到的 `0x1002` 响应和日志，没在填充 `bt_commands` 时 `|=0x0c`。apollo boot 78 证明这样可工作；若我们的 bluetoothd 因 IOKit `SweetBluetoothSupportedCommands` 的 octet 18 位不启动，最小实验是在 `SweetBluetoothPublish` 前 `bt_commands[18] |= 0x0c`（或调 `sweet_bt_fix_supported_commands` 只改副本）。先不要无故改。**[待核实]**
4. **root30 运行时 BlueTool 触发路径**：plist 已读，但 `bluetoothd` 是直接 XPC 到 launchd 还是自行 posix_spawn，及 `BlueTool` 运行时 `getprogname()` 是否恰为 `BlueTool`，需真机日志确认；无论哪种，`sweetinject` 的 exec hook 都设计覆盖。**[推断/待实测]**
5. **`fix_h4_transport` 是否只改槽不破坏原指针**：apollo 代码已用 boot 76 后修复；我们核对的是表项值；实际运行需看 `H4 transport's stack-stopped handler filled`。**[待实测]**
6. **`_os_log_impl` GOT hook**：槽非零已核实；目标函数是否就是 `_os_log_impl` 需运行时 dlsym 自检；它不是功能必需项。**[待实测]**
7. **`sweet_amfistate`（0124）**：BT 注入是否会被 lsd/installd 的 extensions 检查卡住，apollo 用 0124 预防；w3 是否已有等价逻辑需查 `sweet_amfi.c`/`amfi` 状态；建议先带 0124 或准备好开关 `sweetamfistate=0`。**[待核实]**
8. **0145 的 921600 在 PDRM00 硬件上的实际稳定性**：apollo 同 SM8250/QCA6390 已实证，但我们板子的时钟/rail/固件相同不保证每个 board 稳定；靠自动回退 115200。**[待实测]**
9. **0144 的 `su.writable` 与 `sync_internal` 时序**：w3 `sweet_ufs` 当前 root30 是否以 rw 启动需实测；若 `sweetsync` 日志不出现，先查 `su.writable`。**[待实测]**
10. **HFP SCO 通话音频**：apollo 未测，可能走 PCM 而非 HCI；不列入 W3 硬门。**[待核实]**
11. **m7c11 W1 实测结果**：写本文件时仍待用户进 TWRP（next-session 19:10）；若 W1 出现新问题，以实测为准，本文件 W2 计划的前提需重新评估。

---

## 10. 参考索引

- 本仓库：`notes/M11-bt-plan.md`、`notes/M11-bt-w1-draft.md`、`notes/next-session.md`（19:10 段）；`xnu/patches/0189-sweet-bt-w1.patch`；`.tmp/bt-w1-draft/{sweet_bt.c,sweet_bt.base.c,sweet_bt.h,README.md}`；`research/fw-pdrm00/bt/`；`logs/serial-root29*`。
- apollo（`aTechGeekDev/ios-apollo`，MIT）：`xnu/patches/0136-apollo-bluetooth-qca6390.patch`、`0137`、`0141`、`0142`、`0143`、`0144`、`0145`；`userland/bt-inject/sweet_bt_inject.c`；`.github/workflows/bt.yml`；`tools/root-files/bt-on.txt`、`launchd-disabled-bt.plist`；本地副本 `%TEMP%\bt-plan\apollo\`、`%TEMP%\bt-plan\z\ios-apollo-main\`。
- 只读 root30 检查：本次 WSL QEMU read-only 挂载 `/root/work/ios16/root30.img`（未改镜像）；关键结果见 §1.2/§1.3。
- w3 源码：`/root/work/w3/xnu/bsd/dev/sweet_bt.c`、`sweet_bt.h`、`sweet_ufs.c`、`sweet_amfi.c`、`kern_exec.c`、`vfs_syscalls.c`、`mem.c`、`iokit/conf/files.arm64`。
- 扩展参考（M11 已列）：`hackios-xnu-kernel-umi`（umi，BlueTool 替换/注入先例）、`hakios-arm64e-dada`（0xfcxx/0x0c5a/0x0c5b 本地答先例）、Linux `hci_qca.c`/`btqca.c`（QCA6390 TLV 与速率表）。
