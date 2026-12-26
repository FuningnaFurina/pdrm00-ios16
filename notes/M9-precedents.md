# M9 后续硬件（声音/WiFi/相机/GPU）先例调研（2026-12-16 夜）

按规则先找成功案例，再决定从零开始。

## 结论（有先例，不建议从 0 写）

1. **HakiOS（oosexgang/hakios-xnu-kernel）** —— 同一套 XNU-8796 路线的完整实现（参考机 POCO X5 Pro / SM7325 redwood），已有：
   - 音频：`hakios.audio.c`、`hakios.adsp.c`（ADSP 固件启动+APR 服务）、`hakios.speaker.c`（I2C 双喇叭功放）、`hakios.sound.c`/`hakios.guard.c`（播放与功放保护）、`hakios.mic.c`（ADSP 通路麦克风）；文档 `docs/reference/drivers.md`。
   - Wi‑Fi：`hakios.wifi.c`、`hakios.wlfw.c`、`hakios.lx.c`、`hakios.sta.c`、`hakios.apple80211.c`、`hakios.wlan.cpp`（WCN6750：先起 DSP/加载固件，链接 Linux ath11k 对象 `tools/mk-ath11k.sh`，实现 Apple80211 接口给 Darwin 的 wifid）。
   - GPU：`hakios.adreno.c` + `hakios.gpu.cpp`（Adreno 642L，HakiosGPU 给 Mesa/Metal/Windowing 用，配 `docs/reference/metal.md`）。
   - 相机：`hakios.camera.c`（CCI 总线 sensor + ISP 接口，按具体机型）。
   - 其它：`hakios.buttons.c`、`hakios.torch.c`、`hakios.haptic.c`、`hakios.modem.c`、`hakios.net.c`（en0 Ethernet 给上层）。
   - 文档入口：https://github.com/oosexgang/hakios-xnu-kernel/blob/main/docs/reference/drivers.md

2. **UniXNU 生态（SM8250 kona 系）**：
   - `UniXNU-apollo`（小米 10T/K30S Ultra，SM8250）说明："Migrated from HakiOS, where iOS 16.5 reaches the home screen with touch, GPU, audio, Wi-Fi and battery"（HakiOS 的 apollo 已做到触控/GPU/音频/WiFi/电池）。
   - `xiaoan919/UniXNU-ace6`（一加 Ace 6，SM8750）组件含 `Ath12kWifi`、`QcaBluetooth`（QCA6390 Wi‑Fi 6 over PCIe0 + QUPv3 SE6 UART 蓝牙；触控 S3910 等）。
   - `UniXNU-pdx203`（索尼 Xperia 1 II，SM8250）做设备支持。
   - 页面：https://unixnu.com/zh/devices/apollo 、https://github.com/shinyquagsire23/UniXNU-pdx203

3. **参考仓库现状**：`/home/elysia/hackios/ios-sweet` 与 `-pdx203` 都没有音频/WiFi/相机驱动（只有把 VirtualAudio 禁用掉绕过 mediaserverd 崩溃），所以下一步实现要借鉴 HakiOS 驱动或 UniXNU 组件，而不是从 ios-sweet 找。

## 对我们 PDRM00（SM8250 + WCD938x/WSA883x + WCN6855 + Adreno 650）的可行路径
- **音频**：照 HakiOS adsp/speaker/sound 路线，平台相关要换：LPASS 地址/固件（fw-audio 从本机固件分区取）、WCD938x+WSA883x（SLIMBUS/SoundWire）参数、ADSP APR 服务。工作量大，先做 `adsp=1` 探针（固件加载+DSP 启动+服务枚举），再逐步接 speaker/mic。
- **WiFi**：HakiOS 用 ath11k + Apple80211（WCN6750）；本机若为 QCA6390/WCN6855 同族（ath11k 支持 WCN6855），可复用其 Apple80211 表面和固件加载框架。先确认本机 DTS wlan 节点与芯片（PCIe0 MHI amss.bin 等）。
- **GPU**：先走 HakiOS Adreno 先例/UniXNU AdrenoMetal（a6xx），周期按之前 `notes/M7-gpu-plan.md` 6–12 周，短期不投入。
- **相机**：`hakios.camera.c` 是特定 sensor，需按本机 sensor/ISP，最后考虑。

