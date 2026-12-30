# M15 最终交付与打包方案（前瞻研究稿）

> 作者：delivery-plan2（前瞻研究子代理，只读调研 + 本文件）  
> 时间：2026-12-30 17:10（Asia/Shanghai）；证据快照约 16:51–17:07。  
> 范围：只写本文件；未修改 docs/、tools/、镜像、手机、串口、CI、构建；未 commit。  
> 证据口径：区分「已实测/日志可见」「由构建脚本与谱系推断」「未验证」。`notes/next-session.md` 头部在 16:55 读取，主代理之后仍可能更新；**定版前请以最新 notes 与 `logs/` 复核**。  
> 结论速览见 §0；`docs/08` 的逐条修改见 §2（共 28 条，含可直接套用的替换口径）；刷机/回退/验收成稿见 §5；打包见 §6；收尾 TODO 见 §7。

## 0. 结论速览（给主代理）

1. **最终推荐组合（默认）**：`ios16-root30.img`（md5 `DC5BE57D14BF99F80C6A5FE4923CD871`）+ `m2-m7c9.img`（md5 `973E019F7B2BD9C52698CA203E1801BA`，**待真机 smoke**）。m7c9 是 0187 诊断内核（WiFi JOIN 诊断），root30 是当前已在 m7c3–m7c8 上连续工作、且包含已去掉 rectest 的 root29 全部内容的最新 root。
2. **若 m7c9 来不及/未通过**：交付 `root30 + m2-m7c8.img`（md5 `ECF79696858A63CFA4BF3C51140C86D8`）。m7c8 是最后一个已完整实测的 boot shim（15:56 启动；WiFi 扫到 19 个 AP，join 仍未成功）。**不要**把 12-27 草案里的 root29+m7bt 当最终候选——m7bt 无 WiFi 相关内核改动，且 root29 当时还只是候选。
3. **是否做干净 root31**：**不建议为“干净”而默认重建**。root29/root30 已经把测试注入 rectest 删掉，root30 相对 root29 只多两个 wifid launchd plist；TCC.db 是功能依赖、libvmhook 是 VoiceMemos 的功能适配，二者不能当“测试垃圾”删。只有下面两种情况才做 root31：① 确认 root30 里还残留测试录音/临时文件/旧的 app 内 vmhook 副本，需要清理；② 主代理愿意再占用一次 TWRP 刷写 + 全套回归（至少 2 分钟连续录音）。root31 必须仍以 root30 为基线，且 root29 作回退。
4. **交付前必须解决的两件事**：① **root30 上复测 VoiceMemos 连续录音 ≥2 分钟**（root29 已实测 2min12s，root30 只多 wifid 改动但没有单独复测的日志）；② **9008 救援链证据**：仓库只备份了分区镜像，不含 firehose/EDL 工具；`Desktop\搞机\...\extract\` 路径 12-30 未找到；notes 里查不到 9008 回读演练记录。docs/08 的“曾验证可进 / 早期演练过一次 / docs/02 checklist”必须降级改写，否则是虚假承诺。
5. **文档**：docs/08 需大改（草案→定稿、候选→root30/m7c9、慢启动、WiFi、验收表、救援、打包清单）；README 头部“阶段 0/无可刷镜像”严重过时；docs/01–07 与 notes/STATUS、M10-wifi-plan 应标历史/被取代，不要当当前状态。建议交付中文 `docs/08` 定稿 + 英文 `README.en.md` / `QUICKSTART.en.md`（不必全文翻译 01–07）。
6. **合规/分发**：公开仓库/公开 zip 只能放脚本、补丁、文档、自写工具；**root 镜像内含 iOS 文件与 ColorOS 的 ADSP 固件、且含设备数据**，boot shim/payload 含 XNU 衍生物，均属私有交付。不要公开分发 root 镜像、固件、ColorOS 包、TWRP recovery 备份、backup-pdrm00、firehose、串口日志。需要补 `THIRD-PARTY-NOTICES.md`（HakiOS/UniXNU-apollo：APSL 2.0 + MIT + BSD-2-Clause-Patent，Bluetooth 来源 MIT，详见 §6.4/§6.5）。
7. **交付包校验**：MD5 用于和刷机流程对齐，**SHA-256 作为权威指纹**；两份都要写进 `BUILD-INFO.txt`、`SHA256SUMS.txt`、`MD5SUMS.txt` 与 docs/08。root30/m7c9/m7c8/root29 的 MD5+SHA-256 已在 §3.3 实测，可直接抄。

---

## 1. 核对范围与证据口径

已读/已查（只读）：

- `docs/08-交付清单与刷机流程.md` 全文 108 行（17:06 重读核对行号）。
- `notes/next-session.md` 头部 75 行（16:55 快照）+ 关键词检索（rectest、libvmhook、TCC、9008/EDL、wifid、TWRP、root29/30 等）。
- `tools/wsl/putroot30-vm.sh`、`hfsvm-putroot30.sh`、`putroot29-vm.sh`、`hfsvm-putroot29.sh`、`hfsvm-putroot25.sh`、`patch_vm.py` 关键行；`round30.log` 尾；`logs/build-m7c9.log` 尾；`tools/build-m7c9.ps1` 产物信息。
- D 盘：`D:\hackios-images`、`D:\刷机`、`backup-pdrm00\bk`、`C:\Users\Elysia\Downloads\OplusEDLTool_release_v3.2026.025`、`Desktop\搞机` 只读列表；`Get-FileHash` 实算。
- `research/ref-apollo/UniXNU-apollo-main/NOTICE` 及各 LICENSE 头；仓库根/README；`docs/02` 路线 B、`notes/M3-status` 红线。
- 本机 `git` 不在 PATH，因此没有 git 历史/diff 证据；root 内容以构建脚本 + notes 记录为准，未挂载 root30 镜像逐文件复核（标“推断”）。

未能核实：root30 文件系统内 TCC.db/录音残留/旧 dylib 的实际存在（需 qemu 挂载查，见 §4.5）；m7c9 真机运行；9008 当前可用性；round29w19 是否已执行（16:55 时 logs 无 round29w19 记录）。

---

## 2. docs/08 逐条偏差核对（对照 2026-12-30 16:55 状态）

### 2.1 必改项（行号按当前 108 行版本）

| # | 行 | 现文/问题 | 实际状态（证据） | 应改为 |
|---|---|---|---|---|
| D1 | L1, L3 | “草案，随最终 root 镜像定版”“状态：草案（2026-12-27 更新）” | 已到定版阶段；当前候选已是 root30，不再是 12-27 的 root29 | 标题去掉“草案”，改为 `（定稿 v1.0，2026-12-30/31）`；状态改为“定稿；最终镜像以本文件 §1 与 checksum 为准；后续项见 notes” |
| D2 | L5 | “PMIC 只读” | 12-29 21:12 用户明确授权写 PMIC GPIO6 `0x41`（仅该寄存器；VIN 修复；0184 起每次 boot 写 1 次）。其余 PMIC 访问仍只读 | 改为：“PMIC 默认只读；唯一例外：经机主 12-29 21:12 授权，0184/0185 内核在 boot 时写 GPIO6 `0x41`（VIN，1 次/启动，仅此寄存器）；不得新增任何 PMIC 写” |
| D3 | L8–10 | 候选组 root29 + m2-m7bt（k49+0163，md5 B816…） | 12-27 的旧候选。root30 已实测到 m7c8；m7c9 待测。m7bt 没有后续 WiFi/音频/按键等改动 | 替换为：“最终候选：**root30**（`DC5BE57D…`）+ **m2-m7c9.img**（`973E019F…`，待 12-30 smoke）；回退：root30+m7c8（`ECF79696…`）；历史基线：root29（`6768B01E…`）。” 单列“配对矩阵”（§3.4） |
| D4 | L10 | “root29 = root25 去掉测试用 launchd 作业…与 /usr/bin/rectest*” | 仍正确但不完整；root30 = root29 + wifid launchd enable，其余无改动；root29 还保留 libvmhook/VoiceMemos | 补一句：“root30 = root29 + wifid 的两个 launchd plist（去 `_LimitLoadToDeviceTree`，使 wifid 可加载）；root29 = root25 clean（保留 libvmhook 与 VoiceMemos 补丁）。” |
| D5 | L16 | `root<final>.img` 泛称；只列大小；未写 md5/sha、内容边界 | 实际文件名是 `D:\hackios-images\ios16-root30.img`（**没有** `root30.img`）；17,179,869,184 B；据谱系含 TCC.db、/fw（ADSP）、VoiceMemos+vmhook、wifid launchd 使能（定版前只读核对） | 写具体文件名 + MD5/SHA-256 + 内容摘要 + 数据边界；注明“当前候选 root30；若做 root31 则同步替换哈希”；注明写入路径仅 `/dev/block/sda11`（userdata）且经 TWRP + `tools/flash-resume.py` |
| D6 | L17 | `port\pdrm00\shim\m2-<final>.img`，未写 payload/哈希/构建来源 | 现有 `m2-m7c9.img`（99,789,248 B，k64+0187，CI artifact 18224889571，kernel 27,638,224 B，payload-m7c9.bin 27,065,984 B）；m7c8 为 k63+0186，artifact 18222715481。`m2-m7bt` 是旧 k49 | 写具体 `m2-m7c9.img`、payload-m7c9.bin、md5/sha256、CI run/artifact、k 号/补丁上限（0187）、boot-args 全文；并写清“若 m7c9 smoke 未过则用 m7c8，不迟于 12-30 晚定版” |
| D7 | L18 | “backup-pdrm00（已有）：原厂分区备份/当前 TWRP recovery 镜像等（9008 与回滚用）” | `bk/` 共 18 项分区备份（含 recovery-current-TWRP.img 128 MiB、xbl/abl/boot/…），**无 firehose/firehose 配置/EDL 工具**；“9008 用”夸大 | 改为：“`backup-pdrm00\bk\` 18 个分区镜像（原厂分区备份 + 当前 TWRP recovery）；**不含** 9008 firehose/引导程序；仅私有，不公开分发；回滚用（TWRP 重刷 userdata/恢复分区）”；救援另见 §3 |
| D8 | L19 | 把 `docs\01..08` 与 `notes\next-session.md` 一并当交付文档 | docs/01–07 是 12-03 阶段 0 旧稿；README 仍写“阶段 0，没有任何可刷镜像”；docs/08 是 12-27 草案；notes/STATUS 12-19 已过时；M10-wifi-plan 的“WiFi 未开始/缺 bd_j3s.elf”已过时 | 分层：当前文档 = `docs/08` 定稿 + 新 `docs/09-验收与救援.md`（可选）+ README 更新；`docs/01–07` 标注“阶段 0 历史归档，部分内容已被 08/notes 取代”；notes 作为内部记录不进公开包；M10 标“已部分实现（扫描）/JOIN 未完成” |
| D9 | L20 | tools 列表只列 5 个；把 `round*.ps1` 当复现工具 | 还有 `build-m7c9.ps1`、`round29w*.ps1`、`round30.ps1`、`wsl\putroot*.sh/hfsvm-*.sh`、`patch_vm.py`、`patch_adt.py`、`gh-commit-files.ps1`、`ref-tools\sweet-log-pull.sh` 等；round/round29w/round30 硬编码旧 md5/旧镜像（m7c3 等），用户照跑会刷错 | 分两类：**支持路径** = `flash-resume.py`(+`fastboot boot`)；**归档复现** = 构建脚本/round 脚本（`round29w19.ps1`、`build-m7c9.ps1` 等，注明“历史记录，自担风险，可能刷旧镜像”）。不要建议用户执行 round/round30 脚本 |
| D10 | L22–23 | “boot 镜像的 XNU 必须 ≥ root 依赖的补丁版本；round*.ps1 的 md5 等于交付 md5” 太虚 | root30 需要 m7c3+（ADT udid-version=2 修正在 shim payload；≤m7bs 会回到 10–15 分钟慢启动，且无 WiFi/按键/音频后续支持）；round29w*/round30 内嵌旧 md5 | 换成具体配对矩阵 + 约束：“root30 只配 m7c3–m7c9；最终推荐 m7c9（待 smoke）/m7c8；≤m7bs 禁止配 root30；boot 镜像哈希见 §3.3，历史 round 脚本里的哈希不作交付校验值” |
| D11 | L29 | TWRP 进法：电源+音量下；fastboot 下 `fastboot reboot recovery` | 基本正确；`fastboot reboot recovery` 12-21 验证过；从 iOS 无 adb，需按键关机再进 TWRP；长按电源 10–15 s 可从挂起恢复 | 保留并补：“iOS 下无 adb：长按电源关机 → 电源+音量下进 TWRP；fastboot 态用 `fastboot reboot recovery`；若卡死先长按电源 10–15 s；**不要 `fastboot boot` TWRP 镜像**” |
| D12 | L30 | 只写 `adb devices` | 正确；但未给 fastboot 路径/期望值 | 保留 adb 命令，补 `fastboot` 同目录、`fastboot devices` 期望 `7a9ba189 fastboot`；TWRP 刚起时 adb 可能晚几秒，重试一次 |
| D13 | L31 | 硬编码 “COM13” | COM 口随枚举变化；TWRP 重新枚举后编号可能变；`sweetusb=3` 才暴露 CDC-ACM 控制台 | 改为：“关闭任何占用该 CDC-ACM 串口的采集脚本（设备管理器/日志中确认实际 COM 号，非固定 13）；TWRP 的 adb 与串口无关；boot shim 启动后 COM 会重新枚举，刷写期间不要跑采集” |
| D14 | L34–39 | 命令写 `root<final>`；时间“约 20–25 MB/s，16 GiB 约 8.5 分钟”；STALL 120 s 保留断点；未写“只写 sda11” | `root30` 用 `ios16-root30.img`；实测约 26–32 MB/s（root30 写入含 8.5–10 分钟量级）；20 MB/s 需约 14 分钟（L39 内部不一致）；`flash-resume.py` 是续写用户态（TWRP 内 dd + seek）；不能与 round 脚本同时用 | 写具体文件/日志名；速度改“实测约 26–32 MB/s（约 8.5–10 分钟）；若降到 20 MB/s 约 14 分钟”；注明“只写 `/dev/block/sda11`，不碰其他分区；运行前确认无其他 round 脚本/刷写脚本占用设备；STALL 后重跑同命令续写，先确认仍 `adb devices = recovery`” |
| D15 | L40–46 | 设备侧 md5 命令与“必须与 Get-FileHash 一致”正确；但没有期望值；未写 count 含义/耗时 | 17,179,869,184 B = 16384 MiB，`count=16384` 正确；设备侧 md5 约 1.5–2 分钟；root30 期望 `dc5be57d14bf99f80c6a5fe4923cd871`（round30.log 16:52:57 实际一致） | 填入期望 md5（root30；root31 同步更新）；写“取小写比较；不一致→重刷→重验”；保留 `Get-FileHash ... -Algorithm MD5` 并加 SHA-256 校验；注明“此命令只读 sda11，约 1.5–2 分钟正常” |
| D16 | L48–55 | fastboot boot 流程正确；未给期望 md5/确认项 | `m2-m7c9.img` md5 `973e019f…`；boot 后 90–120 s 见 `SWEET FB: display on`；`fastboot boot` 是 RAM 临时引导 | 保留命令；加“boot 前核对 shim md5；出现 `7a9ba189 fastboot` 才继续；boot 成功显示 `Sending 'boot.img' … OK`、`Booting OK`”；强调**绝不 `fastboot flash boot`** |
| D17 | L57–63 | L57 仍说“新 root 镜像首次启动可能 10–15+ 分钟才亮屏”，与 L61–63 的“m7bt 起 90–100 s”自相矛盾；“新 root 镜像首次启动”表述也错 | 慢启动根因是 ADT `/product` 的 `udid-version=1`，**修在 boot shim payload 的 ADT**；m7bt 起改 `udid-version=2`，实测亮屏约 90–100 s（root28 serial L3007、root29 L2683；root30+m7c3 L2886）。root 镜像本身不是慢启动变量 | 删掉 L57 的“10–15+ 分钟”旧说法，改为：“m7bt 及以后（含 m7c3–m7c9）亮屏约 90–120 s；仅 ≤m7bs 的历史 shim 才需要 10–15 分钟。判断依据：串口 `SWEET FB: display on`/ring 增长；COM probe 失败≠内核死（err 31）。如果变成 10–15 分钟，检查是不是 boot 了旧 shim。” |
| D18 | L65–68 | §2.2 结尾“仍要等慢启动”；“直接从 iOS `adb reboot bootloader`”不可行（iOS 无 adb）；未写回退 | 日常换内核可 `adb reboot bootloader` 仅在 TWRP/fastboot 可用 adb 的环境；iOS 需关机+按键进 TWRP；等待应为 ~90–120 s；换错内核可 fastboot boot 旧 shim 回退（无需重刷 root） | 改为：“日常只换内核：从 iOS 关机 → TWRP（电源+音量下）→ `adb reboot bootloader` → `fastboot boot m2-m7c*.img`（不要重刷 userdata）；等待约 90–120 s；若新内核异常，回到 TWRP/fastboot，boot 上一版 shim（m7c8 或 m7c7）即可，不改 root” |
| D19 | L70–75 | 禁止项：只列 boot/system/super/vbmeta、fastboot boot TWRP、PMIC 写、不覆盖 TWRP | 缺：不得 `fastboot flash recovery`/任何分区、不得手动 dd 其他块设备、不得在刷写时并行跑 round/采集、PMIC 例外、不得把 root 镜像写进非 userdata | 扩为 §5.6 的完整清单；“不 `fastboot flash` 任何分区（boot/system/super/vbmeta/recovery/dtbo…全都不行）”，`fastboot boot` 仅用于 shim，TWRP 已在 recovery 分区，用 `fastboot reboot recovery` |
| D20 | L79–83 | 救援链：“adb reboot edl 曾验证可进”“9008 演练早期做过一次（见 docs/02 checklist）”“固件/备份在 backup-pdrm00（详见 docs/02）”；“电源+音量下/上 进 TWRP 或 fastboot” | ① `adb reboot edl` 只在 adb 可用的系统/TWRP 里能发；② notes 无 9008 回读演练记录，docs/02 没有 checklist；③ backup-pdrm00 只有分区镜像，**无 firehose/EDL 工具**；仓库明确不附 firehose；④ firehose 曾提 `Desktop\搞机\PDRM00domestic_11_C.17_...\extract\`，12-30 未在 Desktop 找到匹配目录；OplusEdlTool 在 `Downloads\OplusEDLTool_release_v3.2026.025` 存在；D:\刷机 有欧加秒解资料包/高通工具箱；⑤ 电源+音量上 ≠ 已验证的 TWRP 键 | 改写为“分级救援”：① TWRP（电源+音量下，已验证）② fastboot（`fastboot reboot recovery`/按键）③ 9008（材料在位但本仓库未验证；`adb reboot edl` 仅 adb 可用时；需自备与机型匹配 firehose + OplusEdlTool；不承诺可回读）。删“曾验证”“早期演练过一次”“docs/02 checklist”三处无据表述；若主代理能在交付前实测 9008 握手，再把证据补进 docs/09 并保留原句 |
| D21 | L87–100 | 验收表整表 12-27 版 | 多行过时/错误：WiFi 行、慢启动行、录音行、音量/息屏行、蓝牙/相机/GPU 行证据、`m7xx/rootN` 泛称；缺截图、9008、充电速度、录放音回归；未区分“已验证/未验证/未实现” | 整表替换为 §5.7（可直接抄）；日期改 2026-12-30；把“未开始”统一为“未实现（仅研究计划，无驱动/无提交）”；每项给验证方法 + 证据文件/L 行 |
| D22 | L104–108 | 打包核对清单 12-27 版 | ① L104“root29 待用户复测”已过时（root29 已实测 2min12s；root30 需复测）；② 未写 SHA-256；③ L107“9008 引导程序可用”不实；④ 未覆盖许可/固件/隐私/镜像干净性/公开私有划分；⑤ 未列 m7c9 | 换成 §6.3 的定版门禁清单；加“生成 `SHA256SUMS.txt`/`MD5SUMS.txt`/`BUILD-INFO.txt`；公开包不含镜像/备份/固件/firehose/logs；root30 在最终 shim 上复测录音 ≥2 min 与 WiFi 扫描；9008 仅写实际核实到的材料位置” |
| D23 | L99 | “WiFi 未开始；仍缺 bd_j3s.elf、regdb.bin；kernel 需 LinuxKPI+ath11k” | 已过时：QCA6390 已能扫描并列出 19 个 AP（m7c7，15:27，`lx: THE SCAN HEARD 19 NETWORKS`；wifid 11 SCAN_RESULT answered）；JOIN 未成功（m7c8 开放网络 JOIN 被 lx 拒 ENOTSUP；带密码 JOIN 未被观察到发出；m7c9 0187 专门抓 JOIN） | 改为“WiFi 扫描/列表 ✅（m7c7）；连接 ❌ 未实现/未验证（m7c9 在查 JOIN，12-30 待测）；参考 M10-wifi-join 研究” |
| D24 | L100 | 蓝牙/相机/GPU/传感器/振动“未开始”+ 指向 M7/M9/M10 计划 | 没有实现；M7/BT/Cam/Sensor 前瞻 notes 是研究/计划，部分子代理 12-30 因 429 失败；不能暗示已有方案即可交付 | 改为“未实现（仅前瞻研究/计划，无驱动、无验证）；不在本次交付验收范围”；如需，列 `notes/M11–M14`（若存在）为后续路线 |
| D25 | L94 | “VoiceMemos 录音 ✅（root25 起可录；root29 去测试作业后待连续录音复测）…root29 clean” | root29 已实测：用户 12-27 录 2min12s 未停（notes L274–275，用户 m30889）；root30 未单独复测；root25 时需 TCC.db 与 vmhook | 改为“VoiceMemos 连续录音 ✅ root29（用户 2min12s，m30889）；root30 同谱系仅多 wifid plist，**已在 root30 上复测 ≥2min（勾选）** 或标‘待复测’”；证据分开写 |
| D26 | L95–97 | 慢启动证据只到 root28/29；音量/息屏仍“❓ root24–28 未复现” | m7c7（root30）用户实测音量上键 ✅（4 次按下/松手干净）、电源键 ✅；息屏/亮屏成对；音量下键也正常（用户截图测试时按下/松开 HID 0xea 成对，L4567–4582 等）；root30+m7c3 display L2886 | 更新为：慢启动 root30+m7c3 L2886；音量上/下键 ✅（m7c7 用户实测 + root29w17 日志）；电源键/息屏 ✅（m7c7）；另加“截图 电源+音量上：未验证；用户之前按的是 电源+音量下（该组合 HID 送达但不产生截图）”；保留“息屏偶发失效未复现、持续观察” |
| D27 | L98 | 充电显示证据 OK（m28762）；无充电速度/电流结论 | 仅显示正常；未验证快充/电流；PMIC 只读 | 保留显示结论；加一行“充电速度/快充：未验证，不在承诺范围”；提醒不要为验证去写 PMIC |
| D28 | L89 | “XNU 启动、HFS+ 根、锁屏、触控、桌面 ✅ m7xx/rootN” | 证据太泛；root30+m7c8 15:56:16 boot 至桌面是当前最新全链路证据；root30+m7c3 16:53 首亮屏 L2886 | 具体化为“root30 + m7c3（12-29 首亮 L2886）→ m7c8（12-30 15:56 启动、用户操作）→ m7c9（待定版复测）”；触控/桌面另注明 root3 冷补丁与 m7c8 实测 |

### 2.2 可保留 / 只需小补的段落

- L16 对 HFS+ iOS 16.7 根、补丁后系统、App/容器/HAL 的描述正确；L29 “电源+音量下进 TWRP”正确；L30 adb 路径；L31 “TWRP 的 adb 与串口无关”原则正确；L34–46 框架正确（改字/补哈希）；L48–55 命令正确（加 md5 与前置确认）；L59 COM probe 失败≠内核死、err 31 正确；L70–75 方向正确（按 §5.6 补全）；L81 路线 B 的“需 9008 驱动和对应 kona/OPPO firehose、风险高”在 docs/02 中本身写得谨慎，可保留并引用 docs/02。
- docs/02 里“仓库不附 firehose/工具箱”与 M3-status 红线仍是有效约束；只需在 docs/08 把备份与救援材料说清楚，并把 `docs/02` 的路线 B 标“未复测、自行评估风险”。
- L104 的验收覆盖“冷启动→锁屏→解锁→桌面→触控→音频→录音→息屏→音量键→充电显示”方向对，补 WiFi 扫描、录音时长、m7c9 及哈希/干净性门禁。

### 2.3 docs/08 建议成稿骨架

`# 08 交付清单与刷机流程（定稿 v1.0）` → 红线与 PMIC 例外 → §1 最终镜像与配对（root30/m7c9，回退表；checksums）→ §2 首次刷入（含 TWRP 进法/验证/日志/等待）→ §3 日常换内核 → §4 回退 → §5 9008 救援（据实）→ §6 禁止事项 → §7 验收清单（§5.7）→ §8 交付物与打包核对（§6.3）。英文配套见 §6.6。

