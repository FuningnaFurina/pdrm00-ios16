# M12 GPU G1（0194）交接摘要 — 2026-12-30

> 详细版：`.tmp/gpu-g1-impl/README.md`；固件：`research/gpu-fw/pdrm00/README.md`。
> 本子代理未 commit/push/触发 CI、未改 `w3/xnu` 或 `xnu/patches`、未 build/boot 真机。

## 1. 补丁（最终版，待 lead 合入）

- 路径：`.tmp/gpu-g1-impl/0194-sweet-gpu-g1.patch`
- **24,840 B / 668 行 / sha256 `3ef5d15fb757c103baaf985ad6c5db29d579d9740decded9346f4ac967cc048d`**
- 3 files, +633/−0：**新** `bsd/dev/sweet_adreno.c`（628 行，mode 100644，sha256
  `befadcfc...`，body 与 `src/sweet_adreno.c` 逐字节一致）、`bsd/conf/files` +1
  （`sweet_bt.c` 后加 `sweet_adreno.c`）、`bsd/dev/sweet_ufs.c` +4（extern + 2 行注释 +
  `sweet_adreno_init();`）。
- 内容 = ios-umi 0160+0161 合并（G1 步骤 1–6，`sweetgpu=3..6`；无 C++/IOKit/固件/ADT/
  ZAP/SMMU/CP）；板级谓词改为本地 `sweet_board_is_pdrm00()`（扫 root compatible
  `oppo,pdrm00`）；`#else` 空桩保留。默认 `sa_steps=0`，无 boot-arg 完全惰性。
- 锚点：extern 放在 `extern void sweet_audio_init(void);` 后（避开 0192 的
  wifi/bt/haptic/空行/REG_CAP 上下文）；调用放在 `sweet_bt_init();` 后、H1 注释前。
  **不与 0192 冲突、不依赖 0195**（`sweet_bt_init` 来自 0189；0195/0196 不碰
  `sweet_ufs.c`/`bsd/conf/files`；0193 G0 只碰 `SweetFramebuffer.cpp`）。
- 建议：直接作为 `xnu/patches/0194-sweet-gpu-g1.patch` 合入；0195 无需后移/重排。
  当前 `xnu/patches` 已有 0192、0193（G0，sha256 `7fa8a321...`，与测试用 draft 一致）、
  0195、0196。

## 2. 验证结果

WSL 自 23:31 全局挂起，最终补丁在 Windows 侧用 VS Git 2.50.1 对**重建 baseline**
（旧补丁 index blob `88a8590`/`93e6b57` 精确匹配）验证；`scripts/win_rebuild_g1.py`
可复现，日志 `logs/win-rebuild.log`。

- `git apply --check` **PASS**：0191-only+0194；0192+0194（offset +1）；0192+G0+0194；
  0194-first→0192（offset +1/+4）；0194-first→0193；**全量升序
  0192→0193→0194→0195→0196 全 PASS**。
- 旧 0194（24,234 B，sha256 `c8c0d2d8...`）基线重建用，已归档 `logs/0194-before-reanchor.patch`；
  旧版 haptic 旁锚点会与 0192 冲突，已废弃。
- **未验证**：GNU `patch -p1 --dry-run` 在真实 0191+0192+G0 树（WSL 挂起）；重锚后
  clang；完整内核编译/链接（CI）。WSL 恢复后先复跑 `patch --dry-run` / clang。
- 静态检查（**重锚前**，WSL clang 18.1.3 `-fsyntax-only`，定义
  `ARM64_BOARD_CONFIG_SWEET` 等，`-Wno-everything`）：rc=0，负对照 rc=1；警告轮
  `-Wno-unused-function` 退出 0、0 字节输出（`logs/syntax_check.log`）。重锚未改
  `sweet_adreno.c` 函数体；`sweet_ufs.c` 改动/完整链接待 CI。

## 3. 固件（`research/gpu-fw/pdrm00/`，已落盘）

7 文件 **102,396 B** + `SHA256SUMS` + `README.md`；与源目录 `research/fw-pdrm00/gpu/`
逐文件字节一致。来源：TWRP 从手机 `/vendor/firmware/a650_*` 拉取
（`tools/pull-fw-twrp.ps1`；`research/fw-pdrm00/pull-log.txt`），**非** ColorOS zip。

