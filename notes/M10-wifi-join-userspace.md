# M10 Wi-Fi join（用户态层）：WPA/WPA2 混合 + TKIP 网络点「加入」立即失败

- 日期：2026-12-30
- 范围：只读日志 + 源码 + wifid 静态反汇编；**未改代码、未构建、未碰手机**；0187（m7c9.img）用户尚未测，本文所有“0187 预期”都是待验证。
- 相关：`notes/M10-wifi-plan.md`、`notes/M10-wifi-w3-*.md`、`/root/work/w3/xnu/bsd/dev/hakios.apple80211.c`、`/root/work/w3/hakios-apollo/wifi/lx/src/lx_80211.c`、`/root/work/wifid.bin`、`/root/work/wifid.dis`。

## 0. 先看结论

1. **最可能的第一原因：`get 12 CARD_CAPABILITIES` 少了 TKIP 能力位。** 现在返回的 13 字节是
   `4C 46 0A 00 00 00 00 00 00 00 00 00 00`（has={2,3,6,9,10,14,17,19}），缺 **bit 1 (TKIP)** 和 **bit 12 (Michael)**。
   iphont 在 2026-10-26 的 `5da6d1bf22`（"Wi-Fi SAE/MHI"）里把 `has[]` 改为
   `{1,2,3,6,9,10,12,14,17,19,52,75}`，其注释点名了我们的现象：
   *“without TKIP it builds none for a ‘mixed’ network, TKIP to everybody (-3903 before the ASSOCIATE: its group cipher is one the card cannot do)”*。
   CMCC-zNP4 在 iOS 里显示 **“WPA/WPA2 (TKIP) is not considered secure”**，正是 mixed/TKIP 一类；这与“wifid 从未发 set 20”吻合：
   框架/WiFiKit 在调用 `Apple80211AssociateAsync` 之前就因能力不符拒绝（`-3903`），我们 ioctl 层看不到任何 JOIN。
2. **第二候选（独立 bug，iphont main 已修）：`give_network()` 的 `elements` 是全有或全无。** 若 wifid 传入的
   `room`（`apple80211_scan_result.elements_length`）小于 BSS 实际 elements 长度，我们目前返回 `elements_length = 0`，
   框架就“看不见 RSN”，同样“builds no join”。iphont main 改为尽量拷贝完整 IE 前缀（`elements_for_ios`）。
   两个改动都很小、可一起打；0187/0188 用来区分。
3. **即使修好 (1)，若 AP 的 RSN group cipher 确实是 TKIP，`lx_80211.c` 还会拒。** `protection()` 在 L1365
   对 `*group_cipher != 4 (CCMP)` 直接返回 “it ciphers frames to everybody with something other than CCMP (TKIP, for old stations), which is not done here”；
   `key_set()` 只支持 CCMP。需要移植 iphont 的 TKIP 组密钥支持（同一提交 `5da6d1bf22`，另见 `3bd0605c98`）。
   先让 set 20 出现、看 0187/lx 日志再决定是否必须做这一步。
4. **弹窗文案不是原因。** “Unable to join … channels in use by several other nearby networks” **不在 wifid 里**；
   它是 WiFiKit 的关联失败后诊断文案（`WFDiagnosticsResultItemCongestion` / `WFErrorContext`，见 §3.3）。
   它只是 join 失败后 iOS 根据扫描结果给出的解释，不要反过来去改信道/干扰。
5. **COUNTRY_CODE(51)、VIRTUAL_IF_ROLE(96)/PARENT(97)、115、set 383(4104B)/422/365/106 当前全部 EOPNOTSUPP，
   但 iphont main 一样没实现它们，真机照样 WPA2 密码 join。** 它们不是当前阻塞项；0187 若显示 WPA 点击后
   最后一条请求是它们之一，再回头补。
6. 开放网络 join 的 lx `ENOTSUP` 是 `lx_80211.c` L1590 的显式 “a network without WPA2 and a passphrase is asked for: that is not built”；
   **与本次 WPA 密码 join 无关**，列为后续项即可（§5）。

---

## 1. 已知 wifid / wifid 请求序列与结果

### 1.1 日志文件与 800 条上限

| 文件 | 行数 | 字节 | 常规 `apple80211:` 请求数 | 备注 |
|---|---:|---:|---:|---|
| `logs/serial-root29w17.txt` | 10,881 | 788,484 | 800（L1873–L7085） | 另有 1 次 **已到 lx 的 open join**（L10142 `lx: a network without WPA2…`），但日志里没有对应 set 20 行——该次在 800 上限之后，且这份 log 很可能还没带上 0186 的 JOIN 特判（或该行被串口丢了）。**不能据此说 w17 没有 join。** |
| `logs/serial-root29w18.txt` | 11,416 | 865,215 | 799 常规 + 1 条特殊 JOIN = 800 | 0186 的 `req_type==20` 无条件打印生效：L6194 有 `apple80211: wifid 20 (JOIN) sets …`。JOIN 正好落在 800 条附近；JOIN 之后 wifid 的请求在 0186 日志里看不见（需要 0187）。 |

