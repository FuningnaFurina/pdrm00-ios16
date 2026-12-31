# M16 — 无 GPU 时 Safari/WebKit 的软件渲染可行性、最小验证与 GPU 路线建议

日期：2027-01-01（Asia/Shanghai）
角色：`webkit-sw-plan` 调研子代理（只读调研 + 写文档）
范围：iOS 16.7.16 / MobileSafari 16.6.2 (8615.8.1.10.3) / WebKit 7615（`safari-7615-branch`）
本轮**未**修改 `xnu/`、rootfs 镜像、设备或任何代码；**未**执行任何刷机/写镜像/写设备脚本。只新增本文与 `.tmp/webkit-sw/` 下的调研源码、探针与草稿（含 `safari-sw-preseed/` 的 root32 草稿脚本，均未运行）。

> 阅读提示：文中 `Source_*.mm/.cpp/.h`、`UnifiedWebPreferences.yaml`、`SX_*.txt` 都是 WebKit `safari-7615-branch` 源码在 `.tmp/webkit-sw/` 的本地副本；行号即该副本行号。上游分支：<https://github.com/WebKit/WebKit/tree/safari-7615-branch>。

---

## 0. 结论摘要（先看这一节）

1. **这不是字体问题，也不是 CoreAnimation 完全不会画**。在这套 7615 上，WebKit 默认把**网页内容的光栅化**（DOM rendering）交给 `com.apple.WebKit.GPU`（`UseGPUProcessForDOMRenderingEnabled=true`），同时 `GraphicsLayerCA` 默认**加速绘制**（`AcceleratedDrawingEnabled=true`，图层 backing 用 IOSurface，并且因设备报告广色域而升级为 10-bit RGB10/RGB10A8）。在没有可用 Metal 的 `WebKit.GPU` 里，文字/图片这类内容位图没有被画出来，但纯色层、页面/元素背景以及原生 Safari UI 仍能被软件 CA 合成，所以表现为 **Bing 几乎空白、B 站只有粉红块/头、没有文字**，而设置/语音备忘录等原生 App 文字正常。
2. **“只能等 GPU/Metal”不是绝对结论**：7615（iOS 16.7.16）仍保留**纯软件 CoreGraphics 路径**。把下面两个开关关掉，可让 WebKit 回到 **WebContent 进程内用 CG 画、ShareableBitmap/BGRX8 承载图层** 的旧路径：
   - `WebKit2GPUProcessForDOMRendering=false`（无前缀 `NSUserDefaults` 键，UI 进程直接读；**iOS 的 Cocoa 实现**，见 §2.2）
   - `WebKitDebugAcceleratedDrawingEnabled=false`（`AcceleratedDrawingEnabled` 是 `defaultsOverridable: true` 的调试偏好，见 §2.3）
3. **外部同型证据**：vphone-cli PR #928 在 iOS 18.6（cloudOS 26.1）遇到同一类“Safari 有 DOM/JS、但整页黑/无文字”问题；其修法正是关 GPU 进程 DOM rendering + 关 GraphicsLayer 加速绘制（另关 GPU canvas），并且说明改的是 `MobileSafari` 的 volatile defaults。我们这边没有它们的注入入口，但有**更直接的 7615 源码级开关**可用，且可以离线预置 plist。
4. **推荐先做 P0**：已生成 root32 预置草稿（root31 + Safari/WebKit 两个首选项文件 + 2 个键/域），只需审阅后运行脚本 → 刷一次 root32 → 用已知可启动内核开 Safari 测 Bing/B站，抓一份串口。**总代价是 1 次刷机 + 2 个网页；失败也可回刷 root31，不改内核/系统代码。** 因此**值得先试**，再决定是否把 G6 当唯一希望。
5. **如果 P0 失败**，最小 GPU 里程碑仍是 **G6（SweetMetal2 + Turnip）**；G0/G1 以及中间 G2–G5 不会让 Safari 出画面。M12 估计 G6 需 8–15 天、整条链 6–9 周。当前已做的 G0（0193 空 IOAcceleratorES）和 G1（0194 只读）只能作为 GPU 摸底，不应被当作“Safari 快了”的节点。
6. 附带的两个日志不是 Safari 的根因：
   - `SWEET Sandbox: com.apple.WebKit.Ne privilege 10001 denied`：10001 = `PRIV_NET_PRIVILEGED_SOCKET_DELEGATE`，普通 TCP 加载不需要它；当前 socket/沙箱策略没有拦截普通网络（DHCP、TCP、页面资源已通）。**不影响，不必动 sandbox/entitlements**。
   - `hfs_clonefile: cluster_write failed - 34`：-34 = `ERANGE`；出现在 `aggregated` 守护进程扩展/搬移文件时（L7575–7580），不是 Safari 的缓存写入，也不是本次网页空白的原因。记录为低优先级 HFS 边角问题，**无需为 Safari 跟进**。

---

## 1. 现象与证据链（`logs/serial-root29w23.txt`，root30 / m7c13）

### 1.1 日志时间线

| 行号 | 内容 |
|---|---|
| 7354 | `exec MobileSafari` |
| 7373 / 7382 / 7386 | 3 个 `com.apple.WebKit.WebContent` exec；到 L7490 前共 **8 个 WebContent**（L7373、7382、7386、7425、7433、7468、7479、7490），另有 L7385 的 `com.apple.WebKit.Networking` |
| 7395 | `SWEET Sandbox: com.apple.WebKit.Ne privilege 10001 denied`（只打 1 行） |
| 7405 | `exec com.apple.WebKit.GPU` |
| 7417–7418 | `SWEET SURF: com.apple.WebKit.GPU create id 21 1125x1536 fmt 0x77333072('w30r') bpr 4544 -> 0x0 ... sel 44` |
| 7575–7580 | `exec aggregated` → `hfs_clonefile: cluster_write failed - 34` → `process aggregated[474] crossed thread count high watermark (32)` |
| 7624–7638 | `WebKit.GPU` 连续创建 id 22–35：多数 `0x62336138('b3a8')`、planes 2；id 23 `w30r`；id 33 `0x42475241(BGRA)` 60x42；最终 `sel 20 ... -> 0x0` |
| 7708–7709 | `backboardd` id 36（`b3a8`，1125x2436）；`SpringBoard` id 37/38（`w30r`）等 |