## HakiOS 驱动文件规模（drivers/ 目录，2026-12-16 查）
- audio：`hakios.adsp.c` 123,950 B、`hakios.speaker.c` 43,467 B、`hakios.sound.c` 59,740 B、`hakios.mic.c` 73,999 B、`hakios.guard.c` 13,310 B、`hakios.audio.c` 12,589 B、`conf` 1,391 B。
- wifi：`hakios.wifi.c` 193,222 B（含 ath11k 链接逻辑）、`hakios.apple80211.c` 29,061 B、`hakios.wlfw.c` 23,667 B、`hakios.lx.c` 15,511 B、`hakios.sta.c` 10,335 B、`hakios.wlan.cpp` 6,742 B。
- gpu：`hakios.adreno.c` 167,033 B、`hakios.gpu.cpp` 47,089 B。
→ 每个子系统都是多周工作量，需按子系统分期；建议顺序：电池/显示收尾（近期）→ ADSP 音频探针（先读 `hakios.adsp.c` 的固件加载+DSP 启动部分）→ Wi‑Fi（ath11k + Apple80211）→ GPU（UniXNU AdrenoMetal 路线）→ 相机。

## 本机 DTS 硬件事实（device-report/fdt.dts，2026-12-16 夜查）
- **Wi‑Fi = QCA6390（不是 WCN6855）**：`qcom,cnss-qca6390@b0000000`（compatible `qcom,cnss-qca6390`，line 7850），`wlan-en-gpio` = TLMM 20，`qcom,wlan-rc-num = 0`（PCIe0 RC），有 cnss-daemon-support / 自恢复；node `qca6390`@2307。
  - 对应先例：UniXNU `Ath12kWifi` 组件（j716f 验证：QCA6390 PCIe0 MHI AMSS mission mode，en0 + `org.unixnu.wifi.control` + wifid + unixnu-wpa_supplicant，boot-arg `sheng-wifi=4`），以及 `QcaBluetooth`（QUPv3 SE6 UART）；HakiOS apollo（小米 10T，SM8250）也是 QCA6390。
- **音频/ADSP**：LPASS PIL 节点 `qcom,lpass@17300000`（compatible `qcom,pil-tz-generic`，line 7010）：pas-id 1、smem-id 0x1a7、proxy-timeout 10000 ms、firmware-name "adsp"、内存 region、中断 wdog/err-fatal/proxy-unvote/err-ready/stop-ack、mbox adsp-pil、`qcom,signal-aop`。
  - 音频节点：`qcom,msm-audio-apr`（apr_adsp，line 29262）、`qcom,q6core-audio`、`bolero-cdc`、`wcd938x`（slave）、`wsa881x`（兼容名；对应 WSA881x/WSA883x 双功放，spkr-sd-n-node）、swr master：wsa-macro@3240000、rx-macro@3200000、tx-macro@3220000；msm-audio-ion（SMMU sid 0x1801）。
  - 对应先例：HakiOS `hakios.adsp.c`（自载 MDT/ELF 固件，fw-audio/ 从手机固件分区取，SMEM/GLINK/IPCC/APR/QRTR/AOP mailbox/SMP2P，配 `hakios.audio.c` + `hakios.speaker.c`/`sound.c`/`mic.c`）；UniXNU-apollo 也在 SM8250 上做到音频。

## 观察到的其它小问题（m7ae 串口日志）
- CA/coreanimation 从没调用 IOMobileFramebuffer 的 notifications（sel 72）/registerNotificationPort，`notify dropped type 5` 每 600 次一条（已 135k+），说明 vsync 通知链路未被使用（当前靠自身 timer/swap 工作，动画可能不流畅，后续可查）。
- m7ae 启动参数漏了 `sweetbattery=1`（extras 只给了 `sweetusb=3`）→ 电量静态回退 100%；已备好 `m2-m7af.img`（同 k35 内核 + `sweetusb=3 sweetbattery=1`），下次进 TWRP 直接 boot 验证。