- 统计方法：正则 `apple80211: (\S+) (gets|sets) (\d+) \(([^)]*)\)`（全行内查找，不锚定行首；以防串口把 lx 行与 apple80211 行黏在一起而漏计）；结果与 `said<800` 一致。也查过“黏连但不在行首”的行，没有额外常规请求。
- 0186 只打印 `req_type / req_val / req_len` 与结果，**不打印 payload**；下面 get 12 的内容是按源码算的。
- 0187 (`m7c9.img`) 逻辑（源码 `hakios_apple80211.c:753-760`）：`!(said<800)` 之后打印 **所有 set**，以及除 `11 (SCAN_RESULT) / 103 (CURRENT_NETWORK) / 254 / 27` 外的 **所有 get**；仍然只打长度不打内容。
- **`get 21 (JOIN_RESULT)` 在两份日志里一次都没出现**（`get 21` 计数 0）；`get 103` 只有 w18 1 次被答回（值为 0）其余都是 error 6（未连接）。`get 4 (CHANNEL)` 全部 error 6（未连接，16 字节请求）。

### 1.2 分类统计

记 `ans`=answered，`ref`=REFUSED（内核返回 EOPNOTSUPP，即“未实现”），`e5`=error 5（EIO），`e6`=error 6（ENXIO）。

**gets**

| type | 名称 | w17 | w18 |
|---:|---|---|---|
| 11 | SCAN_RESULT | 368（350 ans / 18 e5） | 341（324 ans / 17 e5） |
| 103 | CURRENT_NETWORK | 251（全 e6） | 256（255 e6 / 1 ans） |
| 19 | POWER | 31 ans | 15 ans |
| 254 | HW_SUPPORTED_CHANNELS | 17 ans | 26 ans |
| 12 | CARD_CAPABILITIES | 11 ans | 11 ans |
| 1 | SSID | 10 e6 | 9 e6 |
| 27 | SUPPORTED_CHANNELS | 10 ans | 11 ans |
| 51 | COUNTRY_CODE | 7 ref | 9 ref |
| 14 | PHY_MODE | 4 ref | 5 ref |
| 2 | AUTH_TYPE | 4 e6 | 6 e6 |
| 9 | BSSID | 4 e6 | 4 e6 |
| 13 | STATE | 3 ans | 4 ans |
| 15 | OP_MODE | 3 ans | 4 ans |
| 16 | RSSI | 3 e6 | 4 e6 |
| 17 | NOISE | 3 ref | 4 ref |
| 18 | INT_MIT | 3 ref | 4 ref |
| 29 | DEAUTH | 3 ref | 6 ref |
| 4 | CHANNEL | 3 e6 | 4 e6 |
| 5 | POWERSAVE | 3 ref | 4 ref |
| 57 | MCS | 3 ref | 4 ref |
| 6 | PROTMODE | 3 ref | 4 ref |
| 8 | RATE | 3 ref | 4 ref |
| 115 | ?（req_len 1288） | 2 ref | 4 ref |
| 106 | RSSI_BOUNDS | 1 ref | 1 ref |
| 207 | CHANNELS_INFO | 1 ans | 1 ans |
| 96 | ?（req_len 0） | 1 ref | 1 ref |
| 97 | ?（req_len 16） | 1 ref | 1 ref |
| 21 | JOIN_RESULT | **0** | **0** |

**sets**

| type | 名称 | w17 | w18 |
|---:|---|---|---|
| 10 | SCAN_REQ | 18 ans | 18 ans |
| 383 | ?（4104 字节） | 15 ref | 19 ref |
| 51 | COUNTRY_CODE | 8 ref | 9 ref |
| 22 | DISASSOCIATE | 1 ans | 2 ans |
| 25 | HOST_AP_MODE | 1 ref | 1 ref |
| 422 | ?（value 0, len 0） | 1 ref | 2 ref |
| 365 | ?（value 1, len 0） | 0 | 1 ref |
| 20 | JOIN | 0 条日志（但 L10142 的 lx 拒绝证明 open join 到达过；见上） | **1**（L6194，open 网络） |

样例行（行号来自对应文件）：

```
serial-root29w17.txt:1873:  apple80211: configd gets 12 (CARD_CAPABILITIES), value 0, 13 bytes: answered
serial-root29w17.txt:1918:  apple80211: wifid gets 12 (CARD_CAPABILITIES), value 0, 13 bytes: answered
serial-root29w17.txt:1920:  apple80211: wifid gets 96 (?), value 0, 0 bytes: REFUSED
serial-root29w17.txt:1922:  apple80211: wifid gets 97 (?), value 0, 16 bytes: REFUSED
serial-root29w17.txt:5423:  apple80211: wifid gets 103 (CURRENT_NETWORK), value 0, 1164 bytes: error 6
serial-root29w17.txt:5427:  apple80211: wifid sets 383 (?), value 0, 4104 bytes: REFUSED
serial-root29w17.txt:5455:  apple80211: wifid gets 4 (CHANNEL), value 0, 16 bytes: error 6

serial-root29w18.txt:2164:  apple80211: wifid gets 96 (?), value 0, 0 bytes: REFUSED
serial-root29w18.txt:2166:  apple80211: wifid gets 97 (?), value 0, 16 bytes: REFUSED
serial-root29w18.txt:3888:  apple80211: wifid gets 115 (?), value 0, 1288 bytes: REFUSED
serial-root29w18.txt:3905:  apple80211: wifid sets 365 (?), value 1, 0 bytes: REFUSED
serial-root29w18.txt:3906:  apple80211: wifid gets 51 (COUNTRY_CODE), value 0, 3 bytes: REFUSED
serial-root29w18.txt:5253:  apple80211: wifid sets 422 (?), value 0, 0 bytes: REFUSED
```