- 用户侧：Safari 可启动、可打开网页且 TCP/WiFi 有流量；Bing 几乎空白，B 站见粉红色块/头、无文字。原生 App 文字正常。
- `WebKit.GPU` 在日志中创建了 **15 张** IOSurface（id 21–35）；`WebContent` 的 8 个进程都是正常启动（非崩溃）。没有 `invalid destination`、`SWEET Renderer` 失败、`MetalPluginName` 之类行。
- 这正符合：**UI/CA 能合成纯色层，但 DOM 内容位图缺失**。`WebKit.GPU` 不是没启动，而是没有可用 Metal 来画出内容。

> 注：`backboardd` / `SpringBoard` 本来就在创建 `w30r`/`b3a8` 的 10-bit surface（系统 UI 因此仍能显示）。所以“日志里有 10-bit surface”本身不是 Safari 故障的唯一证据；但 WebKit 的内容层也用了 IOSurface/10-bit，说明它走的是 GPU 进程的加速层路径。

### 1.2 设备上的版本

- `stage/Applications/MobileSafari.app/Info.plist`：`CFBundleIdentifier=com.apple.mobilesafari`、`CFBundleShortVersionString=16.6.2`、`CFBundleVersion=8615.8.1.10.3`。
- `stage/System/Library/Frameworks/WebKit.framework/Info.plist`：id `com.apple.WebKit`，版本 8615 / 8615.8.1.10.3。
- XPC 服务：`com.apple.WebKit.GPU`、`com.apple.WebKit.Networking`、`com.apple.WebKit.WebContent` 均同版本 8615 / 8615.8.1.10.3。
- `WebKit.framework` 与 XPC 可执行体在磁盘上基本是 stub；真实代码在 dyld shared cache（`stage/System/Library/Caches/com.apple.dyld/`）。

### 1.3 源码链：为什么默认是 GPU 进程

以下均为 7615 源码副本：

1. **编译期默认值**：`Source_WTF_wtf_PlatformEnable.h:933-938` 在 iOS（非 watchOS）上默认 `ENABLE_GPU_PROCESS_DOM_RENDERING_BY_DEFAULT=1` 和 `ENABLE_GPU_PROCESS_WEBGL_BY_DEFAULT=1`；`Source_WTF_wtf_PlatformEnableCocoa.h:314-319` 默认 `ENABLE_GPU_PROCESS_BY_DEFAULT=1`。
2. **WebKit 默认值**：`UnifiedWebPreferences.yaml:6104-6116` 的 `UseGPUProcessForDOMRenderingEnabled` 默认 `true`（`ENABLE(GPU_PROCESS_BY_DEFAULT) && ENABLE(GPU_PROCESS_DOM_RENDERING_BY_DEFAULT)`）。Canvas 在 `:6090-6102`，WebGL 在 `:6143-6159`，也都是 true。
3. **UI 进程读取**：iOS 走 Cocoa 实现 `Source_WebKit_UIProcess_Cocoa_WebPageProxyCocoa.mm:987-993`：
   ```objc
   bool WebPageProxy::useGPUProcessForDOMRenderingEnabled() const
   {
       if (id useGPUProcessForDOMRendering = [[NSUserDefaults standardUserDefaults] objectForKey:@"WebKit2GPUProcessForDOMRendering"])
           return [useGPUProcessForDOMRendering boolValue];
       return preferences().useGPUProcessForDOMRenderingEnabled();
   }
   ```
   `Source_WebKit_UIProcess_WebPageProxy.cpp:8610-8615` 的同名实现被 `#if !PLATFORM(COCOA)` 包住，iOS 不编译它——所以 **`WebKit2GPUProcessForDOMRendering` 这个无前缀 defaults 键在 iOS 上是有效且直接生效的**。
4. **传给 WebContent 并生效**：`Source_WebKit_UIProcess_WebPageProxy.cpp:8795` 将 `parameters.shouldRenderDOMInGPUProcess` 设为上面的结果；`Source_WebKit_WebProcess_WebPage_WebPage.cpp:492` 初始化 `m_shouldRenderDOMInGPUProcess`，`:4279-4280` 调 `WebProcess::setUseGPUProcessForDOMRendering(...)`。
5. **图层后端选择**：`Source_WebKit_WebProcess_WebPage_RemoteLayerTree_RemoteLayerTreeContext.mm:46-53`：
   ```cpp
   if (WebProcess::singleton().shouldUseRemoteRenderingFor(WebCore::RenderingPurpose::DOM))
       m_backingStoreCollection = makeUnique<RemoteLayerWithRemoteRenderingBackingStoreCollection>(*this);
   else
       m_backingStoreCollection = makeUnique<RemoteLayerBackingStoreCollection>(*this);
   ```
   开启时，`RemoteLayerWithRemoteRenderingBackingStoreCollection.mm:112-116` 调 `remoteRenderingBackendProxy().createImageBuffer(..., RenderingPurpose::LayerBacking, ...)`——光栅化在 `WebKit.GPU` 进程内完成。`WebKit.GPU` 需要创建并驱动 Metal 设备/命令队列；本机无 GPU，内容层画不出来。
6. **为什么没有文字、只剩色块**：WebKit 的 DOM/文字/图片都画在这些 Remote layer backing 的 image buffer 上；SolidColor 类背景可以由 CA/Remote layer tree 直接表达，不依赖内容位图。因此页面背景/纯色块仍显示，文字/图片为空。Bing 页面以白/浅色为主，看起来“几乎空白”；B 站有粉红色主题块，因此是“粉红块/头、没有文字”。

### 1.4 加速绘制与 10-bit 的次要影响

即使 `WebKit2GPUProcessForDOMRendering=false`，若 `AcceleratedDrawingEnabled` 仍为 true：