## UniXNU-apollo（Pistachio-Project，SM8250 小米 10T，已解压 research/ref-apollo/UniXNU-apollo-main）
- HakiOS apollo 驱动补丁：patches/xnu/0001-apollo-drivers.patch（25 新文件 bsdk dev/hakios.apollo_{adreno,adsp,audio,backlight,battery,buttons,cpufreq,cs35l41,display,frames,guard,haptic,hitch,input,lx,mic,pcie,qrtr,sound,touch}.c 等）+ 0002-apollo-hooks.patch（29208 B）；依赖 HakiOS 共享 core patch（input/QMI/lx/audio 插件层）。
- 音频：APDSP adsp.mdt/.bNN（/vendor/firmware_mnt/image/adsp.*）、两颗 CS35L41 B2 在 QUPv3 SE3、WCD938x/bolero 麦克风、Tutu ACDB → scripts/acdb-mic.py 生成 mic_audproc.bin/mic_topology_*；boot args apollo_audio=5 apollo_mic=4。本机差异：扬声器 nxp,tfa98xx TFA9874 I2C 0x34/0x35，无 CS35L41；WSA881x 未用（qcom,wsa-max-devs=0）。
- Wi‑Fi：QCA6390 PCIe0：/vendor/firmware_mnt/image/qca6390/{amss20.bin (WLAN.HST.1.0.1.r1-01134), m3.bin, bd_j3s.elf, regdb.bin}；board-2.bin 来自 linux-firmware ath11k/QCA6390/hw2.0；ath11k 由 scripts/mk-ath11k.sh 在 HakiOS lx 层 + package/ath11k-lx（include/apollo_prefix.h、src/lx_bus_pci.c 30703 B、patches/qmi-align.patch、qmi-ddr-range.patch）构建；boot args apollo_wifi=5 wifi_station=1；先例 oosexgang/hackios-xnu-kernel（common，分支 common/gpu-redwood/legacy-hackios/main/mtk/opencore）与 enesuzun2002/hakios-apollo（archived，branch apollo，195375KB）。
- 蓝牙（解锁后）：QUPv3 SE6 UART 0x998000 GPIO16-19、BT_EN GPIO21 SW_CTRL GPIO124；htbtfw20.tlv+htnv20.bin 在 bluetooth 分区 FAT 镜像 image/；aTechGeekDev/ios-apollo（MIT，iOS 16.7.16）：内核 0136/0137/0141-0143/0145、UART 921600 HCI H4、libsweet-bt 替换 BlueTool。
- GPU：a650_gmu.bin / a650_sqe.fw / a650_zap.*（/vendor/firmware）；io 0x3d6a000 GMU；A650 偏好 0001。
- 固件拉取（scripts/pull-firmware.sh 清单）：/vendor/firmware_mnt/image/adsp.*、/vendor/firmware/a650_*、cs35l41*、aw8697_haptic.bin、/vendor/etc/acdbdata/Tutu/{Tutu_Global_cal,Tutu_Handset_cal}.acdb、/vendor/firmware_mnt/image/qca6390/*、bluetooth 分区（mcopy）、touch 固件从 boot 镜像取。



## 录音 / VoiceMemos（iOS 16.7）先例检索（2026-12-26 19:55–19:59 补记；process fix：先补先例再改补丁）

**问题链（截至 root23）**：VoiceMemos 点录音键无 HAL mic open（`hakios: audio: the microphone is listened to` 不出现）→ 反汇编 + 日志得到：rectest 直接走 AVAudioRecorder/AVAudioEngine 可录（HAL 麦克风链路 OK）；VoiceMemos 自带的 AVAudioEngine 会话激活成功（setCategory PlayAndRecord / setActive YES）→ `prepareToCaptureToCompositionAVURL:error:` OK → `_newRecordingEngine` OK → `openAudioFile:settings:metadata:error:` 经 CoreMedia `fsbxpc_sandboxRegisterURLCommon` 申请 `com.apple.mediaserverd.read-write` sandbox extension 时失败（AVAudioFile initForWriting 先报 -17508；k45=0159 后变 -17507 / -11884 "The sandbox extension was not issued"）；另：uid 0 的 rectest 用音频时 mediaserverd(mobile) 查异 uid 进程信息触发 `PRIV_GLOBAL_PROC_INFO(1002)` 被拒 → mediaserverd 重启循环。

**先例检索结果（12-26 19:55 补查）**

| 来源 | 找到的东西 | 适用性 |
|---|---|---|
| `/home/elysia/hackios/ios-sweet`、`ios-sweet-pdx203/NOTES.md` | 沙盒：仅 0050（permissive Sandbox policy；容器/扩展 op 4/5/6/0x43 仍 ENOENT）+ 0064（`PRIV_WORK_INTERVAL` 放行）。pdx203 的 mediaserverd SIGSEGV 循环根因是 `/Library/Audio/Plug-Ins/HAL/VirtualAudio.plugin`（已移走），与录音无关。无 VoiceMemos/AVAudioWriter/sandbox_extension 先例。 | ❌ 无可抄实现 |
| UniXNU: https://github.com/UniXNU/UniXNU docs/devices/`sheng-zy-xyz.md`、`sheng-qianfengmax.md` | 新路线：VirtualAudio HAL 插件暴露 1 出一入驱动设备；primary mic = AMIC3→ADC2（TX decimator/SWIR，mono 48 kHz）；capture ring 65536 帧、480 帧周期 ×4 in flight；host clock 24 MHz→19.2 MHz（AudioGetHostClockFrequency）。Linux/QEMU 侧 HAL 方案。 | 参考价值：Apple 音频服务对 HAL 输入设备的就绪条件；不解决 CoreMedia fsbxpc sandbox extension 注册失败 |
| Lakr233/vphone-cli《iOS 27 capture sources: the microphone goes with the camera》(Research/Guest/ios27_capture_microphone_source.md) | iPhone guest 上 Voice Memos Record 在音频 I/O 之前失败；iOS 27 VoiceMemos 改用 `VoiceMemos.CaptureSessionRecorder`（AVCaptureSession + 音频设备输入 + AVCaptureMovieFileOutput），同 sound 插件在 iPad guest 可录。 | 不适用：iOS 16.7 VoiceMemos 二进制已反汇编确认使用 AVAudioEngine/AVAudioRecorder 路线（无 capture session 选择器） |
| Apple 开发者论坛 121902；SO 45583928 / 59339411；volcengine 文章 | AVAssetWriter -17508：iOS 上 startWriting/finishWriting 报 `AVFoundationErrorDomain -11800 underlying NSOSStatusErrorDomain -17508`；ReplayKit 上传扩展报 "AVAssetWriter requires Foreground Privileges"；AVAssetExportSession 包远程 asset 也可 -17508。 | 印证 -17508 发生在 AVAssetWriter startWriting 准备阶段，无现成解法 |
| 本库 `ref-tools/`、`xnu/patches/0042,0050,0064,0159,0160` | 0042 沙盒日志；0050 已 permissive；0159/0160 本次自写（sandbox op5/op6 假 token 常驻；PRIV_GLOBAL_PROC_INFO 放行）。 | ✅ 现有 0159/0160 为唯一证据指向的路径，待 root24(m7bo) 实测 |

**工具链（可复用）**：`tools/wsl/_vm_ann.py`（VoiceMemos 二进制 objc_msgSend 反汇编标注）、`dis_vmfw.py`（断点/指令注释）、`dscmem.py`（dyld shared cache 虚拟内存读取，DSC class read/info/write）、`_x_dis.py`/`_x_dis2.py`、`_x_scanall.py`、`_x_near.py`、`dscimg.py`（images.txt 2710 镜像 base/size/path）。

**结论**：没有可照抄的现成录音实现；0159/0160 是当前证据链指向的自研路径，仍需真机验证。以后顺序固定：先写本文件先例结论 → 再改内核/补丁。