### 1.3 几件具体的事

- **get 12 的 13 字节**：按源码 `has[]={2,3,6,9,10,14,17,19}` 算出来是
  `4C 46 0A 00 00 00 00 00 00 00 00 00 00`（byte0: bits 2,3,6 = 0x4C；byte1: bits 9,10,14→bit1/2/6 = 0x46；byte2: bits 17,19→bit1/3 = 0x0A）。
  注意：**0186/0187 都不打印 payload**，这是按代码算的，不是从日志抄的。真实值取决于手机运行的镜像是否就是这份源码（应一致）。
  调用者：每次上电/状态变化 `configd` 与 `wifid` 都会取（w17 11 次、w18 11 次；首 caller 是 configd，随后 wifid；`wifianalyticsd`/`wifivelocityd` 也取）。
- **set 383，4104 字节，永远 REFUSED**：4104 = 8 + 4096，看起来像固定头 + 4 KB blob。**未能确认它对应哪个 Apple80211 IOC**；iphont main 同样没有 `case 383`，其手机可正常 join ⇒ 非阻塞。若 0187 显示某次 WPA 点击后多了新的 set 383，再考虑。
- **set 422 / set 365**：分别 `len 0 value 0` 与 `len 0 value 1`，均无效；iphont main 也没有。非阻塞。
- **get 96（req_len 0）/ 97（req_len 16）**：很可能是 VIRTUAL_IF_ROLE / PARENT（题设名），当前 default 拒绝；iphont main 也未处理。**不要先补**。
- **get 115（1288 字节）**：未知，几乎一定不是 join 必需（iphont main 未处理）。
- **get 51 / set 51（3 字节）**：COUNTRY_CODE，全 REFUSED；iphont main 未处理 ⇒ 当前不阻塞。若以后要补，长度 3 像 3 字符国家码（如 "US\0"），但协议结构/`req_len` 语义需再查，不凭猜。
- **get 19 (POWER)** 返回 24 字节（version, radios, state[4] 之类）；`get 15 OP_MODE` 答回 4 字节（值 1=STA）；`get 13 STATE` 4 字节；`get 254` / `get 27` / `get 207` 频道类都被回答。
- w17/w18 的 `get 11` 请求都是 1164 字节（`sizeof(struct apple80211_scan_result)`）；每轮扫描后 wifid 会连发多次 get 11（w18 尾部连续 8 次），把每个 BSS 逐个取走。

### 1.4 唯一一次 open join（w18 L6190–L6197）

```
apple80211: the station says: the link, 0
apple80211: the station says, past the 200: the link, 0
apple80211: wifid 20 (JOIN) sets, value 0, 592 bytes (a join: a name of 32 bytes, any access point, authentication 0x1/0, a key of 0 bytes of kind 0): answered
lx: a network without WPA2 and a passphrase is asked for: that is not built
apple80211: the station says: a join is over, 45
apple80211: the station says, past the 200: a join is over, 45
```

- open 网络的 set 20 `answered` 是因为 `hakios_sta_ask_join()` 只把请求排进 lx，随后 lx 异步回 `ETIMEDOUT/EOPNOTSUPP`→join 事件 45。之后 0186 因 800 上限看不到 `get 21`。
- w17 L10142–L10143 尾部和上面一致，只是缺少 set 20 行（见 §1.1 的解释）。
- 对比 WPA 密码网络：点加入后**完全没有 set 20**（parent 0186 诊断），所以拒绝发生在到达 ioctl 之前——即框架 / WiFiKit / wifid 的用户态层。

---

## 2. `hakios.apple80211.c` 与 iOS 16 / iphont 的差异

（行号指 `/root/work/w3/xnu/bsd/dev/hakios.apple80211.c`，共 762 行；与 iphont release `779c9d0438` 基本同源。）

### 2.1 已实现 / 未实现的 get、set

- `get()` 只处理：43/44（驱动名）、12、19、15、27/254、207、21、11、13、1、9、4、16、103、2；其余 default `EOPNOTSUPP`。
  所以 5,6,8,14,17,18,25,29,51,57,96,97,106,115 全 REFUSED；docs 里那些“REFUSED”就是这里来的，**不是错误**。
- `set()` 只处理 20 (JOIN)、22 (leave)、19 (power)、10 (scan)；其余 default `EOPNOTSUPP`（51/383/422/365/25 等）。
- 未实现的 set 51/383/… 与 get 51/96/97/115 在 iphont main 中**同样未实现**，但 iphont 真机能 join ⇒ 不要被 REFUSED 行误导。

### 2.2 CARD_CAPABILITIES（get 12）—— 位域对照

现状（L301–L317）：