| 文件 | B | SHA-256 |
|---|---:|---|
| `a650_gmu.bin` | 41,548 | `df79fa8482fcc7587bb239b9c9e2b24bce4729893b990fe3f82b30da8175b01c` |
| `a650_sqe.fw` | 31,488 | `2a6a0a8390434de2f27df2ec9d6fa7a30a31b32aa4e799aa75c809167c228a3f` |
| `a650_zap.b00` | 148 | `ec9b9d5a67456384809624b14a00d15d36297e5f2e75728504cd872bc95e0947` |
| `a650_zap.b01` | 6,712 | `88bad65906fa3d0abdd4b1ec69b60cf0233543ecd98ddc1a9197dd7c1236502c` |
| `a650_zap.b02` | 1,676 | `a415e5452fa8f597670a6e51010e97bfabca7d20fbce8044caed64d9d5873113` |
| `a650_zap.elf` | 13,964 | `c2792e4ff1b6b1cc6250980dd2505f51e07dc44f5c50fe132ebb1c1bf756cd9d` |
| `a650_zap.mdt` | 6,860 | `839cf41d5c5d3380bbf8bfc965fc8bd06ddf353e3745588ac4a91955f591b2e9` |

**重要不一致**：任务/早期计划写的 `a650_zap.mbn`（sha256 `a282a43d...`）与
`a650_gmu.bin.1..4` 在本机/参考树**不存在**；实际 7 文件即上表（`zap.mdt/.b00/.b01/
.b02/.elf` + 单 `gmu.bin`），合计同样是 102,396 B，M12 §3.1 已按实际记录。`a282a43d...`
无法对应磁盘文件；mkadt 草稿/未来 `sa_firmware()` 用实际文件名。G1 不读固件，G2c/G3
读 4 个：`a650_zap.mdt`、`a650_gmu.bin`、`a650_sqe.fw`、`a650_zap.b02`。

## 4. mkadt.py 修改（草稿，未改 repo 文件）

- `.tmp/gpu-g1-impl/mkadt-gpufw.patch`：3,502 B，sha256
  `e9f8c4bbc89f1985145dbb640c585da0dac1e83e2408d979de7d4b269600420b`；对应
  `mkadt-draft/mkadt.py` 15,270 B（sha256 `5184e007...`）。仓库 `ref-tools/mkadt.py`
  未动（sha256 `a3acd7b1...`）；补丁对其 `git apply --check` rc=0、`py_compile` OK。
- 改动：仅 `pdrm00`：查 `research/gpu-fw/pdrm00`（主）/`research/fw-pdrm00/gpu`
  （备）；目录缺 → warning 不生成节点仍成功；文件集合必须恰为 7 个、总字节
  102,396，否则 fatal；在根末尾追加 `/sweet-gpufw`（`ph()` + 7 个“文件名=原始字节”
  属性，无 NUL）。其它节点/属性/compatible 不变。
- 测试：baseline **16,576 B** → 带固件 **119,320 B**（+102,744 B；固件 102,396 +
  节点开销）；`verify_adt.py` **VERIFY OK**（root children 11→12、节点在末尾、原有
  子树形状不变、7 属性逐字节==磁盘、round-trip OK）；缺目录 warning+仍生成；
  不完整目录 exit=1。**WSL 挂起后 Windows 复跑**同样 119,320 B、VERIFY OK。
  ADT 每次 hash 不同（`mkadt.py:64` `os.urandom(64)` random-seed；WSL 产物
  `7b0e58d1...`，Win 产物 `8b4779e4...`），属正常；大小/结构固定。
- 未合入、未重生成 repo 的 `port/pdrm00/adt/pdrm00.adt`/payload。**G1 不需要 ADT/
  固件**；G2c 前合入补丁、重生成 ADT+payload，并先做一次无 `sweetgpu` 的启动确认。
  带 `/sweet-gpufw` 的 ADT 为 119,320 B（≈116.5 KiB），loader 无固定上限，镜像会变大。

## 5. boot-args / 预期日志 / smoke 计划（未执行）

只 `fastboot boot` RAM 镜像（TWRP → fastboot），不写分区，保留 9008；每轮日志存
`logs/`。先 `=3` 只读，通过后再写步骤；一轮只改一个变量：