---

## 3. 最终交付物清单与镜像/哈希台账

### 3.1 推荐交付组合（决策树）

```
最终 root = ios16-root30.img  （默认；若做 clean root31 见 §4.4 且需重验）
最终 shim = m2-m7c9.img       （若 12-30 晚 smoke 通过：启动/触屏/声音/录音/音量/电源/WiFi 扫描）
           └─ 否则 m2-m7c8.img（已验证回退；WiFi join 仍失败）
boot 配对：root30 + m7c9（推荐）；root30 + m7c8（已实测回退）；root29 + m7c3/m7c7（历史回退，需按日志确认）
禁止配对：root30 + m7bt / ≤m7bs（慢启动回归、无 WiFi/按键/音频后续修复）
```

判断依据：m7c8 是最后一个有完整用户实测的 shim（15:56:16 boot；19 AP 扫描；用户密码框点击）；m7c9 只多了 0187 的 JOIN 日志钩子，不改功能逻辑，但**未上机**，不能直接写“已验证”。m7c7 是音量上/电源键/WiFi 扫描首次用户实测通过的一版（root30 盘），可作二级回退。

### 3.2 交付物清单（建议）

| 类别 | 文件/内容 | 必要性 | 说明 / 去向 |
|---|---|---|---|
| 最终 root | `ios16-root30.img`（D:\hackios-images\；17,179,869,184 B；md5/sha 见 §3.3） | 必须 | 私有交付；可考虑复制到 `release\images\`（D 盘，注意空间）；不进 git |
| 最终 shim | `port\pdrm00\shim\m2-m7c9.img`（99,789,248 B）+ `payload-m7c9.bin`（27,065,984 B） | 必须（推荐） | 私有；若 m7c9 未过，改 `m2-m7c8.img` + `payload-m7c8.bin`；两版都建议留档 |
| 回退镜像 | `ios16-root29.img`（md5 `6768B01E…`，sha `1CA42205…`）；`m2-m7c8.img`；旧 `m2-m7c7.img` | 必须（留档） | 不进公开包；文档写明回退路径与配对；m7bt/旧镜像不再作为候选 |
| 哈希/构建档案 | `SHA256SUMS.txt`、`MD5SUMS.txt`、`BUILD-INFO.txt`（见 §6.1/§6.2） | 必须 | 列 root30/root31、shim、payload、工具、文档；含 CI run/artifact、k 号/补丁上界、boot-args、构建时间、root↔shim 配对 |
| 中文文档 | `docs/08` 定稿 v1.0；更新后的 `README.md`；`docs/09-验收与救援.md`（可选，若 08 太挤） | 必须 | docs/01–07 标“阶段 0 历史”；notes 内部记录；docs/08 为唯一现行刷机说明 |
| 英文文档 | `README.en.md`、`docs/en/QUICKSTART.md` + `STATUS.en.md`（1–2 页，涵盖最终镜像/刷机/回退/验收/限制/许可） | 建议（must for 公开） | 不必翻译 01–07；英文以“最终用户快速上手 + 已知限制 + 合规”为准；与中文版哈希/版本号一致 |
| 工具脚本 | `tools\flash-resume.py`；`tools\make-r3-image.py`；`tools\build-m7c*.ps1`、`round29w*.ps1`、`round30.ps1`、`gh-commit-files.ps1`；`tools\wsl\*`（mk-touch3/putroot/patch_vm 等）；`ref-tools\sweet-log-pull.sh`、`sweet-log.py` | 必须（作为归档） | 用户支持路径只保留 `flash-resume.py` + fastboot；其它注明“构建/实验归档，硬编码旧哈希”；随包给 `tools\README.md` 说明 |
| 源码/补丁 | `github/pdrm00-ios16/xnu/patches/0001–0187` 与构建工作流/ref-shim 说明；WSL `/root/work/w3/xnu` 快照（或导出补丁集） | 建议 | 若公开源码包，务必把补丁同步到 0187；确认无设备私有数据/无 Apple 专有代码入包；WSL 树不在 C: |
| 救援说明 | docs/08 §9008 + 本方案 §5.5；`backup-pdrm00\bk` 清单；TWRP 当前镜像说明；`OplusEDLTool`/firehose 位置（如确认） | 必须 | **仓库不附 firehose**；不得写成“包内可用”；私有说明中可列外部材料路径与机型匹配注意事项；`backup-pdrm00` 只私有留档 |
| 许可/第三方声明 | `LICENSE`（自写部分，待主代理定）；`THIRD-PARTY-NOTICES.md`；`licenses/`：APSL-2.0、MIT（HakiOS）、BSD-2-Clause-Patent（UniXNU-apollo）、Bluetooth 来源 MIT/授权说明；固件来源声明（ColorOS 包，不随包分发） | 必须（公开/交付都要） | 详见 §6.4/§6.5；根镜像含 iOS 与固件 → 只能自用/私下交付，公开不得分发 |
| 测试证据（私有） | `logs\serial-root30*.txt`、`round30.log`、`build-m7c9.log`、`research\artifacts\k64`、round29w17/18 日志、用户验收记录 | 建议 | 不进公开包；用于审计；注意日志可能含设备序列号/MAC/SSID |
| TWRP/备份 | `backup-pdrm00\bk\*`（18 项）；`recovery-current-TWRP.img` 不在公开 zip | 私有 | 保留；TWRP 仍在 recovery 分区；项目不 flash recovery |

### 3.3 哈希台账（2026-12-30 17:00–17:04 实算，可直接写进 BUILD-INFO）

| 文件 | 大小（B） | MD5 | SHA-256 | 状态/备注 |
|---|---:|---|---|---|
| `ios16-root30.img` | 17,179,869,184 | `DC5BE57D14BF99F80C6A5FE4923CD871` | `1307B6C0A972D90176543D76FED8FADCAC6E60C788B1314091E774A4DCB9FA3C` | **最终 root 候选**；与 round30.log 设备侧 md5 一致（12-29 16:52:57） |
| `ios16-root29.img` | 17,179,869,184 | `6768B01E13D04F995A700EB86B866593` | `1CA4220530AE048A610855AFCA3FF65935CB06EE651852D53D43C80E990C2289` | 回退 root；root25 clean + launchd-clean；用户已测 2min12s 录音 |
| `m2-m7c9.img` | 99,789,248 | `973E019F7B2BD9C52698CA203E1801BA` | `B947E313E61090F4A6DE7DDB0B7F1EB63B1DE5E067F08F850E101149E5DB8D23` | k64+0187；CI run 52709917100 attempt2，artifact 18224889571（70,790,499 B 源码包；kernel 27,638,224 B，sha256 `b49d116b6d0d97fd92b7d90fcc7bb0f1c2b3e23d1b3089c65b027c1a2b87103f`，md5 `D45F422A4A676EE6B4A9310AB9E4CE7A`）；**待真机 smoke** |
| `payload-m7c9.bin` | 27,065,984 | `E17F99CE75A918A975EAB0990F0E473F` | `F2F30DA2946C0827543E11363FADA9456C0F6B495688607B06B602446D6B6C8A` | m7c9 内嵌 payload |
| `m2-m7c8.img` | 99,789,248 | `ECF79696858A63CFA4BF3C51140C86D8` | `90846C7B467AEF8DB6E14626666C4D499F2F25B3561102E4CBDE4F081DEAB6EF` | k63+0186；artifact 18222715481（70,787,090 B）；已实测（扫描/join 诊断） |
| `payload-m7c8.bin` | 27,065,984 | `CF62AC1F25A7A48B63BEE40B850C3CF8` | `740060B05270BBEB7676C24EA16F4B23FD4DF67D15275FBBBD1269646F4C8062` | m7c8 内嵌 payload |
| `m2-m7c7.img` | 99,789,248 | `47AB1515384544C42FCEF27B6B01B191` | `D8CB99090BF6E697F304433BFDC10242019362DD9629049EF9E13CBF0ACC7F92` | k62+0185；音量上/电源键/WiFi 扫描首次用户实测通过 |
| `m2-m7bt.img` | — | `B816CB88EC0B5443984966BD233A104A` | — | **旧候选，不交付**；仅历史引用（k49+0163，首次 ADT 修复） |
| `m2-m7c3.img` | — | `4EC3CEA5A0FDAF15539CA68F06B6BE82` | — | root30 首亮屏所用（round30.log）；旧回退参考 |

> 说明：① SHA-256 优先（MD5 仅与 `flash-resume`/文档历史对齐）；② 复制/打包后再各算一遍并与此表比对；③ `round29w19` 若构建了新 shim，请以实际文件名与哈希为准，更新本表；④ 所有 `payload-*`/`m2-*` 均在 `port\pdrm00\shim\`。

### 3.4 boot shim 与 root 配对、boot-args

m7c9（k64=0187）与 m7c8（k63=0186）的 boot-args 均为（从 build 脚本/notes 核对）：

```
sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0
sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a
```
（另含 ADT `udid-version=2`、`serial=3`、0183/0184 VIN 修复默认开启等内核/ADT 参数；0185 起 `ml_io_map` 2×64 KB 映射 GPIO 通道；0186 加 JOIN 记录；0187 加 800 条上限后的 set/get 诊断。）

| 参数 | 作用 | 最终是否保留 |
|---|---|---|
| `sweetusb=3` | CDC-ACM 串口控制台（0 off/1 状态上报/2 CDC-ECM/3 ACM） | 保留（便于救援/验收；若出“静默版”另做并重测） |
| `sweet_sound=4` | 音频 bring-up 档位（功放/iOS 播放路径；当前用户已验证播放） | 必须保留 |
| `sweet_mic=4`, `sweet_mic_path=0` | 麦克风采集路径 | 必须保留 |
| `sweet_wifi=6`, `wifi_bdf_phone=1`, `wifi_station=1`, `wifi_mac=00:03:7f:12:bb:9a` | QCA6390 固件/station 模式/MAC | 必须保留（WiFi 扫描依赖） |
| `sweetvinfix`（0183+，默认开） | VIN 修复，写 GPIO6 `0x41` | 保留；文档写明 PMIC 授权例外 |
| `sweetadsp=1` | ADSP 探针 | 保留 |

配对矩阵（建议写进 docs/08）：

| root | 可配 shim | 已实测证据 | 结论 |
|---|---|---|---|
| root30 | m7c9（待 smoke）、m7c8、m7c7、m7c3 | m7c3 首亮（12-29 16:53）；m7c7 音量/电源/WiFi 扫描；m7c8 启动+19 AP+join 诊断 | 最终 root；推荐配 m7c9（过）或 m7c8 |
| root29 | m7c3、m7c4–m7c7（同谱系） | 用户长录音 2min12s；m7bt 起 ADT 修复 | 回退 root；不再作为最终候选 |
| root25/更早 | ≤m7c3 等旧 shim | 有 rectest 作业，会打断录音（root28 发现） | **不要交付** |
| 任意 root | m7bt 或更早 | 慢启动（无 ADT 修复）；无 WiFi/按键等后续改动 | **禁止配 root30**；仅历史 |

---

## 4. root30 改动调研、干净性判断与 clean root31 方案

### 4.1 root30 的构成与谱系（据构建脚本）

```
root24（TCC.db 已预置；VoiceMemos 补丁 + /usr/lib/libvmhook.dylib 早期版）
  └─ root25 = root24 + hal25 overlay（libvmhook 108,480 B md5 9021708F…、VoiceMemos 9e797f57…、rectest/rectest_ent、HakiosAudio 等）
       └─ root29 = root25 去测试注入：删 /usr/bin/rectest、/usr/bin/rectest_ent、com.hakios.rectest.plist；
           替换 launchd DB 为 launchd-clean.plist（795,221 B，md5 fa3a3203…，530 jobs）；保留 libvmhook/VoiceMemos；md5 6768B01E…
            └─ root30 = root29 + 两个 wifid plist（其余 No other change；md5 DC5BE57D…）