```c
uint8_t bits[13] = { 0 };
static const uint8_t has[] = { 2, 3, 6, 9, 10, 14, 17, 19 };
for (unsigned i = 0; i < sizeof(has); i++)
        bits[has[i] / 8] |= (uint8_t)(1u << (has[i] % 8));
```

- 返回 13 字节（`bits` 按位号展开）。源码注释说：框架传进来的缓冲区从旧 header 的 version word 之后开始，所以是纯 bits、没有 version 字段；这段来自 iphont 早期提交（把旧的“4 字节 version + capabilities[]”结构改成 13 字节 bits）。**本仓库没有 apple80211_var.h，位含义未在树内逐位核对**；此处按 iphont main 的注释 + 现有源码注释。
- 现有 8 位按注释覆盖：AES, AES-CCM, power management, short slot, short preamble, WPA2, WME, short guard interval 20MHz。
- **iphont main（`5da6d1bf22`，2026-10-26）改为**：
  ```c
  static const uint8_t has[] = { 1, 2, 3, 6, 9, 10, 12, 14, 17, 19, 52, 75 };
  ```
  注释原文要点：TKIP、Michael；*“without TKIP it builds none for a ‘mixed’ network, TKIP to everybody (-3903 before the ASSOCIATE: its group cipher is one the card cannot do)”*；PMF=52（80211W_ENABLED），SAE=75（`Apple80211IsAuthSelAllowed` 对 AKM 8 需要）；不含 FT(33)。
  对应 13 字节为 `4E 56 0A 00 00 00 10 00 00 08 00 00 00`（bit1→0x02、bit12→0x10、bit52→byte6 0x10、bit75→byte9 0x08）。
- 历史（iphont release `779c9d0438` = 我们这份）在纯 WPA2-PSK 上已能工作；**缺 1/12 只会在 mixed (WPA/WPA2 TKIP) 网络暴露**——这与“`WPA/WPA2 (TKIP)` 网络不调 join、而纯开放网络能调”完全对应。
- 我们的驱动目前只支持 CCMP pairwise + CCMP group（见 §2.4）。是否照抄 bit 52/75：**先不要**；最小修复只加 1/12，避免向框架声称支持 PMF/SAE 后又拒。若加 1/12 后仍卡，再试对齐 iphont main 全 12 位。
- 旧的 itlwm `apple80211_capability_data` 是带 version 头的结构；iOS 16.5 framework 传入偏移不同，不能直接套 itlwm 原始结构体。此点以 iphont 的实测提交为准（未在本次重新跑 itlwm 对照）。

### 2.3 `give_network()`（get 11）的 elements 截断 / room 问题

```c
/* L248 */ unsigned room = sizeof(result->elements);
/* L254 */ if (request->req_len >= sizeof(*result) && copyin(request->req_data, result, offsetof(...elements)) == 0
/*          */     && result->elements_length < room) room = result->elements_length;
/* L268 */ result->elements_length = (uint16_t)(bss->elements_length <= room ? bss->elements_length : 0);
```

- 调用方在 `apple80211_scan_result.elements_length` 里传入它的 room（请求格式是完整的 1164 字节 struct；`req_len` 恒 1164，看不出 room 大小）。
- 若 `room < bss->elements_length`，当前代码把 elements 长度写成 **0** 并 `memcpy(..., 0)`——框架既看不到 RSN，也就 “builds no join”。这是全有或全无。
- iphont main 的 `elements_for_ios()`（其 main L249 附近）改成：按 IE 顺序只拷贝**完整的**前缀，直到 room 用完：
  ```c
  for (at = 0; at + 2 <= length && at + 2 + in[at + 1] <= length
           && written + 2 + in[at + 1] <= room; at += 2 + in[at + 1]) {
      memcpy(out + written, in + at, 2 + in[at + 1]);
      written += 2 + in[at + 1];
  }
  ```
  并对 `room` 为 0 / 被截断有 `room_least` / `elements_cut` 诊断。iphont main 靠这个修过“frame 看不到 RSN”的问题。
- 我们无法从 0186 日志知道 wifid 传入的 `elements_length`（room）是多少：**需要 0187 后加一条小打印或直接打上该修复验证**。
- 另外两个与 join 有关的点：`result->version = 1`；`capability` 原样从 bss 拿；`rates` 从 IE 1/50 算（应无大碍）。

### 2.4 `lx_80211.c` 侧的安全策略（决定修复能不能真连上）

- `protection()`（L1335）：找 RSN IE(48)；要求 group cipher = 4 (CCMP)，pairwise 列表含 CCMP(4)，AKM 列表含 PSK(2)，不要求 PMF。
  L1365：`if (*group_cipher != 4) return "it ciphers frames to everybody with something other than CCMP (TKIP, for old stations), which is not done here";`
  → **若 CMCC-zNP4 的 RSN group cipher 是 TKIP，补 get 12 后 set 20 会被 lx 拒。**
  → 若 AP 是 WPA2 但 group CCMP（“混合”仅指 WPA1 兼容 IE），则补 get 12 后可过。