- 未传 `sweetgpu` 或 `=0`：不应有任何 `SWEET GPU` 行；启动同 m7c11（G0 可配
  `sweetaccel=0` 负对照）。
- `sweetgpu=3`：1→3 只读（GCC 时钟/cmd-db、fuse、GPUCC）。判据：
  `steps 1 to 3 (of 6 written)`；`gpu_cfg_ahb` bit31=1；`speed bin 0`；读到
  `gfx.lvl`/`cx.lvl`/`mx.lvl` levels；GPUCC 读值；`done`；无复位。
- `sweetgpu=4`：CX 上电（写 `cx_gdscr` 1 次 + undo）。判据：`about to write ...
  (was ...)`、`CX is on`、`putting back`/`put back`、`done`；无复位。
- `sweetgpu=5`：GPLL0 投票 + GPUCC 时钟（+undo）。判据：三段 `step 5` announce、无
  `stays off`/`does not take its new source`、undo+`done`、无复位。
- `sweetgpu=6`：GMU 只读 + always-on counter。判据：**`always-on counter COUNTS`**
  （非 `stands still`）、`done`、无复位。默认 `sweetgpupause=2200`，线程延迟 5 s；
  **不要传 `sweetgpu=23`**（G1 只实现 6 步；`sweetgpu=23` 会被 clamp 到 6，掩盖未实现项）。
- 任一 `ended the sequence`、`stays off`、`does not take`、`stands still`、
  `gpu_cfg_ahb is off`、`CX does not come on`、`the switch is under hardware
  control`、复位/黑屏 → 停，保留日志；回退去掉 `sweetgpu`（同内核安全态）或
  `m2-m7c11.img`。`done` 单独出现不算通过。判读：
  `grep -E "SWEET GPU|SWEET FB" serial-*.txt` 并 grep 上述失败 token。
- 记录本机事实：speed bin、`gfx.lvl/cx.lvl/mx.lvl` levels、`gpu_cfg_ahb`、GPUCC
  读值、`gmu_clk_src`、always-on ticks。
- 流程：WSL 恢复→复验补丁→合入 0194→CI（确认 `nm kernel.development.sweet | grep
  sweet_adreno` 有 `sweet_adreno_init`）→`sweetgpu=0` 负对照→`=3`→`=4`→`=5`→`=6`。

## 6. 主要风险 / 后续（不在 G1 实施）

1. 未真机/未完整编译；地址、fuse、时钟偏移、RPMh levels 为静态移植预期，`=3`
   若 `gpu_cfg_ahb` bit31≠1 应停，不硬写。
2. 步骤 4/5 有写操作（错误时钟可能复位/挂机）；已逐步 announce、默认 2200 ms
   停顿、写入记录后 `sa_undo_all()` 逆序恢复；先读后写、逐步推进。
3. **G3（0166）红线**：donor 硬编码 `ZAP_MEMORY=0x8681a000`，PDRM00 应改
   `0x8e21a000ull`（`pil_gpu_region@8e21a000`，size 0x2000）；**改址前不要运行
   `sweetgpu>=19`**。G1/G2 不碰。
4. G2c 前置：GMU SMMU 用 5/0x400，core 用 0/0x401；sqe 版本 <0x095 需确认；905 MHz
   档（bin0，G3+）donor 未验证，不得直接复制；G1 不涉及。
5. WSL 挂起未复验最终补丁的 GNU patch 与重锚后 clang；恢复后先复跑再 CI。
6. 固件命名/哈希不一致（§3）；ADT 体积/随机 seed；G2c 前确认 payload/镜像加载。

## 7. 关键文件

`.tmp/gpu-g1-impl/0194-sweet-gpu-g1.patch`、`README.md`、`src/sweet_adreno.c`、
`mkadt-gpufw.patch`、`mkadt-draft/mkadt.py`、`adt/verify-adt.log`、`logs/win-rebuild.log`、
`logs/syntax_check.log`、`scripts/win_rebuild_g1.py`、`scripts/mkadt_test.sh`；
`research/gpu-fw/pdrm00/{7 fw, SHA256SUMS, README.md}`；本摘要
`notes/M12-gpu-g1-impl-notes.md`（同 `.tmp/gpu-g1-impl/notes-for-main.md`）。