- `Source_WebCore_rendering_RenderLayerCompositor.cpp:462,482` 读取该偏好并保存；`Source_WebCore_rendering_RenderLayerBacking.cpp:356` 调用 `setAcceleratesDrawing`。
- `Source_WebKit_WebProcess_WebPage_RemoteLayerTree_PlatformCALayerRemote.cpp:240`：`m_acceleratesDrawing ? Type::IOSurface : Type::Bitmap`；`:254-256` 的 CG display list 也与此路径相关。
- `Source_WebKit_Shared_RemoteLayerTree_RemoteLayerBackingStoreCollection.mm:263-271`：`Type::IOSurface` → `AcceleratedImageBufferShareableMappedBackend`；`Type::Bitmap` → `UnacceleratedImageBufferShareableBackend`。
- `Source_WebKit_Shared_RemoteLayerTree_RemoteLayerBackingStore.mm:190-205`：只有 `Type::IOSurface && deepColor` 才用 `RGB10`/`RGB10A8`；否则 BGRX8/BGRA8。
- 10-bit 的来源：`Source_WebCore_platform_graphics_ca_GraphicsLayerCA.cpp:353` 调 `setWantsDeepColorBackingStore(screenSupportsExtendedColor())`；`SX_PlatformScreenIOS_mm.txt:73-78` 的 `screenSupportsExtendedColor()` 直接回退到 `MGGetBoolAnswer(kMGQHasExtendedColorDisplay)`（`HasExtendedColorDisplay`）。这说明在 PDRM00 上 Safari 内容层会选广色域/10-bit 路径（日志中的 `w30r`/`b3a8` 与此吻合）。
- 结论：10-bit 是 **次要加重因素/伴随现象**；更关键的是“DOM 光栅化在无 Metal 的 GPU 进程里”。两个开关一起关掉后，内容走 **Bitmap/BGRX8/BGRA8**，避开 IOSurface 加速路径。

> 本机 `notes/M4-status.md:66-69` 也记录过：`sweetfb_native=1` 时，创建 `1125x2436, format=0x62336138, bpr=4544, planes=2` 的 10-bit 原生面会 `-> 0`（0 次 swap）。它不是 Safari 专用问题，但说明 10-bit/双 plane 面在本项目的软件 framebuffer 栈里是边缘路径；P0 关掉它只会更稳。

### 1.5 为什么确信 `WebKit.GPU` 需要 Metal

- `/root/gpu-ref/ios-umi/NOTES.md:1807,1815-1830`（原参考机）：在 ios-umi 上，只要 `/var/local/mtl2-clients` 里**没有** `com.apple.WebKit.GPU`，WebKit GPU 进程就无法拿 Metal，**Safari 是黑屏**；把该服务加入 allowlist 后 Safari “mostly works”（仍有地址栏/状态栏 glitch）。M12 也记录“Safari 在 ios-umi 是 G6 + WebKit.GPU 之后才可用”。
  - 注意：ios-umi 的 CA 本身走 SweetMetal2/Turnip（不是本项目的纯软件 CA），所以它不能独自证明“软件 CA 不够”；它证明的是 **WebKit.GPU 在无 Metal 时画不出页面**。
- 本机日志：`WebKit.GPU` 起得来、IOSurface 也创建了，但没有文字内容；与 ios-umi “GPU 进程拿不到 Metal → Safari 黑屏”同型。
- 外部（web 搜索，尚未在本地复现）：vphone-cli PR #928 描述 iOS 18.6 在 cloudOS 26.1 上“Safari 能加载/运行 JS，但整页黑，accessibility tree 有文字”。其根因分析同样是 WebKit 的 GPU 进程/加速图层路径；修法是关闭 GPU-process DOM rendering、GraphicsLayer accelerated drawing 和 GPU-process canvas。

---

## 2. 可用的开关与 iOS 16 上的生效方式

### 2.1 关键偏好一览

| 键 / 偏好 | 类型与暴露 | 7615 默认 | 作用与评价 |
|---|---|---|---|
| `WebKit2GPUProcessForDOMRendering` | 无前缀 `NSUserDefaults` 键，**UI 进程直接读**（`WebPageProxyCocoa.mm:987-993`），覆盖所有 WebView | 未设→`true` | **P0 核心 #1**。设为 `false` 即关闭 GPU 进程 DOM rendering |
| `WebKitDebugAcceleratedDrawingEnabled` | `debug` / 全局调试键；`AcceleratedDrawingEnabled` 是 `defaultsOverridable: true`、`status: internal` 的调试偏好（YAML `:112-125`）；键由 `WebKitDebug`+偏好名组成（`WebPreferencesCocoa.mm:106-131,144-162`；`WKPreferences.mm:46`） | `true` | **P0 核心 #2**。设为 `false` 后 layer backing 从 IOSurface 改 Bitmap（CG/ShareableBitmap），并避开 10-bit |
| `WebKitExperimentalUseGPUProcessForDOMRenderingEnabled` | Safari 实验特性；Safari 二进制有 `WebKitExperimental%@`、`safari_keyForWebKitExperimentalFeature:` 字符串，推测实验特性以 `WebKitExperimental<特性名>` 读写（**存储域/键名未在 iOS 16 真机确认**；commit 5b2899d 只直接证明 PCM debug 键使用该前缀） | `true` | 等价于 #1 的另一个入口；有实验特性 UI 时也可点选。非 P0 必需，作为 P2 备选 |
| `WebKitExperimentalUseGPUProcessForCanvasRenderingEnabled` | 同上，`exposed: [WebKit]`（YAML `:6090-6102`） | `true` | 2D canvas 默认也在 GPU 进程；若 P0 后 canvas 仍空白/需 canvas，再关（P1/P2） |
| `WebKitExperimentalUseGPUProcessForWebGLEnabled` | YAML `:6143-6159` 为 `internal`、**无 `exposed`**；WebGL 仍在 GPU 进程 | `true` | 不显示在实验特性 UI；先不管 WebGL（地图/3D/视频可能仍不可用） |
| `UseGPUProcessForDOMRenderingEnabled`（无前缀、无 Debug） | 不是 `defaultsOverridable`，标准 NSUserDefaults 也不读非 Cocoa 定义 | — | **不要写**，不会生效 |
| `WebKit2GPUProcessForCanvasRendering` / `WebKit2UseRemoteLayerTreeDrawingArea` 等 | 别的调试键/启动参数，不是本问题主开关 | — | 先不用，避免混淆变量 |

### 2.2 `WebKitDebugAcceleratedDrawingEnabled` 为什么是这个名字