- `key_set()`（L1381）只装 CCMP：`conf->cipher = WLAN_CIPHER_SUITE_CCMP; keylen=16`（L1390 附近）。
- 没有 RSN 且 capability&0x10 → “protected by something older than WPA2”；完全没有 RSN → “open network is not joined by this”；没有 PSK AKM → 拒绝。最后 L1590 明文 “a network without WPA2 and a passphrase is asked for: that is not built” 就是 open join 的 ENOTSUP。
- 从 w17/w18 的 `lx: heard:` 行只能看到 `CMCC-zNP4` 被标 `RSN`（2.4G ch3 BSSID `08:aa:89:b9:6e:ac`，5G ch153 `08:aa:89:b9:6e:ad`），**日志不含 RSN IE hex**；需要另外办法确认 group cipher（见 §6）。
- iphont `5da6d1bf22` 已加 TKIP 组密钥支持：`protection()` 允许 group 2/4，group 2 时 group key 用 32 字节（TKIP，TX MIC key = key+24、RX MIC key = key+16），常量 `IEEE80211_TKIP_IV_LEN/ICV_LEN`；pairwise 仍只 CCMP。另 `3bd0605c98` 补了 `linuxkpi_ieee80211_get_tid()` 以支持 ath11k 的 TKIP MIC header。移植是第二阶段、工作量中等；**先做 get 12 + elements，然后用日志确认是否真需要**。

### 2.5 JOIN 解码（set 20）——若 0187 显示进了 set 20，看这几处

`set_join()`（L515）：
- `req_len < offsetof(apple80211_assoc, rest)`（592）→ EINVAL；`struct apple80211_assoc` 全长 592，`_Static_assert` 在内核编译时已保证。
- 只复制 `offsetof(apple80211_assoc, rest)`（592）到内核结构；`rest[0x250-0x88]`（RSN element 等）**不使用**。
- 安全映射：`key_length == 0` → OPEN；`key_cipher == 10`（`CIPHER_PASSPHRASE`）且 8≤len≤63 → WPA2_PSK，存 passphrase；`key_cipher == 6`（`CIPHER_PMK`）且 len==32 → WPA2_PSK，存 PMK；否则 EINVAL。
- 忽略 `auth_lower/auth_upper`；`mode` 也没校验（靠框架填）。
- 所以正常 WPA2 密码 join 应该带 `key bytes kind 10`，会被接受。**如果 0187 显示 kind 不是 10/6，或 key_length 为 0（被误当 open），才需要改 set_join。**
- 0186 的 0187 日志里 “a join: … authentication 0x…/0x…” 会直接显示这些字段，务必记录。

---

## 3. wifid 反汇编（`/root/work/wifid.dis`，~37.5 万行；二进制 2,606,496 B，基址 0x100000000）

> 符号被 strip：`llvm-nm` 没有任何本地/导出函数名，只有 import。下面的“函数名”来自字符串/日志字面量或我按调用关系命名，地址才是硬证据。

### 3.1 调用 Apple80211Associate / AssociateAsync 的位置

| 地址 | 说明 |
|---|---|
| `0x100052eec` | 在函数/区域 `0x100052c00–0x100052fe0` 内调用 `Apple80211AssociateAsync`；附近（0x10005266c 开始）有字符串 `__WiFiDeviceAssociateLowLevel`。 |
| `0x10014c830` / `0x10014c884` | 另一函数（`0x10014c7f8` 起）分别调用 `Apple80211AssociateAsync` 和 `Apple80211Associate`；`0x10014a7dc` 取类对象；`self+0x10` 是 handle；有 500 ms 间隔的重试。 |
| XPC 入口 | `_wifi_device_assoc_async` @ `0x1000c4a00`：entitlement 检查（0x100040d44）→ 从 x21/w22 解 SSID（0x10003f754）、从 x24 解字典（0x1000a4d68）；日志 `Async association requested by %@`；`0x100040f30(client)` 返回标志，bit1 已置则 `Already associating, will not queue request.` 并回 error 0x25；否则调 `0x1000e09ec`/`0x1000e09a8` 再调 `0x1000f0614`（manager AssociateAsync）。失败打 `Error returned by Associate Async %d`。 |
| 管理层 | `__WiFiDeviceManagerAssociateAsync` 估计 @ `0x1000f0614`：mode 0x3f0（Preferences 路径）、全局 `[0x100251038]`、策略/运营商包检查；返回 -0xf5a/-0xf3c/0x1090 等；在 `0x1000f1554` 调 `0x10005266c` 包装，再进低层。 |
| 低层 | `0x10005266c` → `0x1000526f8`（低层 async 命令）→ `0x100052eec` 实际 `Apple80211AssociateAsync`；WAPI 禁用分支返回值 `-0xf3f`（0x100052848）。 |

- **在 wifid 里没找到“WPA/TKIP 混合”导致 join 直接失败的明确分支**（没有 TKIP 字符串附近的条件跳转可定位）；`-0xf3f` 在 wifid.dis 中出现 31 次，是通用“不支持/失败”类返回，WAPI 分支只是其中一处。**不敢把某个 `-0xf3f` 指认为本次原因。**
- 框架在调用 `Apple80211AssociateAsync` 前就拒（`-3903`）时，以上 `0x100052eec` / `0x10014c830` 都不会执行——这正好解释 0186 看不到 set 20。`-3903` 的正面证据是 iphont 提交注释（“before the ASSOCIATE”），不是我们动态抓到的。
- `-3903` 是 IO80211/WiFiKit 一类的通用错误码（0xFFFFF0C1）；社区里未改好的 hackintosh 也见过 IO80211 用 -3903 拒 scan/assoc，故它本身并非 TKIP 专用——但 `5da6d1bf22` 明确把它和“mixed 网络+缺 TKIP 能力位”联系起来。