```

- root30 构建：`tools\wsl\putroot30-vm.sh` → `hfsvm-putroot30.sh`（QEMU 挂 HFS+，写文件后 fsck，复制到 `/mnt/d/hackios-images/ios16-root30.img`，两端 md5）。
- root30 已实机：12-29 16:51:29 写入 `sda11`，16:52:57 设备 md5 一致，16:53:05 `fastboot boot m2-m7c3.img`，serial-root30 `SWEET FB: display on` 在 L2886；之后 m7c4–m7c8 均在其上跑（m7c8 15:56–16:26）。
- root29 已实机：去掉 rectest 后用户 12-27 录 2min12s 未停（m30889），且 clean 后无 rectest 匹配。

### 4.2 特殊改动清单（哪些是功能依赖、哪些是测试注入、最终如何处置）

| 项 | 位置/证据 | root30 状态 | 性质 | 最终处置 |
|---|---|---|---|---|
| **TCC.db**（麦克风权限预置） | `/private/var/mobile/Library/TCC/TCC.db`（schema v27；access 行 kTCCServiceMicrophone / com.apple.VoiceMemos / auth_value=2）；root12 起预置（mktccdb.py） | **推断仍在**：root12→…→root25→root29/30 的构建脚本均无删除步骤；root30 = root29 + wifid plists | 功能依赖（VoiceMemos 录音不弹窗/直接可用；VoiceMemos 带 `com.apple.private.tcc.allow` + sweet_amfi CS_PLATFORM_BINARY） | **保留**；不要当“测试垃圾”删。clean root31 若去 TCC.db 必须重测录音权限链路，失败即回退。定版前挂载确认存在 |
| **libvmhook.dylib**（VoiceMemos 适配） | `/usr/lib/libvmhook.dylib`，108,480 B，md5 `9021708F65C1406F969B5679F2C88303`；`/Applications/VoiceMemos.app/VoiceMemos` md5 `9e797f57815e72ef8e529566a60a13f9`（LC_LOAD_DYLIB `/usr/lib/libvmhook.dylib`，root19 起绝对路径；patch_vm.py 重算 ad-hoc CodeDirectory） | 保留 | **功能适配 + 诊断日志**：预建录音输出文件（修 -17508/-17507）、30 个 hook、可打印 `vmhook:` 日志；不是可随意删的测试 dylib | **保留**。可选的“干净化”是换成无日志 stub/精简版，但需重编、重打 VoiceMemos、重测录音——**不建议在交付窗口做**；README 说明它是兼容 shim |
| rectest（录音测试注入） | `/usr/bin/rectest`、`/usr/bin/rectest_ent`、`/System/Library/LaunchDaemons/com.hakios.rectest.plist`；曾由 hal25 注入，每 boot 150 s 后每 ~10 s 抢 AVAudioSession 导致自动停 | **root29 已删；root30 继承 root29，应无** | 测试注入，必须去掉 | 保持移除；定版前在 root30 上确认 3 个路径均不存在、launchd DB 无 `com.hakios.rectest`。无需新建 root31 来做这件事 |
| **launchd DB** | `/System/Library/xpc/launchd.plist`；root29 用 launchd-clean.plist（795,221 B md5 fa3a3203…，530 jobs）；root30 用 launchd-wifi.plist（795,182 B md5 `323ab11416de61d90b8c461070991c7a`） | root30 为 launchd-wifi | 功能依赖（root29 去测试作业；root30 打开 wifid 作业，去 `_LimitLoadToDeviceTree`） | **保留**；不要用旧 root 的 launchd 覆盖 |
| **wifid plist** | `/System/Library/LaunchDaemons/com.apple.wifid.plist` ← wifid-wifi.plist（500 B，md5 `9f8d9123a62093b827f15323906f95ee`；去 `_LimitLoadToDeviceTree`） | root30 新增（root30 相对 root29 唯一改动） | 功能依赖（让 wifid 可加载，WiFi 扫描从 m7c5 起 enabled 用户可见） | **保留**。注意：root30 阶段**没有**改 wifid 二进制；`/usr/sbin/wifid` 2,606,496 B md5 `e7d77c8b7380639469dc08382fa5d36a` 被反汇编分析，不是 root30 的二进制 patch；文档不要写成“root30 打了 wifid patch” |
| `/fw` ADSP 固件 | 根内 `/fw/adsp.mdt`、`b00…b18`；来自 `D:\刷机\PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip`（ColorOS 13；notes/M10-firmware-source.md） | 推断仍在（root30 由 root25 谱系继承） | 功能依赖 + 第三方固件 | **保留**；合规上不可单独公开分发（详见 §6.4） |
| `/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver`、冷补丁、App/容器 | root3 冷补丁、14x–16x 各轮 | 继承 | 功能 | 保留 |
| root27 的 mobilegestalt overlay | notes：root27 是独立分支；root30 不是从 root27 来 | **不应在 root30** | 实验性改动（已由 ADT 修复取代） | 定版前确认 root30 无该 overlay；不要混入 |
| 测试录音/临时文件 | `/private/var/mobile/Library/Recordings/`（如 `19701231 161908.m4a` 等）、`/private/var/tmp/tccdump*`、日志/缓存、旧测试生成物 | 可能仍在（root25/29 构建只检查/清理部分） | 测试残留/隐私 | **clean root31 的主要清理对象**；若不做 root31，交付说明注明“设备内可能留有旧测试录音，首次使用前在 VoiceMemos 删除”；交付前至少列出并评估是否必须清 |
| 旧的 `/Applications/VoiceMemos.app/libvmhook.dylib` 副本 | root18 阶段曾在 app 目录放 dylib；root19 改为 `/usr/lib/libvmhook.dylib` 后是否清掉旧副本未见脚本明确删除 | **待查** | 可能残留的旧副本 | 定版前 `find /hfs -name 'libvmhook*'` 检查；若存在旧副本且不被加载，可在 root31 删；不影响 root30 运行时功能（LC 指向 /usr/lib） |
| root30 盘内测试数据/个人数据 | 容器、WiFi 网络偏好（`/private/var/preferences/SystemConfiguration/…` 等）、TCC.db、App 数据 | 含用户设备数据（SSID/密码 hash 等） | 隐私 | 私有交付；**不要公开镜像**；如需给第三方，另做用户数据清理并重测 |

### 4.3 root30 是否可直接作为最终 root？——建议：可以，默认就是它

理由：
1. root30 已是“clean 后”的版本（root29 去掉 rectest），并在此之上只多了 WiFi launchd enable；TCC.db / vmhook 不是测试注入而是功能依赖，不能为“干净”删掉。
2. 12-29 16:51 刷入 root30 后，m7c3–m7c8 多轮实机都跑在 root30 上，稳定性、慢启动、音量键、电源键、WiFi 扫描均有实测；root29 的同谱系长录音 2min12s 也通过。
3. 需要补的只有一个门禁：**root30 上 VoiceMemos 连续录音 ≥2 分钟**（用户 12-30 再测一次即可；或者主代理接受“root29 实测 + root30 仅多 wifid 两 plist”的论证并在文档如实标注）。如果没有时间复测，文档必须写“root29 已验证 2min12s；root30 同谱系，尚待复测”，不能写 root30 已验证。

### 4.4 可选 clean root31（仅当需要清理测试残留/旧 dylib 时）

**不建议为“去掉 TCC.db/vmhook”而做 root31**。若确实要做（例如发现旧测试录音必须清、旧 dylib 残留），按以下执行：

1. 取 `ios16-root30.img` 的副本（保持 root30 原件不动）；参考 `tools\wsl\putroot30-vm.sh`：`cp --reflink` → `initramfs` → `qemu -drive DST` → `fsck.hfsplus`；或复制 `putroot30-vm.sh` 成 `putroot31-vm.sh` + `hfsvm-putroot31.sh`。
2. 在 QEMU 挂载 `/hfs` 后只做以下删除/核对（**不删** TCC.db、libvmhook、VoiceMemos、wifid plists、/fw、launchd-clean/wifi）：
   - `rm -rf /hfs/private/var/mobile/Library/Recordings/*`（旧测试录音；保留目录）
   - `rm -f /hfs/private/var/tmp/tccdump* /hfs/private/var/tmp/rectest*`（按实际 glob 先 `ls` 确认）
   - 确认 `/hfs/usr/bin/rectest*`、`com.hakios.rectest.plist` 不存在；
   - `find` 检查 `libvmhook*`：只保留 `/hfs/usr/lib/libvmhook.dylib`（若 app 目录旧副本存在则删除）；
   - 确认无 `mobilegestalt` overlay、无 `com.hakios.*` 测试作业；核对 TCC.db 存在；
   - 清 `/private/var/log`/缓存非必须，避免误删系统数据；**不动** `/fw`、`/Library`、HAL、TCC.db、VoiceMemos、launchd、wifid plists。
3. 退出 QEMU → `fsck.hfsplus -f -n`（只查）→ 复制为 `D:\hackios-images\ios16-root31.img` → 两端 `md5sum`/`sha256sum` → 记入 BUILD-INFO。
4. 用 root31 做**一次** TWRP 刷写（同 §5.2，替换文件名/期望哈希）→ 设备侧 md5 → `fastboot boot m2-m7c9.img`（或 m7c8）→ 跑 §5.7 中 P0 回归（启动/触屏/声音/录音 ≥2min/音量/电源/WiFi 扫描；建议含息屏、充电显示）。
5. 任一失败 → 立刻按 §5.4 回滚 `ios16-root30.img`（md5 `DC5BE57D…`，再验 md5）→ 用 m7c9/m7c8 启动；不要交付 root31。
6. 只有全部通过且新哈希已写入 docs/08/BUILD-INFO/notes 后，才把 root31 定为最终 root；否则 root30 仍是最终。

### 4.5 定版前只读核对命令（在 WSL/现有 qemu 流程中，不刷机）

```bash
# 以 putroot30-vm.sh 的方式只读挂载（只启动 qemu，不写文件）
ls -l /hfs/usr/bin/rectest* 2>&1
ls -l /hfs/System/Library/LaunchDaemons/com.hakios.rectest.plist 2>&1
ls -l /hfs/private/var/mobile/Library/TCC/TCC.db 2>&1      # 期望存在
md5sum /hfs/usr/lib/libvmhook.dylib /hfs/Applications/VoiceMemos.app/VoiceMemos /hfs/usr/sbin/wifid
find /hfs -name 'libvmhook*' -o -name '*rectest*' -o -name 'mobilegestalt*' 2>/dev/null | head -40
ls -la /hfs/private/var/mobile/Library/Recordings/ 2>&1
ls -la /hfs/private/var/tmp/ 2>&1 | head -30
# launchd DB 是否含 com.hakios.rectest（在 qemu 内 plutil/grep 均可）
```
（命令需在 qemu 内执行；`hfsvm-inspect-vm.sh` 已提供类似检查入口。）若发现 `rectest` 残留或大量测试文件，再决定是否做 root31；仅“存在 TCC.db/旧录音”不构成重建理由（旧录音可按 §4.4 清理或文档提示用户删）。

---

## 5. 最终刷机流程、回退流程与验收（成稿草案，可直接改写 docs/08）

### 5.1 定稿变量（定版时替换）

```
FINAL_ROOT   = D:\hackios-images\ios16-root30.img      # 或 ios16-root31.img
FINAL_ROOT_MD5 = dc5be57d14bf99f80c6a5fe4923cd871        # 小写
FINAL_ROOT_SHA = 1307b6c0a972d90176543d76fed8fadcac6e60c788b1314091e774a4dcb9fa3c
FINAL_SHIM   = port\pdrm00\shim\m2-m7c9.img              # 若未过：m2-m7c8.img
FINAL_SHIM_MD5 = 973e019f7b2bd9c52698ca203e1801ba       # m7c8: ecf79696858a63cfa4bf3c51140c86d8
PREV_ROOT    = D:\hackios-images\ios16-root29.img        # md5 6768b01e13d04f995a700eb86b866593
PREV_SHIM    = port\pdrm00\shim\m2-m7c8.img              # 二级回退 m2-m7c7.img
```
（m7c9 若未通过 smoke，则 FINAL_SHIM 改为 m7c8，其余根不变；root31 若做，同步换 FINAL_ROOT/MD5/SHA，回退仍 root30/root29。）

### 5.2 首次刷入（TWRP 写 userdata → fastboot 临时引导）——成稿

> 只写 userdata（`/dev/block/sda11`）；`boot`/`system`/`super`/`vbmeta`/`recovery` 等一律不写。全程 `fastboot boot` + TWRP。操作前确认已读并接受 §5.6。

**准备**：手机关机；电脑 `adb`/`fastboot` 在 `%LOCALAPPDATA%\Android\Sdk\platform-tools\`；关闭所有占串口的采集脚本（实际 COM 号以设备管理器为准，不固定 13）；关闭其它 round/刷写脚本；记录起始时间。

**步骤 1：进 TWRP**
- 关机后按住 电源+音量下，出现 TWRP 后松开（已验证进法）。
- 若手机已在 fastboot：`fastboot reboot recovery`（已验证；TWRP 已在 recovery 分区，**不要** `fastboot boot TWRP.img`——会失联）。
- 若卡死/黑屏：长按电源 10–15 秒强制重启，再试；不要连续乱按组合键。

**步骤 2：确认 TWRP 在线**
```powershell
$adb="$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$fb="$env:LOCALAPPDATA\Android\Sdk\platform-tools\fastboot.exe"
& $adb devices        # 期望：7a9ba189  recovery（刚进 TWRP 可能晚几秒，重试一次）
```

**步骤 3：写 userdata（约 8.5–10 分钟；serial 采集先停）**
```powershell
Set-Location C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00
python tools\flash-resume.py D:\hackios-images\ios16-root30.img 0 logs\flash-root30.log
```
- 只写 `/dev/block/sda11`（userdata）；实测约 26–32 MB/s（16 GiB 约 8.5–10 分钟；若只有 20 MB/s 约 14 分钟）。
- 中断/卡住（STALL 120 秒）后：确认仍 `adb devices = recovery`，**重跑同一条命令**即可从已写偏移续写（脚本自动算 seek）；不要换脚本或并行刷写。

**步骤 4：设备侧 MD5 校验（约 1.5–2 分钟）**
```powershell
& $adb shell "dd if=/dev/block/sda11 bs=1M count=16384 2>/dev/null | md5sum"
# 期望：dc5be57d14bf99f80c6a5fe4923cd871  （root31 用 root31 的 MD5；小写比较）
Get-FileHash D:\hackios-images\ios16-root30.img -Algorithm MD5
Get-FileHash D:\hackios-images\ios16-root30.img -Algorithm SHA256
```
- 必须与 §3.3 的 MD5 一致（`count=16384` = 16 GiB 镜像长度，不是整块 eMMC 大小）；不一致 → 重跑步骤 3 → 再验。推荐同时核对 SHA-256 与 `SHA256SUMS.txt`。
- 校验通过前不要 boot。

**步骤 5：进 fastboot 并临时引导最终 shim**
```powershell
& $adb reboot bootloader
& $fb devices                 # 期望：7a9ba189  fastboot
& $fb boot port\pdrm00\shim\m2-m7c9.img   # 先核对 shim 自身 md5 = 973e019f7b2bd9c52698ca203e1801ba
```
- 只 `fastboot boot`（RAM 临时加载）；**绝不 `fastboot flash boot` / `fastboot flash` 任何分区**。出现 `Sending 'boot.img' ... OK` / `Booting OK` 后等待。
- 若 `fastboot boot` 失败：确认 `fastboot devices` 正常、镜像路径/哈希正确；可重试一次；仍失败则用 `fastboot reboot recovery` 回 TWRP，换 m7c8 再试（不重刷 userdata）。

**步骤 6：等待亮屏与桌面**
- m7bt 及以后（含 m7c3–m7c9）：**约 90–120 秒**出现 `SWEET FB: display on`；亮屏后再等解锁/桌面就绪（触控可用）。首次在 root30 上启动同样约此量级（root30+m7c3 的 display on 在 L2886）。
- 旧说法“10–15 分钟”**仅适用于 ≤ m7bs 的历史 shim**；若遇到，先检查是否 boot 了旧镜像（这并不代表 root 坏）。
- 判断内核是否活着：串口内核 ring 日志（`SWEET FB: display on`/后续日志增长）；**COM probe 失败 ≠ 内核死**（CDC-ACM 首次打开 `SetCommState` 常报 err 31）；串口不是必需条件。
- 若 3 分钟仍无显示/日志无增长：长按电源 10–15 秒 → 进 TWRP → `fastboot reboot recovery` → boot 回退 shim；不要盲目重刷 root。

**步骤 7：验收**：按 §5.7 逐项执行并记录（至少 P0 项 + WiFi 扫描 + 2 分钟连续录音），记录最终生效 root/shim 哈希、serial 日志与时间。

### 5.3 日常只换内核（root 不变）

- iOS 下没有 adb：长按电源关机 → 电源+音量下进 TWRP → `adb reboot bootloader` → `fastboot devices` → `fastboot boot port\pdrm00\shim\m2-<new>.img`；或已在 fastboot 时直接 boot。
- **不用重刷 userdata**；新 shim 须是 m7c3+（推荐 m7c9/m7c8），不要 boot m7bt/≤m7bs（慢启动回归）。
- 等约 90–120 秒；若新 shim 异常：回 TWRP/fastboot → boot 上一版已知可用 shim（m7c8 → m7c7 → m7c3）；无需动 root。boot 失败不改变任何分区，重启即恢复默认启动链。

### 5.4 回退流程

1. **只回退 boot shim（最常见）**：长按电源 10–15 秒或按键进 TWRP → `adb reboot bootloader`（或 `fastboot reboot recovery` 后再 `adb reboot bootloader`）→ `fastboot boot port\pdrm00\shim\m2-m7c8.img`（md5 `ECF79696…`）→ 等 90–120 秒。无需刷写。
2. **回退 root**：进 TWRP → 重刷 `ios16-root29.img`（md5 `6768B01E13D04F995A700EB86B866593`）：
   ```powershell
   python tools\flash-resume.py D:\hackios-images\ios16-root29.img 0 logs\flash-root29.log
   adb shell "dd if=/dev/block/sda11 bs=1M count=16384 2>/dev/null | md5sum"  # 期望 6768b01e13d04f995a700eb86b866593
   adb reboot bootloader
   fastboot boot port\pdrm00\shim\m2-m7c8.img   # 或 m2-m7c7.img；root29 与 m7c3+ 同谱系
   ```
   回退后按 notes 记录确认 m7c8/m7c7 与 root29 的配对；若对 root29 用 m7c7 未见实测记录，优先用 m7c8 并现场做最小验收（启动/触控/录音）。**不要回退到 root25 或更早**（有 rectest，会打断录音）。
3. **回退到 Android/ColorOS**：不属于本流程。需要时用官方包（`D:\刷机\PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip`）+ 官方/9008 工具，另见 docs/02 路线 B；项目不把“回 Android”作为常规回退承诺；不要为了回 Android 手写 boot/system/super。
4. **9008 兜底**：见 §5.5；仅在 TWRP/fastboot 都不可用时，且先确认 firehose/EDL 工具与授权。
5. 回退后记录：`notes/next-session.md` 顶部、BUILD-INFO、最终 docs/08 的“最终配对/回退”均写清。

### 5.5 9008 救援（据实成稿；不要照抄旧稿的“已验证”）

1. **优先 TWRP**：关机后 电源+音量下（已验证）→ TWRP；在 TWRP 可 `adb reboot bootloader` → fastboot；或 `fastboot reboot recovery` 回 TWRP。长按电源 10–15 秒可恢复卡死设备。fastboot 下 `fastboot reboot recovery` 已于 12-21 验证。
2. **fastboot 可用**：`fastboot devices` 可见 → `fastboot reboot recovery` 或 `fastboot boot` 回退 shim，不需要 9008。
3. **9008（最后手段）**：
   - 触发：在 adb 可用时 `adb reboot edl`（历史记录称可进 9008，但本仓库无复测证据）；或按键/短接进入（按机型说明，自行确认）。本仓库未提供并验证 9008 进入/回读演练。
   - 所需（**仓库不附**）：Windows 9008 驱动、与 kona/OPPO PDRM00 匹配的 firehose（`prog_firehose_ddr*`）与 rawprogram 配置、OplusEdlTool/工具箱；`backup-pdrm00\bk\` 只有分区镜像，**不能**直接当 9008 恢复包。
   - 外部材料线索（12-30 只读核对）：`C:\Users\Elysia\Downloads\OplusEDLTool_release_v3.2026.025\OplusEdlTool.exe` 存在；`D:\刷机\高通工具箱`、`D:\刷机\欧加秒解资料包\...（865）\`（含 abl_unlock/ocdt_unlock 等）存在；旧记录所指 `Desktop\搞机\PDRM00domestic_11_C.17_...\extract\` 的 firehose 12-30 未在 Desktop 找到——**交付前由主代理核实路径/文件**。
   - **红线**：即使进 9008，也只为救援；本项目的 boot/system/super 一律不写；PMIC 默认只读（唯一例外见 §2 D2）。9008 操作风险高，须机主在场/同意。
4. 如主代理能在交付前完成一次只读 9008 握手/回读并留日志，可把证据补到 docs/09 并恢复“已验证”措辞；否则 docs/08 明确“9008 通道材料在位情况/未复测”。

### 5.6 绝对不要做的事（最终清单）

- **不 `fastboot flash` 任何分区**：`boot`、`system`、`super`、`vbmeta`、`vbmeta_system`、`vbmeta_vendor`、`recovery`、`dtbo`、`abl`、`xbl`、`tz`、`persist`、`modem`、`fsg` 等全部不写；`fastboot boot` 仅用于**临时**引导交付的 m2-*.img。
- **不 `fastboot boot` TWRP 镜像**（会失联；TWRP 已在 recovery 分区；用 `fastboot reboot recovery`）。
- 不手动 `dd`/`flash-resume.py` 写 `/dev/block/sda11` 以外的任何块设备；root 镜像只经 TWRP → `flash-resume.py` 写 userdata。
- 不覆盖/不 `fastboot flash recovery`；不覆盖 TWRP 自己写/改过的分区。
- **不在刷写/启动等待期间并行运行 round*.ps1、其它刷写脚本或串口采集**（COM 口会被重新枚举/抢占；脚本会互相干扰）。
- **PMIC 只读**；唯一例外 = 用户 12-29 21:12 授权写 GPIO6 `0x41`（仅该寄存器）；0184/0185 内核在 boot 时写 1 次（VIN）；其余 PMIC 只读；不得新增任何 PMIC 写，也不在文档/工具里暗示可以写。
- 不配旧 shim（≤m7bs / m7bt）给 root30；不交付 root25 及更早（rectest 注入）；不把 root27 overlay 混入。
- 不公开分发 root 镜像、boot shim/payload、`/fw` 固件、ColorOS 包、TWRP/分区备份、firehose、串口日志（含序列号/MAC/SSID 等）。
- 不改旧补丁上下文（补丁只追加）；不写 boot/system/super；保留 9008 救援链。

### 5.7 验收测试清单（成稿；替换 docs/08 §4）

通用方法：最终 root+shim 冷启动（`fastboot boot` 后计时），串口采 `logs\serial-final-*.txt`，记录 `SWEET FB: display on` 行号/时间。状态口径：✅ 已验证（有用户实测/日志）；⚠️ 部分验证/待定版复测；❌ 未实现/未验证（不承诺）。

| 项 | 状态（2026-12-30） | 证据（文件/行） | 验证方法（定版复测） |
|---|---|---|---|
| 启动 → 锁屏 → 解锁 → 桌面 | ✅ | root30+m7c3 首亮 `serial-root30.txt` L2886；m7c8 15:56:16 boot 用户操作；root3 冷补丁 | `fastboot boot m2-m7c9.img` 后计时；≤120 s 见桌面；滑动解锁、打开设置/VoiceMemos |
| 触控 / 解锁 | ✅ | root3 起冷补丁；root30 多轮用户操作（m7c7/m7c8） | 点按、滑动、拖拽；锁屏滑动解锁；多点? 至少单点/滑动 |
| 显示 / 亮度调节 | ✅ | 0142/0145；root3 冷补丁；root30 正常显示 | 设置→显示与亮度拖动滑块；观察屏幕亮度变化 |
| 扬声器音频（iOS 播放） | ✅ | 0149–0157；HakiosAudio HAL；`sweet_sound=4`；用户此前播放正常 | 播放音乐/视频/录音回放，听声；调音量 |
| 麦克风采集 + VoiceMemos 录音（≥2 min 连续） | ✅ root29 / ⚠️ root30 待定版复测 | 0158 内核；0159+0160+hal25；root29 用户 2min12s 未停（m30889）；root30 仅多 wifid plists，**尚无单独复测记录** | 打开 VoiceMemos 点录音，连续录 ≥2 分钟，点停止→保存→列表可见→回放；确认中途不停、不崩；看 `vmhook:`/serial |
| 电池百分比显示 | ✅ | 0140/0141；PM8150B fg-gen4 只读 | 状态栏/电池设置看百分比；与串口/日志读数合理 |
| 充电状态显示 | ✅ | 0162/0163 诊断；用户 m28762「有点延迟，电量也正常」 | 插充电器，等数秒-数十秒，看充电图标/百分比变化；不写 PMIC；**充电速度/快充不在此项承诺** |
| 音量键（上/下） | ✅ | m7c7 用户实测：音量上 4 次按压/松手干净；root29w17 无 still down；音量下 HID 0xea 成对（L4567–4582） | 按音量上/下，看音量 HUD 与串口 `SWEET KEYS`/HID 0x30/0xea；确认无卡键 |
| 电源键 / 息屏 / 亮屏 | ✅（息屏偶发失效历史问题未复现，持续观察） | m7c7 用户实测电源键、按压/息屏/亮屏成对；m7c8 正常 | 短按电源息屏，再按亮屏；长按出关机滑块（不实际关机也可） |
| 慢启动修复（约 90–120 s 亮屏） | ✅ | m7bt ADT `udid-version=2`；root28 L3007、root29 L2683、root30+m7c3 L2886 | 冷启动 `fastboot boot` 计时到 `SWEET FB: display on`；> 3 分钟异常时查是否旧 shim |
| WiFi 扫描 / 列表 | ✅ | m7c7 15:27：用户看到列表；原日志 `lx: THE SCAN HEARD 19 NETWORKS`（919 ms，12 open）；wifid `11 SCAN_RESULT` answered；root30 含 wifid launchd 使能 | 设置→Wi-Fi，看可用网络列表；串口/日志出现 SCAN_RESULT/AP 列表；m7c9 复测 |
| WiFi 连接（开放/带密码） | ❌ 未实现/未验证 | m7c8 15:56–16:05：开放网络 JOIN 被 lx 拒绝（L6194–6197，ENOTSUP，仅 WPA2-PSK）；带密码 JOIN 未被观察到发出（0186/0187 在查）；用户 m35306：输密码点加入即 unable to join | 分别试开放热点与 WPA2-PSK 热点；看 `wifid 20 (JOIN)`/`lx`/`sets 20` 日志；成功标准 = 关联并获取 IP（可 ping 网关/打开网页）；m7c9 0187 待测；不得写成已可用 |
| WiFi 热点/AP 模式 | ❌ 未实现/未验证 | 仅 station 实验；`wifi_station=1` | 不作为本次验收；不承诺 |
| 蓝牙 | ❌ 未实现（仅前瞻研究/计划，无驱动/无验证） | 未做；M11 研究（若有）仅为路线 | 不在本次验收；设置蓝牙不可用属预期 |
| 相机 | ❌ 未实现（无驱动/无验证） | 未做；M13 研究仅为路线 | 不在本次验收；打开相机无预览属预期 |
| GPU / 硬件加速 | ❌ 未实现（无驱动/无验证） | 未做；M12 研究仅为路线 | 不在本次验收；不要以 GPU 跑分为验收 |
| 传感器（旋转/自动亮度/指南针等） | ❌ 未实现（无驱动/无验证） | 未做；M14 研究仅为路线 | 不在本次验收；自动旋转/自动亮度不承诺 |
| 振动 / 触感反馈 | ❌ 未实现（无驱动/无验证） | 未做 | 不在本次验收；按键/来电无振动属预期 |
| 截图（电源+音量上） | ⚠️ 未验证 | 用户此前按的是 电源+音量下；该组合 HID 0x30/0xea 成对送达（L4567–4582 等）但不产生截图；iOS16 截图应为电源+音量上 | 按住 电源+音量上（短按），看是否缩略图/相册截图；记录结果，未验不要写 ✅ |
| 息屏偶发失效（历史） | ⚠️ 未复现/观察项 | root24–28 未复现；m7c7 电源/息屏/亮屏正常；root27 曾 5 按/3 off/3 on | 反复息屏/亮屏 10 次（建议遮住光感/等待超时也试一次）；记录 |
| 9008 救援 | ⚠️ 材料部分在位、当前未复测 | 见 §5.5；OplusEDLTool 在 Downloads；firehose 位置待核；notes 无演练记录 | 交付前由主代理核实材料/（经同意）一次只读握手；否则文档如实写“未验证” |

> 备注：① m7c9 是 0187 诊断内核，**不代表 WiFi 连接已修**；若 m7c9 仅日志/无回归，按“已验证（诊断版）”写，WiFi 连接仍标未实现；② 蓝牙/相机/GPU/传感器/振动若主代理有 12-30 新进展，以最新 notes 为准更新本表；③ 所有“✅”仅指表中证据范围，不外推。

---

## 6. 打包方案与脚本（伪代码；不实际改文件）

### 6.1 建议的交付目录/zip 结构

```
hackios-pdrm00-v1.0/                         # 公开源码+文档包（小；可 zip）
  README.md / README.en.md
  CHANGELOG.md                               # 12-16 解锁 → 12-30 定版摘要
  BUILD-INFO.txt                             # 版本/日期/最终配对/哈希/CI artifact/限制
  SHA256SUMS.txt
  MD5SUMS.txt
  docs/
    08-交付清单与刷机流程.md                  # 定稿 v1.0（中文）
    09-验收记录与测试证据.md（可选）
    en/QUICKSTART.md, en/STATUS.md
    archive/01..07-*.md                       # 标“阶段 0 历史归档，非现行”
  tools/                                     # 支持工具 + 构建/实验归档（tools/README.md 标明）
  licenses/
    LICENSE-APSL-2.0.txt
    LICENSE-MIT-HakiOS.txt
    LICENSE-BSD-2-Clause-Patent.txt
    THIRD-PARTY-NOTICES.md
  rescue/README-9008.md                      # 只说流程/材料位置，不含 firehose
  images/README.md                           # 说明私有镜像不随公开包分发；哈希见 BUILD-INFO

hackios-pdrm00-v1.0-private/                 # 私有交付（D 盘；不 zip 或大文件单独放）
  images/ios16-root30.img (16 GiB)            # 或放在 D:\hackios-images\ 并软链/说明
  boot/m2-m7c9.img, payload-m7c9.bin; boot/m2-m7c8.img, payload-m7c8.bin
  rollback/ios16-root29.img(参考), m2-m7c7.img
  rescue/backup-pdrm00/ (bk/*), docs/9008（含外部工具位置/核对结果；不含 firehose）
  logs/ (serial-root30*, round30.log, build-m7c9.log, 验收记录)  # 私有证据
```
- 16 GiB root 镜像**不要打进公开 zip**；私有包建议镜像独立放 `D:\hackios-images\`，`private\images\README` 指路径 + 哈希；若必须 zip，用 zip64 且留足 D 盘空间、校验 zip 后再解压验证（不推荐反复压 16 GiB）。
- 公开 zip 大小目标 < 50 MB（脚本+文档+补丁）；不含任何镜像、固件、备份、TWRP、firehose、日志、`.git`、`ref-*` 大二进制（license 文本可留，reference 源码是否公开需主代理定）。
- 中英：README 双语；docs/08 中文定稿 + `docs/en/QUICKSTART.md` 英文（可先 1 页：镜像/哈希/刷机/回退/验收/限制/许可）；避免英文承诺超过中文证据。

### 6.2 `package-release.ps1` 伪代码（建议写，但本次不落盘）

```powershell
param([string]$Root="C:\...\hackios-pdrm00", [string]$Images="D:\hackios-images",
      [string]$Out="D:\hackios-release\v1.0", [ValidateSet('root30','root31')][string]$FinalRoot='root30',
      [string]$FinalShim='m2-m7c9.img')
$ErrorActionPreference='Stop'
# 0) 定版常量（来自 BUILD-INFO / docs/08；必须与实测一致）
$manifest = @{
  root     = @{ file="${FinalRoot}.img"; md5='...'; sha256='...'; size=17179869184 }
  shim     = @{ file=$FinalShim; md5='...'; sha256='...'; size=99789248 }
  payload  = @{ file="payload-$(...).bin"; md5='...'; sha256='...' }
  rollback = @{ file='ios16-root29.img'; md5='6768...'; sha256='1ca422...' }
}
# 1) 读取前先校验源镜像（只读，不修改镜像；任何不符即中止）
foreach ($e in $manifest.Values) {
  $p = if ($e.file -like '*.img' -and $e.file -like 'ios16*') { Join-Path $Images $e.file } else { Join-Path $Root "port\pdrm00\shim\$($e.file)" }
  Assert ((Get-FileHash $p -Algorithm MD5).Hash.ToLower() -eq $e.md5)
  Assert ((Get-FileHash $p -Algorithm SHA256).Hash.ToLower() -eq $e.sha256)
  Assert ((Get-Item $p).Length -eq $e.size)
}
# 2) 干净性检查（只读挂载/已有清单）：root30 无 rectest*、无 com.hakios.rectest；TCC.db 存在；
#    libvmhook/VoiceMemos/XUN 补丁不缺失；记录检查结果到 build/cleanliness.txt
# 3) 准备 staging（显式 allowlist 复制，绝不 robocopy 整个 repo / D盘 / backup）
$stage = Join-Path $Out 'hackios-pdrm00-v1.0'
New-Item -ItemType Directory -Force $stage
Copy-Allowlist $Root $stage @('README.md','README.en.md','CHANGELOG.md','docs\08-*.md','docs\09-*.md','docs\en\*',
   'tools\flash-resume.py','tools\make-r3-image.py','tools\build-m7c*.ps1','tools\round29w*.ps1','tools\round30.ps1',
   'tools\gh-commit-files.ps1','tools\wsl\*','ref-tools\sweet-log-pull.sh','ref-tools\sweet-log.py',
   'licenses\*','rescue\README-9008.md','images\README.md')
# 4) 写 BUILD-INFO.txt（版本、日期、最终配对、boot-args、补丁上界/ci artifact、限制、PMIC 例外、许可摘要）
# 5) 生成校验清单：按文件名排序；SHA256SUMS 用 "hash *relative/path"（sha256sum -c 兼容）；
#    MD5SUMS 同理；清单本身不进清单；记录清单自身 SHA256 到 BUILD-INFO（可选）
# 6) zip 公开包：Compress-Archive -Path $stage -DestinationPath "$Out\hackios-pdrm00-v1.0.zip"；
#    解压到临时目录重算 SHA256SUMS 并验证
# 7) 私有包：仅复制镜像/shim/payload/备份/日志到 private（或只写清单+BUID-INFO 指向 D:\hackios-images）；
#    对每个大文件重算 md5/sha256 并与 manifest 比对（复制后二次校验）
# 8) 输出接受记录：每个文件的 expected/actual；缺任何文件则失败退出（非 0）
```
兼容提示：`sha256sum -c SHA256SUMS.txt`（WSL）与 `Get-FileHash` 二选一验证；`MD5SUMS.txt` 用 `md5sum -c` 同步验证；路径用相对路径、LF 换行（WSL 友好）；文件名不含中文以避免 Windows/WSL 编码问题（中文文档可保留中文名，但校验清单用 UTF-8 无 BOM 或 ASCII 文件名更稳）。

### 6.3 定版门禁清单（替换 docs/08 §5）

- [ ] 最终配对已定：`root30 + m7c9`（m7c9 smoke 通过）**或** `root30 + m7c8`；记录选择理由；m7c9 若未过在 docs/08 标“诊断版/未作为最终”。
- [ ] root30 上 **VoiceMemos 连续录音 ≥2 min** 已复测通过（或如实标未复测并说明 root29 证据）；root31 若做，全套回归通过。
- [ ] 最终 root/shim/payload 的 MD5 + SHA-256 与 §3.3 核对；`SHA256SUMS.txt`/`MD5SUMS.txt`/`BUILD-INFO.txt` 已生成；设备侧 md5 与文件 md5 一致。
- [ ] 冷启动 → 锁屏 → 解锁 → 桌面 → 触控 → 播放 → 录音 → 音量键 → 电源/息屏 → 亮度 → 电池/充电显示 → WiFi 扫描 全部记录；未实现项（WiFi 连接、蓝牙、相机、GPU、传感器、振动、截图）如实标注，不写 ✅。
- [ ] `root30`（或 root31）干净性：无 `/usr/bin/rectest*`、无 `com.hakios.rectest.plist`、launchd DB 无 rectest；TCC.db、libvmhook、VoiceMemos、wifid plists、/fw 在位；测试录音/旧 dylib 处置已知；无意外 `mobilegestalt` overlay。
- [ ] boot shim 与 root 配对、boot-args、构建记录（CI run/artifact/k64 等）写入 BUILD-INFO 与 docs/08；≥m7c3 约束与 PMIC GPIO6 例外写明。
- [ ] docs/08 已按 §2 全部改毕；README 更新；docs/01–07、M10、STATUS 标明历史/部分过时；notes 顶部更新；logs 不入公开包。
- [ ] 9008 救援章节据实：firehose 位置核实/写明未复测；未声称“已验证”；OplusEdlTool 等外部材料仅写路径线索；backup-pdrm00 私有。
- [ ] 许可/合规：`THIRD-PARTY-NOTICES.md` + licenses 已生成；公开包不含 root 镜像/固件/备份/firehose/logs；README 明确“iOS/固件/设备数据不随公开包分发，镜像仅自用/私有”。
- [ ] 打包脚本/清单验证：解压公开 zip 重算校验通过；私有镜像复制后哈希一致；公开包大小/内容审计（无日志、无大文件、无隐私）。
- [ ] 回退流程已验证/写明：root29 md5+路径、m7c8/m7c7 回退 shim、TWRP 进法；回退不依赖 9008。
- [ ] 记录未决项与限制（WiFi join、BT、相机、GPU、传感器、振动、9008 未复测）到 README/docs。

### 6.4 公开/私有分发与合规提示

**不要随包公开分发**：`ios16-root*.img`（含 Apple iOS 16.7 系统文件、TCC.db、用户容器数据、VoiceMemos 补丁、ColorOS ADSP 固件 `/fw`）；`m2-*.img`/`payload-*.bin`（含 Apple XNU 衍生物 + HakiOS 组件；APSL 2.0 等许可/署名要求，是否可公开分发需主代理按 HakiOS/Apple 条款评估；保守做法：与 root 一起私有）；`backup-pdrm00`（原厂分区/TWRP）；`D:\刷机` ColorOS 包；firehose/EDL 工具；`logs\serial-*`（含设备序列号 7a9ba189、WiFi MAC 00:03:7f:12:bb:9a、SSID、可能 Apple 账号痕迹）；TWRP recovery 镜像；官方包解出的固件。

**可公开的**：自写工具/脚本（按项目许可）、补丁（需按 XNU/HakiOS 的 APSL 等要求署名/附带许可）、文档、验收记录（脱敏后）、构建说明。**给第三方 root 镜像前**：需清理用户数据（录音、WiFi 偏好、TCC.db 中的授权记录、容器、日志），并重新验证——默认只自用/私有交付。

**固件来源**：`/fw`（ADSP 等）来自 `D:\刷机\PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip`（ColorOS 13 全量包）；不随公开包分发固件；README 写明“设备固件为 OPPO/ColorOS 专有，仅本机自用；获取方式：用户自有 ColorOS 包或本机提取”。参考 UniXNU-apollo NOTICE 的原则：“Not in this repository: any file of iOS, and the phone's firmware”。本项目当前仓库根没有 LICENSE/NOTICE——建议主代理补自写部分的 LICENSE（若不决定，可先只写 THIRD-PARTY-NOTICES 并声明“自写脚本/文档版权归项目作者，未另附许可”），不要误把 ref-apollo 的 LICENSE 当成本项目许可。

### 6.5 `THIRD-PARTY-NOTICES.md` 草案（可直接落地）

```markdown
# 第三方声明 / Third-Party Notices
本项目包含/参考以下第三方组件；许可证全文见 licenses/。
1. HakiOS (hackios-xnu-kernel) — https://github.com/oosexgang/hackios-xnu-kernel
   - XNU 补丁（本仓库 github/pdrm00-ios16/xnu/patches/*）：来自/衍生自 Apple XNU 与 HakiOS 驱动；APSL 2.0（见 licenses/LICENSE-APSL-2.0.txt）。
   - package/（除 prelink）与 scripts、iBoot 相关工具等：MIT License, Copyright (c) 2025-2026 the HakiOS authors；Bluetooth 输入源自 aTechGeekDev/ios-apollo（MIT，Leo Malik、dipa-studio，经作者许可）。
2. UniXNU-apollo（research/ref-apollo/UniXNU-apollo-main）— BSD-2-Clause-Patent（Pistachio-Project contributors, 2026）：
   - 自有文件（board.toml、porting.toml、dts/、configs/、os-profiles/、scripts/install-os-profile.sh、package/prelink/、documentation 等）：BSD-2-Clause-Patent。
   - scripts/package.sh 与 .github/workflows/：来自 UniXNU，BSD-2-Clause-Patent。
   - patches/xnu 0001–0002 来自 HakiOS（APSL 2.0）。
3. Apple XNU / iOS 相关：仅作互操作与研究；不包含、不再分发任何 Apple iOS 专有文件；本交付的 root 镜像为私有自用、不随公开包分发。
4. 固件（/fw，如 adsp.mdt/b00..b18）：取自本机/用户自有 ColorOS 13 全量包（PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip），版权归 OPPO/高通等原权利人；仅本机自用；不随公开包分发，不再单独分发。
5. 参考但不含代码：UniXNU / HakiOS-apollo / sweet 等（仅在 notes 引用；如实际复制代码/补丁，请在此逐项补充来源与许可）。
6. 本仓库自写脚本/文档：© 2026 项目作者；未附单独许可时保留所有权利（主代理确认后补 LICENSE）。
```
（最终以 `research/ref-apollo/UniXNU-apollo-main/NOTICE` 与 `LICENSE`/`LICENSE.MIT`/`LICENSE.APSL` 逐字为准；本次只读了 NOTICE 与各 LICENSE 头。）

### 6.6 英文文档计划（最小集）

- `README.en.md`：项目一句话、当前状态（iOS 16 到桌面；已可用清单/未实现清单）、最终镜像名与哈希、刷机 6 步、回退、已知限制、许可证/不分发说明。
- `docs/en/QUICKSTART.md`：与 docs/08 §5.2/5.4 对应（TWRP→flash-resume→md5→fastboot boot→等待 90–120 s；禁止事项；回退 root29/m7c8；不要写 flash 分区）。
- `docs/en/STATUS.md`：验收表英文版（同 §5.7 状态，未实现项明确）。
- 其余 docs/01–07 不翻译；在中文 README 标注 archive/历史。确保中英文哈希/版本号/命令一致。

---

## 7. 主代理收尾 TODO（按优先级）

**P0（定版/交付前必须）**
1. **定最终组合**：看用户是否还有一次 TWRP 窗口；有 → 跑 `round29w19` 或手动 boot `m2-m7c9.img`（root30 盘）→ smoke（启动、触屏、声音、录音≥2min、音量上/下、电源/息屏、WiFi 扫描；WiFi join 只记录不要求成功）；过 → final=root30+m7c9；不过或没窗口 → final=root30+m7c8，m7c9 标“待测/可选诊断版”。
2. **复测 root30 录音 ≥2 min**（P0 门禁）：即使沿用 m7c8，也建议在最终配对下重测一次 VoiceMemos（root29 已 2min12s；root30 仅多 wifid plist，但需实据）；若时间不够，docs 如实写“root29 实测、root30 待复测”。
3. **核实 9008 救援证据/补证或改口**：定位 firehose/rawprogram/OplusEdlTool 实际路径（Desktop 搞机、Downloads、D:\刷机）；能（经同意）做只读握手/回读就留日志；否则 docs/08 按 §5.5 据实写，删“已验证/演练过/checklist”。交付前确认 `backup-pdrm00\bk` 完整。
4. **按 §2 重写 docs/08 定稿**；更新 README（去掉阶段 0 断言）；更新 notes/next-session 顶部与 STATUS；把 01–07、M10、M9 等标历史/部分被取代。把 §5.2/§5.4/§5.6/§5.7 成稿直接落入 docs/08。
5. **锁定并复核哈希/配对**：按 §3.3 实际重算 root30、m7c9/m7c8（含 payload）、root29；生成 `BUILD-INFO.txt`、`SHA256SUMS.txt`、`MD5SUMS.txt`；写入 docs/08 与 notes 顶部；确认 m7c9 若被替换为新构建，哈希/CI 信息同步更新（`round29w19.ps1` 的最终 md5 不要写错）。
6. **root30 干净性核对**：按 §4.5 用 qemu 只读查 `/usr/bin/rectest*`、`com.hakios.rectest.plist`、launchd DB、TCC.db、libvmhook 位置/旧副本、Recordings、tmp、mobilegestalt overlay；把结果写进 notes/M15 或 BUILD-INFO。若仅“有旧测试录音/旧 dylib”且主代理认为需要清理 → 按 §4.4 做 root31（只清测试残留，不删 TCC.db/vmhook），但把额外 TWRP/回归算进时间预算；否则保留 root30 并在文档提示。

**P1（交付包/文档）**
7. 编写 `package-release.ps1`/实际打包：公开 zip（文档+工具+补丁+licenses；不含镜像/固件/备份/日志）与私有交付目录；生成并解压复核校验清单；确认 C/D 盘空间、16 GiB 镜像复制/哈希耗时（约数分钟）。
8. 写 `THIRD-PARTY-NOTICES.md` + `licenses/`；补项目 LICENSE（主代理决定）；README/英文 quickstart/STATUS（§6.5/6.6）。
9. 清理/脱敏：旧测试录音、tmp、日志隐私（序列号/MAC/SSID）；确认公开包无 `.git`、`*.log`、`backup-pdrm00`、ColorOS 包、firehose、TWRP；notes 若公开也先审隐私/内部路径。
10. 更新 docs/02 备份说明（18 项、无 firehose）；docs/05/其他旧数字若仍被引用，统一改为“见 docs/08 定稿/notes 顶部”；给出“round*/round29w*/round30 仅历史归档”的醒目标记。
11. 整理验收证据：最终 serial 日志行号（display on、keys、wifid SCAN_RESULT/JOIN、vmhook）、时间、用户原话（m30889 等）写进 docs/09 或 docs/08 备注；保存到私有 logs。
12. 记录回退演练/路径：root29 重刷命令、m7c8/m7c7 回退 shim、TWRP 进法；确认文档与实测一致。