- `WKPreferences.mm:46`：默认 `WKPreferences` 的初始化是 `constructInWrapper<WebKit::WebPreferences>(self, String(), "WebKit"_s, "WebKitDebug"_s)`。即 `identifier` 为空、普通前缀 `WebKit`、全局调试前缀 `WebKitDebug`。
- `WebPreferencesCocoa.mm:144-162`：`platformInitializeStore()` 只对 `FOR_EACH_DEFAULT_OVERRIDABLE_WEBKIT_PREFERENCE` 用 `debugUserDefaultsValue(identifier, keyPrefix, globalDebugKeyPrefix, key)`；`debugUserDefaultsValue`（`:106-120`）在 `identifier` 为空时读取 **`globalDebugKeyPrefix + key` = `WebKitDebugAcceleratedDrawingEnabled`**。
- `AcceleratedDrawingEnabled` 在 YAML `:112-125` 中 `defaultsOverridable: true`；`UseGPUProcessForDOMRenderingEnabled` 没有这个标记，所以不能靠 `WebKitDebug...` 改它——它走 §2.1 的专用无前缀键。
- 因此两个键要同时写；只写第一个时，图层仍是 `Type::IOSurface` + 可能 10-bit，经验上（vphone）仍只出背景或仍无文字。

### 2.3 写在哪里、为什么不需要改 entitlements / sandbox / rootfs 代码

- MobileSafari 的 `com.apple.mobilesafari` 数据容器（离线镜像内已确认）：
  `8B65267E-B075-4139-A213-2BB2FBA32070`，其 `Library/Preferences/` 当前为空；`CFBundleIdentifier=com.apple.mobilesafari`。
- 全局偏好：`/private/var/mobile/Library/Preferences/.GlobalPreferences.plist`（root30/root31 上 105 B，内容只有 `AppleLocale=en_US`、`AKLastLocale=en_US`、`AppleLanguages=[en]`；属主 501:501）。
- MobileSafari 没有现成的 `com.apple.mobilesafari.plist`；它首次运行也没写过这个文件（偏好目录为空）。我们在**离线 rootfs** 里预置该文件是可行且干净的：
  - 写入 `/private/var/mobile/Containers/Data/Application/8B65.../Library/Preferences/com.apple.mobilesafari.plist`
  - 同时写入 `/private/var/mobile/Library/Preferences/.GlobalPreferences.plist`（保留原 3 个 locale 键，追加两个键；NSUserDefaults 会依次查 app 域 → 全局域）
  - 属主 501:501，`chmod 644`，HFS+ 镜像经 fsck 检查。plist 是数据文件，不涉及代码签名、entitlements、AMFI 或沙箱策略；Safari 自己的容器和全局 Preferences 都是它正常可读的位置，不需要改 rootfs 系统文件。
- **为什么两个域都写**：`NSUserDefaults standardUserDefaults` 的搜索顺序是 app 域、全局域等。只写 app 域应该就够（Safari 是普通 app）；但 `WebKit2GPUProcessForDOMRendering` 是在 UI 进程的 `NSUserDefaults` 里直接查，万一 Safari 的进程域/容器路径和预想不同，全局域还能兜底。代价只是 `.GlobalPreferences.plist` 多了两个键。若不想动全局文件，只保留 app 域也可试（P0 变体）。
- 因为同时写进全局域，其它嵌入 WKWebView 的 App 也会读到这两个键；本机除 Safari 外几乎没有活跃 WebView 应用，可以接受。测试后若要恢复，只需回刷 root31（root32 是独立副本，root31 未动）。
- **无需**动 `WebKit.framework` / dyld cache / `MobileSafari` 二进制；也**不需要**给 MobileSafari 加 entitlement 或放宽 `sweet_amfi` sandbox。
- 示例语义（与原文件一致）：
  - `.GlobalPreferences.plist`：`AppleLocale=en_US`、`AKLastLocale=en_US`、`AppleLanguages=[en]`、`WebKit2GPUProcessForDOMRendering=0`、`WebKitDebugAcceleratedDrawingEnabled=0`
  - `com.apple.mobilesafari.plist`：`WebKit2GPUProcessForDOMRendering=0`、`WebKitDebugAcceleratedDrawingEnabled=0`

### 2.4 关于“Safari 实验特性 UI”与备选

- 7615 的 YAML 把 DOM rendering 标为 `exposed: [WebKit]`、Canvas 同样；`WebKitExperimental%@` 也存在。Safari 的 `WebKitExperimentalFeaturesPrefsChanged` 通知、`safari_keyForWebKitExperimentalFeature:` 等字符串在 dyld cache 中（`dyld_shared_cache_arm64.07` @75489692、`cache.11` @61791903/62095568 等），说明 iOS Safari 确实有“实验特性”读写机制。若 UI 里能看到 **GPU Process: DOM Rendering**，把它关掉等价于 #1；但 **AcceleratedDrawingEnabled 是 internal，不在实验特性 UI 里**，所以只靠 UI 预计仍会缺文字，只能作为辅助诊断。
- 直接写 `WebKitExperimentalUseGPUProcessForDOMRenderingEnabled=false` 到 plist 是否一定被 Safari 采用，取决于 Safari 的实验特性存储域（未在真机上确认）。因此 P0 用**源码直接读的 `WebKit2GPUProcessForDOMRendering`**，不依赖猜测的实验特性存储。
- 如果 P0 后页面文字出现但 2D Canvas 仍空白：可再试实验特性 UI 的 “GPU Process: Canvas Rendering”，或在第二个预设变体里加 `WebKitExperimentalUseGPUProcessForCanvasRenderingEnabled=false`（两个域）。未验证，属 P2。
- `请求桌面网站` 只改 UA/viewport，不改变 WebKit 渲染进程；**无效**。
- 换第三方浏览器：iOS 上第三方浏览器也都是 WebKit/WKWebView，没有独立引擎；它们可能读全局域开关，但需要额外预置它们自己的偏好，且不能解决 7615 的代码路径问题。**不值得先试**；Safari 本身是最短路径。

### 2.5 外部佐证：vphone-cli PR #928（iOS 18.6，不同版本，仅作旁证）