### 3.2 "Unable to join …" 文案的 xref（不在 wifid）

- 在 wifid 全部字符串里搜 `channels in use` / `Unable to join` / `several other nearby`：**无**。`wifi_join_failure` 之类日志字符串有，但不是这条系统弹窗。
- 文案在 **WiFiKit.framework**（dyld cache 提取镜像 0x1f574d000，字符串在 0x20e2a6cc0 等）：
  - `WFDiagnosticsResultItemCongestion`：方法 `initWithResults:` 0x1f57845ac，标题 setter 0x1f57848bc，引用的 CFString：`0x20e2a6cc0`（`..._CH` 中文）与 `0x20e2a6ce0`（英文）→ “This network is operating on Wi-Fi channels in use by several other nearby networks.” 这一类。
  - `-[WFErrorContext _userInfoForAssociationError:networkName:]` @ 0x1f57a1490：按 association error code（跳转表 0x1f57d6ce4）挑 alert title/body；附近 keys：`kWFLocAssociationFailureAlertTitle`、`kWFLocAccessPointWeakAlertBody`、`kWFLocAssociationPasswordFailureAlertTitle` 等。
  - `WFDiagnosticsManager`：`_joinFailureDiagnosticsResultFromW5Results:` 0x1f579f164、`runJoinFailureDiagnosticsFor:withUpdate:result:` 0x1f579fa8c、`joinFailureTestRequestsFor:` 0x1f579ef88 — **join 失败之后**才跑诊断并填 result item。
  - `WFNetworkListController`：`_handleAssociationError:network:profile:securityMode:associationContext:` 0x1f576a11c、`_presentErrorContext:` 0x1f576efc4；`WFAssociationContext initWithNetwork:` 0x1f5798a70；`_associateToUserSuppliedNetwork:` 0x1f5768f88、`_associateToNetwork:profile:` 0x1f5766cb8。
- **结论**：这条 “channels in use …” 是关联失败后的 **诊断解释**（从扫描结果里得出“信道拥挤”的 item），不是 join 的前置条件/错误码。把它当根因会走偏。真正错误码是关联失败返回的那个（我们推测/待证 `-3903`）；0178/0187 日志无法直接看到 WiFiKit 的返回值——需要用户态日志（syslog）或额外内核打印；本任务不碰手机。
- 未完成：`_userInfoForAssociationError` 中哪个 error code 会拼上 Congestion 文案的完整 switch 还原（跳转表值未逐个解）；不影响“补 TKIP 能力位 / 修 elements 截断”的方向。

---

## 4. 修复提案（按优先级）

### P0（首选，最小）：在 get 12 补 TKIP + Michael 两位

`/root/work/w3/xnu/bsd/dev/hakios.apple80211.c`，get case 12（约 L310）：

```c
-       static const uint8_t has[] = { 2, 3, 6, 9, 10, 14, 17, 19 };
+       /* 1: TKIP, 12: Michael — 没有它们，framework 对 mixed (WPA/WPA2 TKIP) 网络
+        * 在 Apple80211Associate 之前就以 -3903 拒绝（iphont 5da6d1bf22 注释）。 */
+       static const uint8_t has[] = { 1, 2, 3, 6, 9, 10, 12, 14, 17, 19 };
```

返回变为 `4E 56 0A 00 00 00 00 00 00 00 00 00 00`。这是 iphont 真机验证过的方向；先不照抄 52/75（PMF/SAE 我们未做）。

- 若补完仍无 set 20（0187 验证），再做一步试验：对齐 iphont main 的完整 `{1,2,3,6,9,10,12,14,17,19,52,75}`（多 PMF、SAE 位）；同时注意若 AP/框架因此选 PMF/SAE，我们 lx 还不支持，可能换一种失败。故先小步。

### P1（同时做，独立成修）：`give_network()` 用完整 IE 前缀填充 elements

在 `hakios.apple80211.c` 里加 `elements_for_ios()`（照 iphont main L249 的逻辑，见 §2.3），将 L268 的：

```c
result->elements_length = (uint16_t)(bss->elements_length <= room ? bss->elements_length : 0);
memcpy(result->elements, bss->elements, result->elements_length);
```

改为 `elements_for_ios(result->elements, room, bss->elements, bss->elements_length)` 的结果，并 `memcpy(..., result->elements_length)`。
- 若想先定位：加一行 `printf("apple80211: scan %.*s elements %u room %u\n", ...)`，在 get 11 时打印 `room` 与 bss length，确认 wifid 给的 room 是否真的小。**0186/0187 都不打印 room。**
- 这个修复即使不是本次根因也无害（只多给完整 IE，不会多给垃圾）。

### P2（仅在 P0/P1 后 set 20 出现、且 lx 报 TKIP 时）：移植 TKIP