**P2（可选/加分）**
13. m7c9 0187 诊断结果回填 M10（JOIN 是否发出、EINVAL 原因）；若时间够继续 WiFi join 修复——但不要把未完成项塞进交付承诺。
14. 可选给 root31 加“用户数据清理版”供第三方/复用；可选静默 boot shim（去掉 `sweetusb=3`）并重测；可选英文全文/截图/GIF。
15. 给最终镜像/zip 计算文件级校验和（SHA256SUMS 的 sha256）并写入交付说明；保留 `logs/build-m7c9.log`/artifact 归档到私有证据包。

---

## 8. 风险清单与缓解

| 风险 | 说明/触发 | 缓解/决策 |
|---|---|---|
| **boot/root 配套错配** | root30 需 m7c3+（ADT 修复/WiFi/按键/音频后续改动在 shim payload）；boot m7bt/≤m7bs 会 10–15 分钟慢启动且缺后续支持；旧 `round30.ps1` 内嵌 m7c3，别当交付脚本 | 只用 §3.4 配对矩阵；docs/08/BUILD-INFO 写死；boot 前核对 shim md5；回退 shim 不改 root |
| **m7c9 未上机** | 0187 诊断刚构建 16:54；未 smoke；若 0187 引入回归（虽只加日志）会翻车 | 先 smoke；不过立即回退 m7c8；不要把“WiFi 连接”写成已修 |
| **root30 录音未单独复测** | root29 已 2min12s，但 root30 只在 m7c3–m7c8 上做其他测试；TCC.db/vmhook 依赖 | P0 在最终配对下录 ≥2min；失败 → 回退 root29；文档不虚报 |
| **root31 清理误删功能件** | 删 TCC.db → 录音权限弹窗/失败；删 libvmhook/VoiceMemos 补丁 → -17508/-17507 回归；新旧 dylib 路径混淆 | 默认不做 root31；要做只清 Recordings/tmp/旧 dylib，保留 TCC.db/vmhook/plist/fw；做一次 TWRP+全套回归；失败回滚 root30 |
| **root30 内含测试残留/隐私** | 旧录音、tmp、WiFi 偏好、容器、TCC.db 等；镜像 16 GiB 私有 | 私有交付；公开包不含镜像；若给第三方先清理+重测；文档提示清除旧录音 |
| **9008 救援链被高估** | firehose 位置未核实；notes 无演练；backup 无 firehose；`Desktop\搞机\...` 路径没找到；TWRP/fastboot 仍可用 | 交付前核实 OplusEdlTool/欧加秒解/高通工具箱与 firehose；据实改 docs/08；不以 9008 作常规回退；保留 backup；勿动 boot/system/super |
| **刷写/操作风险** | `flash-resume.py` 只写 sda11；中断可续；但并行脚本/采集、手动 dd 其他块、fastboot flash 会变砖 | 按 §5.2/5.6；仅 TWRP+flash-resume+fastboot boot；scripts 不并行；校验 md5 通过才 boot；TWRP 不覆盖 |
| **旧文档/README/notes 误导** | docs/01–07（阶段 0）、README（无可刷镜像）、docs/08 草案、M10（WiFi 未开始）、STATUS（12-19）、round 脚本旧哈希 | 按 §2 改 docs/08 + README；旧文档加“历史/归档”横幅；round 脚本标“实验归档”；以 notes 顶部/docs/08 为唯一现行口径 |
| **PMIC 红线** | 0184/0185 每 boot 写 GPIO6 `0x41`（仅该寄存器）；若文档继续写“只读”与代码不符，或后人扩展写 PMIC | 文档如实披露用户授权例外与范围（仅 0x41、仅 VIN、每启动 1 次）；代码不再扩写；验收不写 PMIC；后续协作者遵守红线 |
| **按键/截图误解** | 用户曾按 电源+音量下当截图（实际 HID 送达但不截图）；iOS16 截图是 电源+音量上未验证；TWRP 键为 电源+音量下 | docs/08 写清两组组合；验收将截图标未验证；TWRP 进法保持“电源+音量下” |
| **许可/再分发** | 公开 root/固件/Apple 衍生 shim 有版权/APSL 风险；当前仓库无根 LICENSE/NOTICE；ref-apollo 许可是参考仓库的 | 公开包只脚本/文档/补丁；root/shim/fw/backup 私有；补 THIRD-PARTY-NOTICES 与 licenses；按 HakiOS/UniXNU-apollo 条款署名；不宣称拥有 iOS/固件 |
| **时间/用户窗口** | 12-30 傍晚；用户可能离开；TWRP 窗口不确定；m7c9/root31 都要用户配合 | 以“root30+m7c8 已实测”为可交付保底；m7c9 smoke 与 root31 都是可选升级；先把文档/哈希/公开包做好，不把交付绑在未测项上 |
| **哈希/时间误差** | 16:55 后 notes/镜像可能变化；日志时间反复（round29w* 命名易与 root29 混淆）；mtime 与构建时间不一致 | 打包前重算/重读最新 notes；以实际 `Get-FileHash` 与最终文件为准；BUILD-INFO 记实际时间与 artifact；round 名只是实验编号，不是 root 镜像号 |
| **空间/文件系统** | C: 空间有限；16 GiB root 镜像在 D:；zip 16 GiB 很慢；长路径/中文 | 大文件一律 D:；公开包不含镜像；私有交付复制后校验；zip 只打小文件；校验清单用相对路径+ASCII 文件名 |
| **TWRP 恢复镜像/备份误用** | `backup-pdrm00` 含 recovery-current-TWRP.img；误刷 `fastboot flash recovery` 或 boot TWRP 导致失联 | 文档禁止 fastboot flash/boot TWRP；`fastboot reboot recovery`；备份仅私有；勿覆盖 recovery 分区 |
| **WiFi/未实现项过度承诺** | 扫描成功≠可连接；0187 只是诊断；BT/相机/GPU/传感器/振动无驱动 | 验收表严格区分 ✅/⚠️/❌；README 明确“本次不包含”；不把研究计划写成路线图承诺 |
| **测试日志/隐私** | serial 日志含序列号/MAC/SSID；backup 含设备唯一数据 | 日志/备份私有；公开 zip 审计；notes 公开前脱敏 |