- URL：<https://github.com/Lakr233/vphone-cli/pull/928>（2026-11-15 合入；PR 文本称在 iPhone SE 3 / iOS 18.6.2 (22G100) + cloudOS 26.1 上复现）。
- 现象：Safari 能加载页面、执行 JS，但整页黑；accessibility tree 里有文字。其研究记录（`Research/0_binary_patch_comparison/graphics.md`、`Research/ios18_gpu_transport.md#safari`）写道：装了 iOS 18 GPU transport 仍黑；关 GPU-process DOM rendering 后页面背景出现但无文字；再关 GraphicsLayer accelerated drawing 后文字出现；关 GPU-process canvas 后 2D canvas 恢复。
- 修法：在 MobileSafari 的 volatile argument domain 设置 `WebKitDebugAcceleratedDrawingEnabled=false`、`WebKitExperimentalUseGPUProcessForCanvasRenderingEnabled=false`（DOM 那个保留其现有值/另一个开关）。
- 意义：**同样的“背景/色块 vs 文字”分层**，证明问题不在字体、不在 CA 完全失效，而在 WebKit 的 GPU-process/加速图层默认路径。iOS 18 与 iOS 16.7 的内部实现/前缀未必一致，所以本方案以 7615 源码为准，不照搬它们的键名/机制。

---

## 3. 推荐验证：P0（预置 root32，1 次刷机）— 已备好草稿，未执行

### 3.1 产物与文件

草稿目录：`hackios-pdrm00/.tmp/webkit-sw/safari-sw-preseed/`

| 文件 | 说明 |
|---|---|
| `.GlobalPreferences.plist` | 187 B，md5 `a967b14ac9da5da35c67acfb69f9883d`；原 3 个 locale 键 + 2 个 WebKit 键 |
| `com.apple.mobilesafari.plist` | 124 B，md5 `d6ba95d881352b5a02722cac848c38ce`；2 个 WebKit 键 |
| `*.xml.plist` | 人类可读的 XML 副本，仅审阅用（不进镜像） |
| `hfsvm-putroot32-safari-sw.sh` | guest init：挂 HFS+ → 写两个 plist → chown 501:501 / chmod 644 → sync / md5 校验 → 卸载关机 |
| `putroot32-safari-sw.sh` | host 侧：拷 root31→root32、组 initramfs、QEMU 写盘、fsck、拷到 D 盘；**需要 WSL + `/root/work/hfsvm` 环境，沿用 `tools/wsl/putroot31-vm.sh` 的路径** |
| `make_preseed.py` | 生成上述 plist 的脚本 |

- 输入默认：`/mnt/d/hackios-images/ios16-root31.img`；中间：`/root/work/ios16/root32-safari-sw.img`；输出：`/mnt/d/hackios-images/ios16-root32-safari-sw.img`。**root31 不被修改**。
- 也可显式以 root30 为源：`putroot32-safari-sw.sh /mnt/d/hackios-images/ios16-root30.img /root/work/ios16/root32-safari-sw.img /mnt/d/hackios-images/ios16-root32-safari-sw.img`（如果更愿意以 root30 为基线）。
- 空间：root31 是 16 GiB 量级，`cp` 中间副本 + D 盘输出，需相应磁盘余量（脚本会 `df -h` 打印，建议 ≥ 40 GB 余量）。脚本里用到 `/root/work/hfsvm` 的 QEMU、内核、busybox initramfs、modules，均与 root31 的 put 过程同源；若这些路径/模块名已变，需要按当前 `tools/wsl/putroot31-vm.sh` 调整。

### 3.2 预期输出 / 成功判据

脚本应输出（guest 尾部）：
```
== wrote .GlobalPreferences.plist
== wrote com.apple.mobilesafari.plist
...
a967b14ac9da5da35c67acfb69f9883d  .GlobalPreferences.plist
d6ba95d881352b5a02722cac848c38ce  com.apple.mobilesafari.plist
...
== unmounted
== PUTROOT32 SAFARI-SW GUEST DONE
```
host 尾部应 `fsck` clean（`fsck.hfsplus -f -y` 后 `-f -n` 无 error），并打印 `== PUTROOT32 SAFARI-SW DONE`。脚本内置了 plist md5 校验；QEMU 日志只 `tail -80`，若被截断请查 `md5sum` / fsck 结果或重跑一次看完整输出（脚本可重复运行，每次从 root31 重新 copy）。

**网页判据**（建议按顺序截屏或让用户描述）：
1. 打开 `https://www.bing.com`，搜一个词（如 `test`）：出现正常排版的标题/摘要**文字**（不只是背景/空白）→ 软件 DOM 路径基本成功。
2. 打开 `https://www.bilibili.com`：看到导航文字、视频标题/简介（哪怕图片/视频/Canvas 缺失）→ 成功；仍只有粉红块/空白 → 失败/未生效。
3. 可选补充：`https://zh.m.wikipedia.org`（纯文字/图片，容易判断）、`https://getemoji.com`（颜色 emoji/图片，判断位图与字形）。
4. 已知边界：首版只关 DOM GPU + 加速绘制；**2D Canvas、WebGL、视频解码/合成**可能仍空白或黑块。若“文字/链接/图片有、部分区域空白”，可再走 P1/P2；这已比“只有粉红块”前进很多。

**串口判据**：
- `grep -c "SWEET SURF: com.apple.WebKit.GPU create" logs/serial-xxx.txt` 从基线 15 降到 ~0（理想）或明显减少；仍可能看到 MobileSafari 自己的 id20（433x433 LA08）以及少量 canvas/WebGL 面（若未关 canvas）。
- `WebKit.GPU` 的 exec 行可能仍出现（启动/其它用途），**不能仅凭“有 GPU exec”判失败**；关键看它是否还为页面内容创建大量 surface、以及是否出现文字。
- `WebKit.WebContent` 可能仍是 8 个实例；无 panic、无 Safari 秒退即算稳定。
- 若基线日志里 `SWEET SURF` 全部是 `-> 0x0`，GPU 进程仍参与，那么 P0 后应该明显看到 GPU surface 消失；如果你看到 `WebContent` 在创建 surface（日志前缀仍是 SWEET SURF + 进程名）或者完全不新建，说明切到了 WebContent 进程内绘制。

### 3.3 运行步骤（需要 lead/用户执行；本调研未执行）

1. **审阅** `putroot32-safari-sw.sh` 与 `hfsvm-putroot32-safari-sw.sh`（尤其路径、模块、目标 rootfs 是否仍为 root31）。确认磁盘余量。
2. 运行：
   ```bash
   bash /mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00/.tmp/webkit-sw/safari-sw-preseed/putroot32-safari-sw.sh
   ```
   （在 WSL 内；或从 Windows 用 `wsl.exe -d Ubuntu -u root -e bash -lc "..."`）。等待 `PUTROOT32 SAFARI-SW DONE` 和 fsck clean；记录输出 root32 的 md5。