- 从 iphont `5da6d1bf22` 取 `protection()` 的 group cipher 2/4 支持、group key 32 字节/TKIP MIC 处理，以及 `3bd0605c98` 的 `linuxkpi_ieee80211_get_tid()`。涉及 `lx_80211.c`（及 `hk_wifi`/`linuxkpi` 的对应 bit），改动大于 P0/P1。
- 若 0187 + lx 日志显示 AP 的 group 实际是 CCMP，则跳过。

### P3（不要先做）：补 51/96/97/115/383/422/365 等 unknown get/set

- iphont main 全都没实现且能连 WPA2；先放着。只有在 0187 显示 WPA 点击后最后一条请求是这些之一、且没有 set 20 时，再按顺序补。若补 COUNTRY_CODE：先查清 3 字节结构的语义（如 "US\0"）再写，否则宁可不答。

### P4（后续，可选）：open 网络 join

- `lx_80211.c` 目前对无 RSN 的 open 网络直接拒（L1590 "a network without WPA2 and a passphrase is asked for: that is not built"）；`hakios.apple80211.c` 的 `set_join` 已能把 `key_length==0` 映射为 OPEN 并送下去。
- 对本次 WPA 网络**不需要**。若要支持，要在 lx 增加 open 关联配置（auth=OPEN，无密钥，跳过 EAPOL）并在 join 状态机里完成；属独立工作项。

---

## 5. 0187（m7c9.img）到位后的验证步骤

1. 开机进桌面、Wi-Fi 扫描列表出现后，保存完整串口日志（新 `serial-root29w*.txt`）。
2. 先保证以前没溢出的 800 条被记录（0187 后半段持续打印 set 与非常规 get）。**做一次控制组**：点开放网络（应当看到 `apple80211: wifid sets 20 (JOIN) … key of 0 bytes of kind 0` + `lx: a network without WPA2…`），确认 0187 的 set 打印工作。
3. 点 CMCC-zNP4、输入密码、点「加入」，等待弹窗后停止。抓日志并看：
   ```
   wsl -e bash -lc "grep -a 'apple80211:' serial-….txt | tail -80"
   ```
4. **看什么、怎么判读**（按发生顺序）：
   - `apple80211: wifid gets 12 (CARD_CAPABILITIES), value 0, 13 bytes: answered`：WPA 点击前后是否随 `set 19`/`get 19`/scan 出现；**总会出现**（之前 11 次）。它只打长度，不反映位内容。所以“看到 get 12 answered”不能证明它内部正确，位内容要按 P0 改。
   - **期望（P0 生效后）**：出现
     `apple80211: wifid sets 20 (JOIN), value 0, 592 bytes (a join: a name of N bytes, a given access point, authentication 0x?/0x?, a key of N bytes of kind 10): …`
     注意 0187 对 `said>=800` 的 set 会在“JOIN 特判”与“post-800”各打一次（同一次请求两行，正常）。其中 **kind 应为 10（passphrase）**、key 长度 8–63；若 kind=6 长度 32 也 OK（PMK）。若 `kind` 别的值 → `set_join` 会 EINVAL，0187 行尾会 `error 22`，届时改 set_join 的密钥类型判断。
   - **期望（P0 生效后、TKIP group 的情况）**：set 20 后紧接着 `lx: it ciphers frames to everybody with something other than CCMP (TKIP, for old stations), which is not done here`（或类似）；随后 `join is over, 45`。→ 做 P2。若 `lx` 没报 group 错、而是开始做握手（看后续 lx 行/event 4 等），说明 AP group 是 CCMP，可直接测连上。
   - **若点击后仍然没有 set 20**：在 0187 里找 **点击时刻之后、最后一个非洪水请求**。可忽略 `get 11/103/254/27`（post-800 仍不打印）；关注是否有新的 `get 12`、`get 51`、`get 96/97/115`、`get 4`、`get 21`、`set 51/383/422/365/22`，以及它们的 answered/REFUSED/error。若最后一条是 `get 12` 或没有任何新 ioctl → 说明仍在框架层被拒（P0 位没起作用或还有别的检查，再对齐 iphont main 的 52/75）；若最后出现的是未知 get/set，则按 §4 P3 逐个补。
   - 0187 不能显示 wifid 日志（`Failed to join…` 等走 syslog），只能显示 ioctl 层；弹窗后如果没有任何新 ioctl，就只能靠“是否出现 set 20”来判。
5. **额外小诊断（可选，0188 或用现成 0187 源码加两行）**：
   - 在 `give_network()` 打 `room` 与 `bss->elements_length`，确认 P1 的 room 是否为 0/偏小；顺手 `printf` 第一个 RSN IE 的 group cipher 字节（或整个 IE 前 20 字节），确认 CMCC-zNP4 的 group 是 TKIP 还是 CCMP。
   - 如果 0187 的 post-800 把 `get 11` 过滤掉导致看不到 WPA 点击前最后一次扫描结果，可临时将 get 11 也打印（或打 `get 11` 的计数），但通常不需要。
6. **对照判定表**：