---

## 9. 未决问题（需主代理/机主/实机确认）

1. **m7c9 是否上机并通过 smoke？** 若用户无窗口，最终改 m7c8；`round29w19` 是否已执行/是否有新镜像文件？最新 notes 顶部是否更新？
2. **root30 是否确实含 TCC.db/无 rectest/旧录音/dylib 残留/mobilegestalt？** 需 §4.5 只读挂载确认（本报告基于脚本与谱系推断）。
3. **root30 上 VoiceMemos 连续 ≥2min 是否通过？** root29 有用户 2min12s 实据；root30 缺单独记录。
4. **是否做 root31？** 若仅为“干净”，建议不；若有测试录音必须清理/旧 dylib 残留，做且需一次 TWRP+回归（见 §4.4）。
5. **9008 材料位置与可用性**：`Desktop\搞机\...` 的 firehose 现在在哪？是否在 OplusEDLTool/欧加秒解/高通工具箱内？能否（经同意）做只读握手留证？若不能，docs/08 按 §5.5 如实降级。
6. **回退 root29 的推荐 shim**：root29 与 m7c8/m7c7 是否已直接实测配对？无记录时优先现场用 m7c8 验证（至少启动/触控/录音）；否则按历史 m7c3/m7c4 记录。
7. **公开范围与许可**：公开源码包是否包含 `research/ref-apollo` 全文/补丁？自写部分 LICENSE 怎么定？`m2-*.img`/payload 是否公开（保守=否，私有）？英文文档做到 QUICKSTART/STATUS 是否够？
8. **验收表最终状态更新**：蓝牙/相机/GPU/传感器/振动/截图/息屏是否有 12-30 新进展（其他子代理结果）？当前均为❌/⚠️；若主代理有新证据，按最新 notes 更新。
9. **PMIC 授权措辞**：用户 12-29 21:12 授权的原话/范围是否只限 GPIO6 `0x41`？文档需与主代理所持授权一致。
10. **TCC.db 是否要在公开描述里出现**：内部 docs/notes 可写；公开 README 是否提“预置 TCC.db 授权”可能引起敏感/合规讨论——建议公开 README 只写“VoiceMemos 录音已适配”，细节留私有 notes/docs。