3. **刷机**：沿用 root31 的 `tools/round31.ps1` / TWRP 写 `sda11` 流程，把 `D:\hackios-images\ios16-root32-safari-sw.img` 写入（替换 root31 的位置；root31 镜像保留可回退）。注意刷 rootfs 会覆盖 sda11/userdata，需与当前 m7c14/V0 调试排期协调，避免同一轮混变量。
4. **用已知可启动内核**，推荐 **`m2-m7c13.img`（k68，无 0193–0196）**：它正是产生 `serial-root29w23.txt` 的内核，且不涉及 G0/G1；与 root32 只差两个 plist（以及 root31 多带的 `libsweet-bt.dylib`/`aw8697_haptic.bin`，m7c13 不使用它们），归因最干净。若 m7c13 在 root31/root32 上不启动（理论上不应），退回当前已证实可进桌面的 **`m2-v0.img`（k69 + V0 参数）**。**不要**用会崩的 m7c14 参数来测本项。
5. 进桌面后确认 WiFi 已连接（root31 的 WiFi 配置/状态应随 userdata 保留；若没有，按现有流程让用户重连一次），启动 Safari，按 §3.2 打开页面并抓串口（例如 `logs/serial-root32-safari-sw.txt`）。把串口日志路径 + 结果（截屏/描述）回给 lead/我，做判读。

### 3.4 风险与回滚

- **低风险**：只改两个 plist 数据文件；不改内核代码、不碰 AMFI/entitlements/sandbox、不改系统二进制；Safari 之外只可能影响其它 WKWebView 应用（当前几乎没有）。
- **可能行为**：首次可能因 WebKit 触发 in-process 断言或崩溃（但 7615 源码明确保留了这个配置；`RemoteLayerBackingStore` 中多处 `ASSERT(!shouldUseRemoteRenderingFor(DOM))` 是给这条路径用的）。最坏是 Safari 闪退/无响应，不影响系统启动/桌面；直接回刷 root31 或删掉 prefs 即恢复（离线预置则回刷最干净）。
- **性能**：软件绘制内容层会慢一些，滚动/复杂页面可能掉帧；对“能用文字阅读”是值得的代价。
- **10-bit 面/CA**：关加速绘制后内容层走 8-bit Bitmap，应该绕开 `w30r`/`b3a8` 内容面；WebKit.GPU 若不再参与内容则其 surface 大幅减少，对本项目软件 framebuffer 压力更小。原生 Safari UI/CA 自身的 10-bit 层不变（原本就正常）。
- **回滚**：root31 镜像未动；重新刷 root31 即可。若之后想对比“只关 DOM GPU、不关加速绘制”的中间状态，可另做 root33 变体；但首轮建议两个一起关，最大化成功概率。

### 3.5 如果 P0 失败，如何判读（二选一）

- **失败模式 A：页面仍只有色块/空白，但 `SWEET SURF` 中 `WebKit.GPU` 的 15 张面消失** → 开关已生效，切换到了进程内路径，但仍有其它原因（例如 `AcceleratedDrawingEnabled` 调试键没被 Safari 的 WKPreferences 识别、CG 字体/颜色空间在该配置下异常、或 in-process 路径在本移植上还有别的问题）。下一步：查 `com.apple.mobilesafari.plist` 是否被正确读取/是否被 cfprefsd 改写、尝试实验特性 UI/P2 变体；检查 WebKit.WebContent 是否真的绘制/是否 crash。
- **失败模式 B：`SWEET SURF` 仍大量来自 `WebKit.GPU`（数量与格式接近基线）** → `WebKit2GPUProcessForDOMRendering=false` 没被读到（plist 域/权限/路径错误，或 Safari 用别的偏好机制）。下一步：核对 plist 是否正确落盘、cfprefsd 重启/容器路径；尝试在 app 域与全局域同时保留；用实验特性 UI 关 “GPU Process: DOM Rendering” 作交叉验证；必要时再做 root33 变体。
- 无论哪种，**保留串口日志**；它是判断“开关是否生效”的最直接证据（比肉眼更可靠）。

---

## 4. 其他可试手段（按成本/优先级）

| 优先级 | 动作 | 成本 | 可行性/说明 |
|---|---|---|---|
| **P0（首选）** | root32 预置 2 个键，刷 root32 + m7c13/v0，测 Bing/B站 | 1 次 rootfs 刷机（~8–11 min）+ 1 次 boot + 2 页测试 | 源码级直接生效的纯软件路径；已生成脚本/plist；**推荐先做** |
| P1 | 若 P0 部分成功（有文字无 canvas）：在 Safari 实验特性 UI 关 “GPU Process: Canvas Rendering”，或在 root33 加 `WebKitExperimentalUseGPUProcessForCanvasRenderingEnabled=false`；需要 WebGL 则基本无解（internal，且无 GPU） | 0 或 1 次刷机 | 2D canvas 走 GPU 进程；实验特性键的存储域未在真机验证 |
| P2 | root33 变体：只关 DOM GPU（保留加速绘制）、或同时写 `WebKitExperimentalUseGPUProcessForDOMRenderingEnabled=false`；仅用于诊断/对照 | 1 次刷机 | 不作为首轮，避免变量过多 |
| P3 | 第三方浏览器 / 请求桌面网站 | — | 请求桌面网站无效；第三方浏览器同为 WKWebView，不值得先试 |
| 不建议 | 改 MobileSafari/WebKit 二进制、dyld cache、关闭 sandbox、给 WebKit.GPU 塞假 Metal、改 CA | 高 | 没有证据支持且引入系统风险；优先走 P0 或 G6 |
| 长期 | GPU G6（SweetMetal2 + Turnip） | 8–15 天（G6 本身）+ 前置 G5 等；M12 整链 6–9 周 | 唯一能让 WebKit.GPU/Metal + Canvas/WebGL 全功能恢复的路线；P0 失败后再投入 |