| 0187 观察 | 结论/下一步 |
|---|---|
| WPA 点击后无 set 20，最后是 get 12 / 无新请求 | P0 未发生作用或还有框架层检查；试 iphont main 全 12 位 has（含 52/75），或查是否未烧到新 kernel |
| 有 set 20，key kind != 10/6 或 key len=0 | set_join 的密钥类型/长度判断 vs wifid payload 不一致；按行内 `authentication`/`kind` 调整 |
| set 20 后 lx 报 "group cipher other than CCMP" | AP group=TKIP ⇒ 做 P2（TKIP lx 移植） |
| set 20 后 lx 正常握手，出现 link 事件/`get 21` | 已连上；后续测 get 21/103/4 值与实际 IP/DHCP |
| 点击后出现之前没见过的 get/set（96/97/115/51/383 等）且无 20 | 按出现的类型补该 get/set（优先级按出现顺序） |

---

## 6. 待核实项 / 开放问题

- [ ] CMCC-zNP4 的 RSN IE 实际 group cipher：TKIP 还是 CCMP？需要扫描结果 IE 的 hexdump（wo 日志只有 `RSN` 标签），或从路由器/手机侧确认。决定 P2 是否必须。
- [ ] wifid 给 get 11 传入的 `apple80211_scan_result.elements_length`（room）到底是多少？当前日志看不出。需要 P1 的打印或直接打 P1 看 0187 后是否出现 set 20。
- [ ] “WPA/WPA2 (TKIP) is not considered secure” 的标签是由扫描 IE 生成，还是受我们 `get 12` 能力位影响（iphont 提交注释暗示扫描/组播。未有 WiFiKit xref 全套证明）。
- [ ] `-3903` 在 WiFiKit 中具体产生点（`Apple80211IsAuthSelAllowed`/building join 前后）：iphont 注释是证据；本机未动态抓。
- [ ] wifid 是否在 `_wifi_device_assoc_async` 之前（即 WiFiKit/WFNetworkListController）就拒绝；0187 只能看 ioctl 到没到，分不清两者。
- [ ] 42? 无。`set 383`/`422`/`365`/`get 115` 等号段具体定义的 Apple80211 IOC 名：未在本地 header/在线开源中找到；按 iphont main 同样忽略处理，暂定非阻塞。
- [ ] `has[]` 位定义未逐位对照 itlwm/Apple80211 旧头（本地无 `apple80211_var.h`）；目前依据 iphont main 注释 + 原源码注释。
- [ ] 后续要补 open join（lx）和 TKIP（lx）的工时估算未做。

---

## 7. 复现材料 / 出处

- 日志请求统计脚本思路：`apple80211: (\S+) (gets|sets) (\d+) \(([^)]*)\)` 全文 regex；工作脚本在 `%TEMP%/cnt2.py`、`outc.py`（`C:\Users\Elysia\AppData\Local\Temp\`）；源码副本也在此 Temp（`hakios.apple80211.c`、`lx_80211.c`、`hakios.sta.c` 等，原文件见上路径）。WSL 临时目录 `/tmp` 会被清，故 scratch 放在 Windows Temp。
- 关键文件行号（原文件）：
  - `hakios.apple80211.c`: get 12 → L301–317（`has[]` L310）；`give_network` L244–291（all-or-nothing L268）；`set_join` L515–573；`set` case 20 L574–575；0186/0187 日志块 L734–760；`get 21` 处理在 get 里。
  - `lx_80211.c`: `protection()` L1335–1375（TKIP 拒：L1365）；`key_set()` L1381（CCMP only L1390 附近）；open join 拒：L1590。
  - `wifid`: `Apple80211AssociateAsync` 调用 0x100052eec / 0x10014c830；`Apple80211Associate` 0x10014c884；XPC `_wifi_device_assoc_async` 0x1000c4a00；manager 0x1000f0614；low-level 0x10005266c。
- 外部参考（2026-12-30 查）：
  - iphont `5da6d1bf2223c4fa6ef6090d35e5b6785c456e36` “kernel, loader, tools: Edge scheduler and performance controller, power/GPU/display, Wi-Fi SAE/MHI, iphont agent”: <https://git.haxi0.com/haxi0/iphont/commit/5da6d1bf2223c4fa6ef6090d35e5b6785c456e36>（CARD_CAPABILITIES has[]、elements_for_ios、set_join private addr/akm 等）。旧版 release `779c9d0438` 与本文之前分析的 `2ad4bb3ee7`（Settings 显示 Wi-Fi）也相关。
  - iphont `3bd0605c98`：`linuxkpi_ieee80211_get_tid()`（ath11k dp_rx 的 TKIP MIC header 需要）。
  - itlwm AirportSTAIOCTL.cpp（Apple80211 请求号参考）：<https://github.com/shujunqiao/itlwm/blob/master/AirportItlwm/AirportSTAIOCTL.cpp>（旧式 `apple80211_capability_data` 带 version，结构不能直接照搬到 iOS 16.5 的 13 字节；仅参考请求号/语义）。
  - iphont README 曾记录：真机 Settings 选网络+密码后出勾、错密码出错密码提示（release 版、WPA2-PSK；无 open/WPA3）。
- 本次未做：未改任何源码、未构建、未跑手机、未用 0187 实测；上面所有修复均待主代理在 kernel（m7c9/0187 或后续）上验证。