---

## 10. 证据索引（本报告事实对应）

- docs/08 全文：`docs/08-交付清单与刷机流程.md`（108 行，17:06 重读）；偏差见 §2。
- notes 顶部 75 行（16:55 快照）：m7c9 构建（L2–6）、m7c8 JOIN（L16–18）、m7c7 实测（L27–32）、m7c7 启动/keys（L33–37）、root30/wifid/授权/PMIC（L40–49）、子代理任务（后段）。
- 构建/刷写脚本与日志：`tools/wsl/putroot30-vm.sh`、`hfsvm-putroot30.sh`、`putroot29-vm.sh`、`hfsvm-putroot29.sh`、`hfsvm-putroot25.sh`、`patch_vm.py`；`logs/round30.log`（16:51:29 DONE、16:52:57 md5、16:53:05 boot m7c3）；`logs/build-m7c9.log`；`tools/build-m7c9.ps1`；`logs/serial-root30.txt`（L719 boot-args、L2886 display on）；`logs/serial-root29w17.txt`/`root29w18.txt`（按键/WiFi/join 诊断）；`notes/next-session.md` L274–275（2min12s）、L353–356（root29 去注入）、L448–449（hal25 md5/构建）、L596/L603（libvmhook /usr/lib 加载）。
- 哈希：17:00–17:04 `Get-FileHash` 实算（§3.3）；已与 round30.log 设备侧 md5 互证 root30。
- 许可：`research/ref-apollo/UniXNU-apollo-main/NOTICE`、`LICENSE`、`LICENSE.MIT`、`LICENSE.APSL`；仓库根无 LICENSE/NOTICE（17:05 核对）。
- 固件：`notes/M10-firmware-source.md`、`D:\刷机\PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip`。
- 备份/EDL：`backup-pdrm00/bk`（18 项）；`docs/02-解锁与备份.md` 路线 B；`notes/M3-status.md` 红线；`C:\Users\Elysia\Downloads\OplusEDLTool_release_v3.2026.025\OplusEdlTool.exe`；`D:\刷机\高通工具箱`、`D:\刷机\欧加秒解资料包`。

> 本文件仅为前瞻研究/可执行方案；未执行任何刷机/构建/提交。所有建议中的“实测”均指 notes/logs 已有证据或主代理后续复测；定稿前请以最新 notes/logs 复核。