> 换第三方的说明：iOS 上 Chrome/Edge/Firefox 的内核是 WebKit/WKWebView，仍走同一套 WebKit GPU 进程；而且它们的偏好域不同，P0 的 `com.apple.mobilesafari` plist 不覆盖它们（全局域的 `WebKit2GPUProcessForDOMRendering` 可能覆盖，但未验证）。Safari 自身是最短路径。

---

## 5. 若只能等 GPU：最小里程碑与 G1/G2 建议（来自 M12 等）

- `notes/M12-gpu-plan.md:163-197` 的 G0–G6 路径中：
  - G0：空 `IOAcceleratorES`（0193，已做）——让 `CAMetalContextCreate` 不卡 30 s；**不渲染**。
  - G1：只读枚举/寄存器/固件探测（0194，`sweetgpu=3`，已做）——**不渲染**。
  - G2–G5：中间 GPU 驱动/资源/同步（G5 完成 fence/同步，是 CA 正确显示的前提）——**单独都不足以让 CA/WebKit 出画面**。
  - **G6：SweetMetal2 + Turnip**——M12 明确“G6 才使 CA 与 App（含 Safari）可用”；M12 估 G6 8–15 天，整链 6–9 周（`M12-gpu-plan.md:163-197,209`）。
- `notes/M12-gpu-g0-g1-plan.md:17-24` 与 `notes/M12-gpu-g1-impl-notes.md:13-23`：G0/G1 只提供探测/观察能力，**没有 Metal**；不要把 Safari 的期望挂在 G1/G2 上。
- ios-umi 证据：`/root/gpu-ref/ios-umi/NOTES.md:1815-1827` 中 Safari 在 `com.apple.WebKit.GPU` 加入 Metal allowlist 后 “mostly works”，之前黑屏；这对应 G6（SweetMetal2+Turnip）落地后的状态，而不是 G1。
- **建议**：
  1. 先做 P0（1 次刷机）；它独立于内核/GPU 工作，可与当前 m7c14/V0 调试排队。
  2. G1 只读（0194）已有，继续作为 GPU 驱动的低风险摸底没问题；但**不要为了 Safari 单独做 G2–G5**，直接把 G6 当最小可交付。若 P0 成功，Safari 的文本浏览/调试能力可先用着，G6 仍值得按原计划推进以恢复完整 WebKit（Canvas/WebGL/视频）。
  3. 若 P0 失败，再决定是否立刻把资源压到 G6；在此之前不需要先做“G1/G2 只读看能否救 Safari”——7615 源码与 ios-umi 对照已说明：只读不提供 Metal，救不了。

> 备注：M12 写于 0193/0194 之前；本仓库现在已有 0193（G0）、0194（G1）且已上机（m7c14），但 m7c14 当前因 boot-args/竞态在 radio 初始化附近崩溃（见 `notes/next-session.md` 顶部）；这与 Safari 软件路径无关。P0 建议用 m7c13/V0 这类已知可启动配置，不要与 m7c14 崩溃排查混在一起。

---

## 6. 附带问题 A：`SWEET Sandbox: com.apple.WebKit.Ne privilege 10001 denied`

- 日志 L7395，只出现 1 行。`xnu/bsd/sys/priv.h:110`：`10001 = PRIV_NET_PRIVILEGED_SOCKET_DELEGATE`。它用于“把 socket 委托给有特权的进程”的检查（如 `necp_client.c:6917`、`uipc_socket.c:8111-8117` 等调用点），**不是普通 TCP/UDP socket 的必需权限**。
- `build/x158/sweet_amfi.c:276-306`、`:312-352`（以及 0159/0160 后版本）的 sandbox 实现策略很宽松：op 4/5/6/0x43 有特定处理，其余默认放行；特权检查只有少数白名单（如 `PRIV_WORK_INTERVAL`、0160 后增加 `PRIV_GLOBAL_PROC_INFO`），未知特权首次打印日志并拒绝。`WebKit.Networking` 的 10001 就是这种一次性日志。
- 目前 DHCP 成功、TCP 三层/连接建立、页面 HTML/资源加载都已发生（Safari 能打开 Bing/B站并触发布局/GPU surface），说明普通网络没有被 sandbox 拦。10001 拒绝只可能影响需要“特权 socket 委托”的高级网络功能（如某些 WebRTC/网络扩展路径），**与本次页面空白无因果关系**；无需改 `sweet_amfi`/entitlements/沙箱，也不建议为它放宽策略。

## 7. 附带问题 B：`hfs_clonefile: cluster_write failed - 34`

- 日志上下文（`serial-root29w23.txt:7575-7580`）：
  ```
  exec aggregated
  hfs_clonefile: cluster_write failed - 34
  process aggregated[474] crossed thread count high watermark (32)
  ```
  失败发生在 `aggregated`（系统聚合日志/上报 daemon）扩展文件时，不是 Safari（Safari 的 WebKit 进程在 7354–7490 一带；两者时间上只是相邻）。
- 代码：`hfs_clonefile` 在 `research/artifacts/ok-bt/xnu/bsd/sweet_hfs/core/hfs_readwrite.c:5700`；`hfs_relocate` 在步骤 2 调它（`:5617`）；`cluster_read` 失败打印在 `:5736`，`cluster_write(..., IO_NOCACHE | IO_SYNC)` 失败在此打印（`:5748-5752`）。失败后 `hfs_relocate` 走恢复分支（`:5625-5626` 附近），会释放新分配块并回滚扩展，因此通常是一次失败的“扩展/搬移”回滚，不像是静默数据损坏。
- `-34` = `ERANGE`（`xnu/bsd/sys/errno.h:128`）；HFS+ 的 `cluster_write` 路径返回 ERANGE 是 HFS 层的边界/参数问题，具体根因未继续深挖。
- 频率：并非本次独有。`serial-root29w23.txt` 1 次；`serial-m7ah.txt` 1 次；`serial-m7be.txt` 4 次；`serial-root29w18.txt` 1 次。
- Safari 已加载页面并建立了 15 张 IOSurface；其后没有与 Safari 相关的 HFS 写失败/网页资源加载错误。因此**不认为它导致 Safari 缓存/资源写入失败**，也**不是 Safari 渲染问题的一部分**。
- 建议：不阻塞 Safari P0；仅当后续出现“某 App 保存文件/OTA/安装包解压失败”时，作为独立 HFS 迁移/扩展缺陷复现（构造大文件在碎片化卷上扩展，抓 `hfs_relocate` 返回值），当前低优先级。

---

## 8. 需要 lead / 用户做的事（清单）

1. **审阅并运行 root32 脚本**（§3.3 第 1–2 步）；确认磁盘余量/路径；记录 root32 md5 与 fsck 结果。我未执行（按只读约束）。
2. **安排一次刷机窗口**：把 root32 刷入 sda11，用 `m2-m7c13.img`（首选，干净基线）或 `m2-v0.img`（当前已验证可启动）从已知可启动配置启动；避开会崩的 m7c14 参数。
3. **测试并回传**：Bing 搜索页 + B 站（+ 可选的维基百科/emoji），保存串口日志（如 `logs/serial-root32-safari-sw.txt`）与结果（截屏/描述）。若文字出现，记录哪些区域仍空白（canvas/video/图片）。
4. **若 P0 失败**：把串口日志给我/lead，尤其关注 `SWEET SURF` 中 `WebKit.GPU` 的面是否还在创建、WebContent 是否 crash；再决定是否走 P2 变体或直接投入 G6。
5. **排期建议**：P0 成本仅一次刷机，与 m7c14/V0 调试共用 userdata，需排进同一轮（不要同时改其它变量）；无论 P0 成败都不影响 root31 回滚。G6 仍按原计划推进，但不必在 P0 结果之前回答“Safari 是否只能等 GPU”。

---

## 9. 证据与产物索引

### 本机日志 / 笔记
- `logs/serial-root29w23.txt`：7354（MobileSafari）、7373–7490（WebKit 进程）、7395（sandbox 10001）、7405（GPU）、7417–7418（id21 `w30r`）、7575–7580（hfs -34）、7624–7638（id22–35）、7708–7709（backboardd/SpringBoard）。
- `notes/M4-status.md:66-69`：10-bit 原生面 -> 0 swap 记录。
- `notes/M12-gpu-plan.md:12,163-197,209`：G0–G6、Safari 需 G6、SweetMetal2+Turnip。
- `notes/M12-gpu-g0-g1-plan.md:17-24`；`notes/M12-gpu-g1-impl-notes.md:13-23`：G0/G1 范围。
- `/root/gpu-ref/ios-umi/NOTES.md:1807,1815-1830`：ios-umi Safari 与 WebKit.GPU Metal allowlist。
- `notes/next-session.md` 顶部（2027-01-01 00:18）：root31 已刷、m7c14 崩溃、m2-v0 可进桌面、m2-m7c13.img 可用。
- `notes/M16-safari-render-plan.md`：本文。

### WebKit 7615 源码副本（`.tmp/webkit-sw/`）
- `UnifiedWebPreferences.yaml:112-125`（AcceleratedDrawingEnabled）、`:6090-6102`（Canvas）、`:6104-6116`（DOM）、`:6143-6159`（WebGL）。
- `Source_WTF_wtf_PlatformEnable.h:933-938`；`Source_WTF_wtf_PlatformEnableCocoa.h:314-319`。
- `Source_WebKit_UIProcess_Cocoa_WebPageProxyCocoa.mm:987-993`；`Source_WebKit_UIProcess_WebPageProxy.cpp:8610-8615,8795`；`Source_WebKit_WebProcess_WebPage_WebPage.cpp:492,589,4279-4280`。
- `Source_WebKit_UIProcess_Cocoa_WebPreferencesCocoa.mm:40-44,106-120,144-162`；`Source_WebKit_UIProcess_API_Cocoa_WKPreferences.mm:46`。
- `Source_WebKit_WebProcess_WebPage_RemoteLayerTree_RemoteLayerTreeContext.mm:46-53`。
- `Source_WebKit_Shared_RemoteLayerTree_RemoteLayerWithRemoteRenderingBackingStoreCollection.mm:112-116`。
- `Source_WebKit_Shared_RemoteLayerTree_RemoteLayerBackingStoreCollection.mm:263-271`。
- `Source_WebKit_Shared_RemoteLayerTree_RemoteLayerBackingStore.mm:190-205,219-245`。
- `Source_WebKit_WebProcess_WebPage_RemoteLayerTree_PlatformCALayerRemote.cpp:240-261`。
- `Source_WebCore_rendering_RenderLayerBacking.cpp:356`；`Source_WebCore_rendering_RenderLayerCompositor.cpp:462,482`；`Source_WebCore_platform_graphics_ca_GraphicsLayerCA.cpp:353`。
- `SX_PlatformScreenIOS_mm.txt:73-92`。
- `commit-5b2899d.patch`（只直接证明 PCM debug 键使用 `WebKitExperimental` 前缀；实验特性全量读写机制见 Safari 二进制字符串 `WebKitExperimental%@`、`safari_keyForWebKitExperimentalFeature:`，其 iOS 16 plist 存储位置尚未在真机确认）。
- 上游后续背景：`pr79092.diff`、`pr73683.diff`（2026 主线开始移除 in-process DOM/WebGL 路径的线索；7615 仍有这些路径，本方案只针对 7615）。

### 外部
- vphone-cli PR #928：<https://github.com/Lakr233/vphone-cli/pull/928>（iOS 18.6 的同类现象与修法；非 iOS 16 版本，仅作旁证）。
- 上游 7615 分支：<https://github.com/WebKit/WebKit/tree/safari-7615-branch>。

### 本轮生成的草稿（均在 `.tmp/webkit-sw/`，未运行写操作）
- `safari-sw-preseed/`：root32 plist / QEMU 脚本 / `make_preseed.py`。
- `DRAFT-ROOT32.md`、`PROBE-NOTES.md`、`WEB-RESEARCH.md`：过程草稿与探针记录。
- 探针：`prefs-probe*.sh`、`run-prefs-*.sh`、`probe_exp*.sh` 等（仅只读探查 root 镜像 / dyld cache 字符串）。

---

## 10. 一句话给 lead

**Safari 在无 GPU 时值得先花一次刷机试 7615 保留的纯 CG/软件路径（`WebKit2GPUProcessForDOMRendering=false` + `WebKitDebugAcceleratedDrawingEnabled=false`，root32 脚本已备好未执行）；若失败再押 G6，G1/G2 救不了 Safari。sandbox 10001 与 hfs -34 都不是本次原因。**
