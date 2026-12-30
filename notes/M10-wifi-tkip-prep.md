# M10 Wi-Fi：TKIP 组密钥准备（0189 草稿，未应用、未实测）

- 日期：2026-12-30 18:20 CST
- 性质：**只读研究 + 一份 notes + 一份未提交的草稿 patch**。没有改 `/root/work/w3` 源树，没有在 w3 里编译，没有碰手机/CI，没有 commit。
- 前置：**0188 尚未真机验证**（`set 20` 还没在日志里出现过）。0189 **只有在 0188 实测后，lx 明确报 AP 的 RSN group cipher 是 TKIP 时才出**；若 AP 的 group cipher 是 CCMP（4），0189 不是当前修复，不要当“顺手带上”的补丁。
- 草稿：`.tmp/draft-0189-wifi-tkip.patch`（391 行 / 14,295 B；4 个现有文件 + 1 个新头文件）。
- 证据/工作目录：`.tmp/iphont/`（上游两份提交的 patch/diff/JSON/逐文件 diff）、`.tmp/w3orig/`（本地原件拷贝）、`.tmp/w3cand/`（应用后候选树）、`.tmp/patchcheck/`（从原件应用草稿的校验树）、`.tmp/objcheck/`（候选编译产物）、`.tmp/compilecheck.sh`、`.tmp/compilecheck_dp.sh`。
- 相关：`notes/M10-wifi-join-userspace.md` §2.4（能力位/TKIP）、§4（P2：TKIP 组密码）、§7（iphont 提交）。

## 0. 结论（先看这几条）

1. **两份上游提交都拿到了**（按题给 sha 从 `github.com/haxi0/iphont` 取到 `.patch`/`.diff`/API JSON；sha 与题给一致，内容哈希即身份；任务给的 `git.haxi0.com/haxi0/iphont` 即同一项目）：
   - `5da6d1bf2223c4fa6ef6090d35e5b6785c456e36`，作者日期 2026-10-26T05:32:22+03:00，*kernel, loader, tools: Edge scheduler and performance controller, power/GPU/display, Wi-Fi SAE/MHI, iphont agent*；parent `60813f26448a416c26928dccb0ecb0a7160f00b9`；83 个 diff 文件，其中 TKIP 相关就是我们需要的 lx 几个 + `xnu/.../hk_apple80211.c` 的注释/能力位（TKIP/Michael 两位 0188 已补；52/75 是别的项，不属 0189）。
   - `3bd0605c9836fa700346169e767c535acfa5995c`，作者日期 2026-10-27T03:54:20+03:00，*wifi/lx: linuxkpi_ieee80211_get_tid(), which ath11k's dp_rx.c needs for the TKIP MIC header*；parent `dfc20fb9ca6ccf24380f91641e2f0ba04a2dd588`。**不是 5da 的子提交**，是独立的一处链接修复；只改 `wifi/lx/src/lx_80211.c` +16 行。
2. **草稿完成**，5 个文件、391 行：`lx_80211.c`、`lx_wpa.c`、`lx_wpa.h`、`lx_base.c`，新增 `wifi/lx/include/crypto/hash.h`。已做三件离线验证（未写 w3）：
   - `patch --dry-run` 对本地原件 5 处全过；从原件应用得到 `patchcheck`，与手工候选 `w3cand` `diff -r` 完全一致。
   - 用候选树编译 `lx_wpa.c` / `lx_80211.c` / `lx_base.c` 全成功；`lx_wpa.o` 定义 `_lx_wpa_michael_*`，`lx_base.o` 定义 6 个 `_crypto_*`，`lx_80211.o` 定义 `_linuxkpi_ieee80211_get_tid`。
   - 用候选 include（顺序在旧 LinuxKPI 头之前）重编真实 `ath11k_dp_rx.c`、`dp.c` 成功；新 `dp_rx.o` 出现 7 个新未定义符号（`crypto_alloc_shash/free_shash/shash_setkey/init/update/final` + `linuxkpi_ieee80211_get_tid`），旧 `dp_rx.o` 这 7 个全没有；新 `dp.o` 出现 `_crypto_free_shash`，旧 `dp.o` 一个 crypto 引用都没有。**结论：新 `crypto/hash.h` 让 dp_rx 的 TKIP 校验路径“活”了下来；旧对象里它是被编译掉的。**
3. **最关键的两个坑（不是代码逻辑，而是对象生命周期）**：
   - **必须删掉旧的 `ath11k_dp_rx.o` 和 `ath11k_dp.o` 再跑 `mk-ath11k.sh`**。它们的 `.d` 依赖里只有旧路径 `$S/compat/linuxkpi/common/include/crypto/hash.h`；新加的 `wifi/lx/include/crypto/hash.h` 是 include 路径前面的“影子文件”，不在旧 `.d` 里，`compile()` 的 `find $(cat .d) "$0" -newer obj` 看不到它 → 增量构建会“成功”但继续链接旧 dp_rx，TKIP 组帧仍然过不了。
   - **CI 用的是仓库里的 `xnu/prebuilt/ath11k-apollo.o`，不重建 lx**（`.github/workflows/xnu.yml:78` 的 `HAKIOS_OBJECTS: ${{ github.workspace }}/xnu/prebuilt/ath11k-apollo.o`；本地 `xnu-build.sh` 会在 `xnu-deps/build/ath11k-apollo/out/ath11k-apollo.o` 存在时用它）。本机 out 与仓库 prebuilt **同大小（759,792 B）但 MD5 不同**（见 §6）——0189 重编后必须把新 out 复制进仓库 prebuilt 一起提交，不能假定相等。
4. **改法范围**：只做“组密码为 TKIP 的 WPA2-PSK（pairwise 仍 CCMP）”这一条最小通路：`protection` 收 TKIP 组密码、`group_cipher` 记入 radio、`key_set` 装 32 字节 TKIP key（TX/RX MIC 对调）、组密钥长度校验、Michael 实现 + `crypto/hash.h`、RX `RX_FLAG_MMIC_ERROR` 丢弃并打印新行、`get_tid` 链接修复。**不含** 5da 的 SAE/MFP/IGTK/TKIP countermeasures/TX MIC 生成等；原因见 §4。
5. **对现有 CCMP/WPA2 的影响**：组密码为 4 的 AP 走原分支，`cipher`/`keylen`/`iv_len`/`icv_len`/key 拷贝、deauth、rekey 结果都与原来一致；仅分配从 `sizeof(conf)+16` 变成 `+32`（无行为影响）、多一个 `radio->group_cipher=4` 赋值、key_drop 清零长度改为 `keylen`（CCMP 仍是 16）。RX 新分支只在 `RX_FLAG_MMIC_ERROR` 置位时触发（CCMP 不会置该位）。`lx_wpa.c` 只有新增函数；`lx_wpa.h` 只在 `#endif` 前加声明；`lx_base.c` 只在末尾追加。详见 §5。
6. **工作量**：上游取证/比对与草稿已完成（本轮约 25 分钟）。若 0188 实测触发 0189：应用+删对象重编+链接验证 ≈0.5–1 h；提交 prebuilt/notes ≈15 min；真机一轮（刷机+抓日志+分析）≈1–2 h。**触发后总计约 2–3.5 h**，风险中低；不需要改 wifid/用户态、不需要新系统调用或框架兼容层。

## 1. 上游证据：5da6d1bf 与 3bd0605c98

### 1.1 文件与取得方式

- `.tmp/iphont/5da6d1bf2223c4fa6ef6090d35e5b6785c456e36.patch` / `.diff`
- `.tmp/iphont/3bd0605c98.patch` / `.diff`（3bd 的完整 sha 见 JSON）
- `.tmp/iphont/commit-5da6.json`、`commit-3bd0.json`（GitHub API 返回）
- `.tmp/iphont/files/`（按文件拆开的 83 个 diff；`wifi_lx_src_lx_80211.c.diff` 等）、`.tmp/iphont/raw/`（上游 raw 文件，如 `lx_80211.c`、`lx_wpa.c`、`lx_wpa.h`、`lx_base.c`、`wifi/lx/include/crypto/hash.h`）。

上游 5da 中与 TKIP 有关的文件（`grep -liE 'tkip|michael|group_cipher|group cipher' files/*.diff` 的全部结果）：

| 文件 | 与 TKIP 的关系 | 0189 是否采用 |
|---|---|---|
| `wifi/lx/src/lx_80211.c` | group cipher 2 放行、`group_cipher` 字段、key_set TKIP、RX MMIC、countermeasures | 取最小子集（§3） |
| `wifi/lx/src/lx_wpa.c` | Michael 三函数 | 全取（+59 行） |
| `wifi/lx/src/lx_wpa.h` | `struct lx_michael` + 三函数声明（另有 SAE/IGTK 字段，未取） | 取 Michael 部分（+14 行） |
| `wifi/lx/src/lx_base.c` | `crypto_shash_*` 六函数 + `<crypto/hash.h>`、`<linux/cpu.h>` | 取六函数（本地旧树末尾追加） |
| `wifi/lx/include/crypto/hash.h` | 新文件，42 行；`crypto_shash`/`shash_desc`/`SHASH_DESC_ON_STACK`/`shash_desc_zero` | 全取（新建） |
| `xnu/files/bsd/dev/hk_apple80211.c` | 只有注释 + `has[]` 能力位提到 TKIP/Michael（以及 52/75 等）；TKIP/Michael 两位 0188 已补 | 不需要：无 TKIP 功能改动；0189 不改 xnu 源文件 |
| `tools/wpa-test/test_sae.c` | 用户态测试程序提到 TKIP | 不适用（WT 测试不在树里） |

### 1.2 3bd0605c98 的全文改动（+16 行）

```
+uint8_t
+linuxkpi_ieee80211_get_tid(struct ieee80211_hdr *hdr, bool nonqos_ok)
+{
+	(void)nonqos_ok;
+
+	if (!ieee80211_is_data_qos(hdr->frame_control))
+		return (IEEE80211_NONQOS_TID);
+	return (ieee80211_get_qos_ctl(hdr)[0] & IEEE80211_QOS_CTL_TID_MASK);
+}
```

插在 `wifi/lx/src/lx_80211.c` 的 `linuxkpi_ieee80211_get_channel()` 之后（上游当时 L427 附近）。commit message 的要点：

- 干净构建链接报 `nothing defines linuxkpi_ieee80211_get_tid`；
- 之所以原来的对象能链接，是旧 `ath11k_dp_rx.o`（2026-10-25 编）早于 crypto 路径变实、编译器把用到 `ieee80211_get_tid()` 的 TKIP 校验路径整个丢掉了（“An object made before that date has the path dropped; a clean build has it back.”）；3bd 把答案按 net80211 `ieee80211_gettid()` 补上；
- 11ac 里只有 QoS 数据帧会用到 `get_tid`（MFP 控制帧不走这里；H-40，不改 `linuxkpi_ieee80211_rx`）。

**本地差异**：本地 LinuxKPI 头里没有 `IEEE80211_NONQOS_TID`（它只在 `$S/net80211/_ieee80211.h:365`，lx 不包含 net80211），但 `net/mac80211.h:723` 有 `IEEE80211_NUM_TIDS = 16`；草稿改用 `IEEE80211_NUM_TIDS` 并在注释里说明等值（也符合 `ieee80211_get_tid()` 对非 QoS 返回 16 的语义）。`ieee80211_get_tid()` 在 `$B/freebsd/sys/compat/linuxkpi/common/include/net/mac80211.h:1479` 是 `return linuxkpi_ieee80211_get_tid(hdr, false);` 的内联，所以 dp_rx 的调用会落到我们的定义。`dp_rx.c:3188`（`ath11k_dp_rx_h_michael_mic`）只在 `ieee80211_is_data_qos(hdr->frame_control)` 时调用 `ieee80211_get_tid(hdr)`；非 QoS 时它的局部 `tid` 初始就是 0。

### 1.3 本地树与上游的差异（为什么不能直接 `git apply`）

- 本地：`/root/work/w3/hakios-apollo/wifi/lx/src/`（与 `/root/work/hakios-apollo/wifi/lx/src/` 同源；本任务是 w3）。
- 本地 `lx_wpa.c`（md5 `6e91fabb4bfe77dd11ee1eda58acfe55`，16,118 B）与 `lx_wpa.h`（md5 `786b7ddaee94f262f7105599a44ffbdc`，2,666 B）**与 5da 的 parent `60813f2` 逐字节相同** → 上游 Michael 段可原样落到本地 L139 后；`lx_wpa.h` 的 Michael 结构/声明可原样加在 L49 `#endif` 前。
- 本地 `lx_80211.c`（md5 `0a5b5fcf3316a3003b459b2766066c81`，79,267 B）与 5da 的 parent 行数相同，差异主要是上游改名（`hk_sta_*`→`hakios_sta_*`、`HAKIOS_STA_ELEMENTS_MOST`、注释等），直接套上游 diff 会上下文失配；且 5da 在该文件的 diff 还夹带 PMF/SAE/countermeasures 等 0189 不要的改动，**不能整段套上游 `lx_80211.c`**。所以草稿按本地代码手工写 9 个最小 hunk（§3）。
- 本地 `lx_base.c`（31,220 B）与 `lx.h`（1,433 B）也与上游不同（上游 parent 的 `lx_base.c` 34,982 B）；因此 `lx_base.c` 不套上游 include 位置/hunk，只在本地末尾追加 6 个函数、在 L41 后加一行 `#include <crypto/hash.h>`；`<linux/cpu.h>` 等不需要（上游为别的东西加的）。
- 本地原本**没有** `wifi/lx/include/crypto/hash.h`，也没有 `crypto_shash` 实现（`find` w3 xnu 也没有 `hash.h`）；`wifi/lx/include` 现有 overlay 只有 `linux/...`、`lx_*.h`、`machine/`、`std*.h`、`sys/`。
- `mk-ath11k.sh` 的 include 顺序：`-I$W/include -I$B/gen -I$S ... -I$S/compat/linuxkpi/common/include`。`$W/include` 中新增 `crypto/hash.h` 后，**所有**包含 `<crypto/hash.h>` 的 ath11k 源都会拿到我们的头（旧 `.d` 显示只有 `dp_rx.c` 与 `dp.c` 两个 TU）；其余驱动文件不受影响。`$W/include/crypto/hash.h` 内 `#include "../../src/lx_wpa.h"` 按头文件自身路径解析，已验证在 dp_rx/dp/lx_base 三种 TU 下都能编译。
- 本地源码指纹（核对用）：`lx_80211.c` 0a5b5fcf…、`lx_wpa.c` 6e91fabb…、`lx_wpa.h` 786b7dda…、`lx_base.c` a3309a30…、`lx.h` 18149272…。

## 2. 当前为什么不行（0188 生效之后、0189 之前）

预期 0188 生效后，若 AP 是 mixed WPA2（pairwise CCMP、group TKIP）：
1. `get 12 CARD_CAPABILITIES` 有 TKIP/Michael 位、`give_network` 带全 elements → iOS/wifid 愿意下发 `set 20 (JOIN)`（这是 0188 的目标，尚无实测）。
2. 到 `lx_80211.c` 的 `station_join()`：`protection()` L1364-1366 对 `*group_cipher != 4` 直接返回
   `"it ciphers frames to everybody with something other than CCMP (TKIP, for old stations), which is not done here"`
   → `station_join` 打 `IT CANNOT BE JOINED: ...` 并返回 `ENOTSUP`，**不会走到 AUTH/ASSOC**。这是 0189 要解的“第二道门”。
3. 即使只把 protection 放行，`key_set()` 只会写 CCMP 的 16 B / iv 8 / icv 8，`radio->wpa.group` 是 32 B 的 TKIP key；并且 `ath11k` 侧：
   - 旧 `crypto/hash.h`（LinuxKPI 的）没有真的 `michael_mic`（inline 返回 NULL/-ENXIO），`dp_rx.c` 的 TKIP MIC 路径在旧对象里被编译掉/始终失败 → 组帧过不了 Michael；
   - 即使补了 hash 实现，干净构建重新编 `dp_rx.c` 后会多出对 `linuxkpi_ieee80211_get_tid` 的未定义引用 → 链接报 `nothing defines`（3bd 描述的现象）；必须同时补 `get_tid`。
4. 因此 **0188 只解决“能发起 JOIN/被 lx 看到”**；0189 解决“lx 愿意加入并把 TKIP 组密钥/校验接上”。只有日志明确是 TKIP 才需要 0189。

## 3. 草稿 `.tmp/draft-0189-wifi-tkip.patch` 逐处说明

格式：本地原件行号 → 改动。补丁头是 `a/wifi/lx/...` 相对 `hackios-apollo/` 根；`patch -p1 -d /root/work/w3/hakios-apollo`。

### 3.1 `wifi/lx/src/lx_80211.c`（9 个 hunk）

1. **`struct lx_radio`（旧 L126–129）**：在 `joined_at` 后加
   `unsigned group_cipher; /* 4 CCMP, 2 TKIP */`。
2. **`linuxkpi_ieee80211_get_channel()` 后（旧 L385 后）**：加 `linuxkpi_ieee80211_get_tid()`（§1.2；`IEEE80211_NUM_TIDS` 代替 `IEEE80211_NONQOS_TID`）。与 3bd 语义一致。
3. **`linuxkpi_ieee80211_rx()`（旧 L899 起，`radio->frames++` 后）**：
   ```c
   if (status->flag & RX_FLAG_MMIC_ERROR) {	/* TKIP: driver checked Michael and it did not match */
       radio->others++;
       lx_tell("lx: A FRAME FAILED TKIP'S MICHAEL CHECK: dropped\n");
       dev_kfree_skb_any(skb);
       return;
   }
   ```
   位置在 `RX_FLAG_8023`/管理帧分支之前。上游的 `mic_failure()`（计数器、60 s countermeasures、deauth reason 14）没取（§4）。
4. **`protection()`（旧 L1328–1377）**：注释改说明“pairwise 必须 CCMP，group 可 CCMP 或 TKIP”；把
   `if (*group_cipher != 4) return ("... other than CCMP (TKIP, for old stations), which is not done here");`
   改成
   `if (*group_cipher != 4 && *group_cipher != 2) return ("it ciphers frames to everybody with neither CCMP nor TKIP");`
   `if (!ccmp) return ("it does not offer CCMP");` 及后面的 psk/psk256/sae 判定保持原样。**即 TKIP-only pairwise 仍拒**（只支持 mixed：CCMP 单播 + TKIP 组播）。
5. **`key_set()`（旧 L1380–1401）**：签名加 `unsigned cipher` 参数（放在 `const uint8_t *key` 后、`index` 前）；`kzalloc(sizeof(*conf) + 32)`；
   - `cipher == 2`：`conf->cipher = WLAN_CIPHER_SUITE_TKIP; keylen=32; iv_len=IEEE80211_TKIP_IV_LEN (8); icv_len=IEEE80211_TKIP_ICV_LEN (4);` `flags = PAIRWISE ? ... : 0`；拷贝 `key[0..15]`→`conf->key[0..15]`；**`conf->key + NL80211_TKIP_DATA_OFFSET_TX_MIC_KEY (16) ← key + 24`**、**`conf->key + NL80211_TKIP_DATA_OFFSET_RX_MIC_KEY (24) ← key + 16`**（对调；见 §4 关于 key 顺序的说明）。
   - else：原 CCMP 分支原样（cipher CCMP、16/8/8、`memcpy(conf->key, key, 16)`）。
   - `keyidx`、`flags`、`link_id=-1`、`mutex_lock`、`ops->set_key`、返回 conf 的流程不变。
6. **`key_drop()`（旧 L1407 附近）**：`explicit_bzero((*conf)->key, 16)` → `explicit_bzero((*conf)->key, (*conf)->keylen)`（TKIP 清零 32 B；CCMP 仍 16）。
7. **`group_rekey()`（旧 L1422 起）**：在 `key_set` 前加
   ```c
   if (radio->wpa.group_length != (radio->group_cipher == 2 ? 32u : 16u)) {
       lx_tell("lx: the group's new key is %u bytes, not its cipher's: it is not taken\n", radio->wpa.group_length);
       return;
   }
   ```
   然后 `key_set(radio, radio->wpa.group, radio->group_cipher, radio->wpa.group_index, false, &error);`。后面的 lx_tell（`the group's new key (number %u) is given to the driver: %d`）与 `key_drop` 不变。
8. **`station_join()`（旧 L1641 附近）**：
   - `obstacle == NULL` 时日志按 `group_cipher == 2` 打新文案：`WPA2 with a passphrase, CCMP, TKIP to everybody: it can be joined`；否则仍 `WPA2 with a passphrase and CCMP: it can be joined`；失败文案 `IT CANNOT BE JOINED: <obstacle>` 不变。
   - 通过 obstacle/channel 检查后加 `radio->group_cipher = group_cipher;`（在 `if (obstacle != NULL || channel == NULL || channel->flags & DISABLED) return ENOTSUP;` 之后）。
9. **`station_join()` 密钥安装（旧 L1806–1820）**：
   - 握手成功（`radio->wpa.group_length` 已填）后加长度校验：`!= (group_cipher == 2 ? 32 : 16)` 时打 `"lx: THE GROUP'S KEY IS %u BYTES, not the %u of its cipher\n"`、`error = EAUTH; goto out;`（否则会拿错误长度去 memcpy/装 key；上游同款检查）。
   - `lx_pause_ms(30)`（保留原有的“等 message 4 发出后再装 key”）。
   - `key_set(..., radio->wpa.pairwise, 4, 0, true, &ret)`；成功后 `key_set(..., radio->wpa.group, radio->group_cipher, radio->wpa.group_index, false, &ret)`。
   - 日志 `THE KEYS ARE GIVEN TO THE DRIVER, ... (number %u, %u bytes): %d` 不变（现在会显示 group 32 bytes）。
   - 把原来的 `if (ret != 0 || (ret = station_state(..., AUTHORIZED)) != 0) { error = -ret; goto out; }` 拆成两段：先 `if (ret != 0) { error = -ret; goto out; }`，再 `if ((ret = station_state(...)) != 0) ...`。与原短路语义等价（ret != 0 时不调用 station_state、`error = -ret` 后跳 out）；只是把 set_key 失败和 station_state 失败分开写，上游同款，日志行位置不变。
   - 其他 auth/assoc/wpa 初始化和 `request_elements(radio, frame+4, group_cipher)` 全部不动；`request_elements` 本来就把 `group_cipher` 写进 RSN group suite（`rsn[7]`），无需改。

### 3.2 `wifi/lx/src/lx_wpa.c`（+59 行，插在旧 L139 `hmac_sha1` 结束后、PBKDF2 段之前）

- `#define ROL32(x,n)`；`michael_block()`；`lx_wpa_michael_begin()`（key 前 4 字节小端→l，后 4→r，pending_length=0）；`lx_wpa_michael_more()`（4 字节小端成字喂 block）；`lx_wpa_michael_end()`（0x5a + 零填充到字边界 + 再一个 0 字；l/r 小端写出 8 字节 MIC）。
- 纯新增函数，不改既有 SHA1/HMAC/PBKDF2/AES/handshake/message 任何一行；无静态全局状态（状态在 `struct lx_michael`）。

### 3.3 `wifi/lx/src/lx_wpa.h`（+14 行，旧 L49 `#endif` 前）

- `struct lx_michael { unsigned int l, r; unsigned char pending[4]; unsigned pending_length; };`
- `void lx_wpa_michael_begin(struct lx_michael *, const unsigned char key[8]);`
- `void lx_wpa_michael_more(struct lx_michael *, const unsigned char *data, unsigned length);`
- `void lx_wpa_michael_end(struct lx_michael *, unsigned char mic[8]);`

### 3.4 `wifi/lx/src/lx_base.c`（+1 行 include，+58 行函数）

- 旧 L41 `#include <linux/workqueue.h>` 后加 `#include <crypto/hash.h>`。
- 文件末尾（`lx_base_init` 之后）加 6 个外部函数：
  - `crypto_alloc_shash(name,type,mask)`：只认 `"michael_mic"`，否则 `ERR_PTR(-ENOENT)`；`kzalloc(sizeof(*tfm), GFP_KERNEL)` 失败 `ERR_PTR(-ENOMEM)`。
  - `crypto_free_shash(tfm)`：`!IS_ERR_OR_NULL` 时 `explicit_bzero` + `kfree`。
  - `crypto_shash_setkey(tfm,key,length)`：长度必须 8，否则 `-EINVAL`；存 `tfm->key`、`keyed=true`。
  - `crypto_shash_init(desc)`：`tfm==NULL || !keyed` → `-ENOKEY`；`lx_wpa_michael_begin(&desc->state, desc->tfm->key)`。
  - `crypto_shash_update(desc,data,length)` → `lx_wpa_michael_more(&desc->state, data, (unsigned)length)`；`crypto_shash_final(desc,out)` → `lx_wpa_michael_end(&desc->state, out)`。
- 只有 42 行新头文件 + 这些函数；不触碰 lx_base 既有功能（注：本地旧 `lx_base.c` 比上游少了 `device_printf` 等，未引入）。

### 3.5 新文件 `wifi/lx/include/crypto/hash.h`（42 行，照上游 5da）

- 守卫 `_LINUXKPI_CRYPTO_HASH_H`；include `<linux/kernel.h>`、`<linux/err.h>`、`../../src/lx_wpa.h`。
- `struct crypto_shash { unsigned char key[8]; bool keyed; };`
- `struct shash_desc { struct crypto_shash *tfm; struct lx_michael state; };`
- 6 个函数声明；`static inline shash_desc_zero(desc){ explicit_bzero(desc, sizeof(*desc)); }`；`#define SHASH_DESC_ON_STACK(desc, tfm) struct shash_desc ___##desc##_desc; struct shash_desc *desc = &___##desc##_desc`。
- 这个头同时满足 dp_rx.c 的 `crypto_alloc_shash("michael_mic",0,0)`、`SHASH_DESC_ON_STACK`、`crypto_shash_setkey/init/update/final`、`shash_desc_zero`，以及 dp.c 的 `crypto_free_shash(peer->tfm_mmic)`。

## 4. 与上游 5da 的取舍 / 未做的部分（风险边界）

**取了的**：组密码 TKIP 放行、group_cipher 状态、TKIP key_set（含 MIC 对调）、长度校验、Michael 实现 + hash.h + lx_base crypto、RX MMIC 错误丢弃、get_tid。

**没取的（5da 中有、本草稿无）**，以及为什么现在不需要：

- **TKIP countermeasures（`mic_failure()`、`mic_work`、60 s 阻止、deauth reason 14）**：5da 的 `lx_80211.c` 在 `RX_FLAG_MMIC_ERROR` 时先 `mic_failure()`（按源地址/单播组播计数，超阈值则发 deauth 并 block 60 s），然后丢帧。我们只丢弃并打新日志。基础加入/上网不依赖 countermeasures；若 MIC 正常则永远不会触发。若实测出现大量 MIC 失败，应该先查 key 对调/对象/stale 而不是先补 countermeasures（否则会把真实 bug 伪装成“攻击防护”）。后续若要求完整符合 WPA2 规范，可再按 5da 补。
- **`get_tid` 的 `nonqos_ok` 语义/MFP 控制帧**：3bd 说 11ac 里只有 QoS 数据帧用，`nonqos_ok=false`；我们照 3bd，未改 `linuxkpi_ieee80211_rx`。
- **MFP/PMF、SAE、IGTK、WPA3、802.11r、privacy/other 5da 的 lx 改动**：0189 不做；不要把这些与 TKIP 组密码混为一谈。`protection()` 里本地的 `mfp` 处理保持旧逻辑。
- **TX MIC 生成**：ath11k 的 `mac.c`（QCA6390 固件）对 TKIP 设定 `key_txmic_len=8; key_rxmic_len=8;` 且不带 `IEEE80211_KEY_FLAG_GENERATE_MMIC`，即 TX MIC 由固件算；`IEEE80211_KEY_FLAG_GENERATE_MMIC` 只在 LinuxKPI 的 RX 路径/软件加密里用。草稿不设该 flag，符合本硬件路径（上游同）。
- **硬件加密组帧的 `HAL_ENCRYPT_TYPE_TKIP_MIC` 分支**：dp_rx 里只对 `TKIP_MIC` 校验（`ath11k_dp_rx_h_verify_tkip_mic` 开头判断），与上游一致；不在 lx 侧重复解密。
- **`key_set` 的 key 顺序**：按上游注释/代码对调（`key+24`→TX offset 16，`key+16`→RX offset 24）。若真机出现“所有组播帧 MIC fail”，这是首要排查点之一（另一是 stale 对象）；但上游在真机验证过，先信上游。

**已知未知/风险**：

1. **未在真机/未在完整 w3 构建验证**：只做了候选 lx 三文件 + dp_rx/dp 的独立编译与 nm；未跑完整 `mk-ath11k.sh` 链接（不能写 w3）。完整链接有可能还有别的未定义/重复定义（目前看只有 6+1 个新符号且定义齐全）；应用后第一件事就是看链接错误。
2. **0188 未实测**：AP 若其实 group CCMP，则 0189 完全不触发；若 group 是别的（如 6 AES-GCM），`protection` 会报 `neither CCMP nor TKIP`，不是本补丁目标。
3. **pairwise TKIP-only**：`protection` 仍因 `!ccmp` 拒绝；0189 不解决纯 TKIP/WPA1 网络。若现场 AP 是 TKIP 单播+组播（老 WPA），需要另做（不在本任务范围，5da 也未做？上游注释说 TKIP group only）。**实测前先用扫描结果确认 AP 的 RSN 是“CCMP pairwise + TKIP group”**（WPA2 mixed）。
4. **长度检查的 `group_length` 来源**：本地 `lx_wpa.c` 在握手时填 `radio->wpa.group_length`；本地 wpa 代码与 5da parent 相同，按理 32；若实际 AP 给的 GTK KDE 长度不是 32（或 lx 的解析把它切短），新日志会直接显示 `THE GROUP'S KEY IS x BYTES` 并 `EAUTH`；这反而是有效诊断，不会误装。
5. **`struct lx_michael` 大小/对齐、`SHASH_DESC_ON_STACK` 的栈占用**：`shash_desc` 约 32 B，栈上无风险；`lite` 无浮点/无动态分配。
6. **RX 新分支的 `radio->others++`**：`others` 属于 status 行不打印的计数，仅用于内部统计；不影响状态机。`dev_kfree_skb_any` 是 LinuxKPI 既有（lx_80211 已用？至少在 dp_rx 里用），编译通过。
7. **`crypto_alloc_shash` 只认 `"michael_mic"`**：ath11k 只用这个名字；若未来别的驱动请求别的算法会拿到 `-ENOENT`（符合预期）。`tfm->keyed` 防未 setkey 就 init（`-ENOKEY`）。
8. **`ath11k` 警告字符串**：若看到 `failed to allocate michael_mic shash: -12`（或类似驱动 warn），说明 `crypto_alloc_shash` 返回了 ERR（正常只在 OOM；名字不符会是 -2）；正常不应出现。

## 5. 对现有 CCMP / WPA2 的影响

| 路径 | 0189 后行为 | 与原行为比较 |
|---|---|---|
| `protection`，group=4（CCMP） | 检查 `4 != 4 && 4 != 2` 为假 → 继续 `!ccmp`/psk 检查 | 与原 `!=4` 等价；仅返回文案在 group 为 2/其他时变化 |
| `protection`，group=2、pairwise CCMP | 放行；`group_cipher` 记入 `radio` | 原为拒绝；这是 0189 唯一新增可加入的网络类型 |
| `protection`，group=其他（如 6） | 拒绝 `neither CCMP nor TKIP` | 原拒绝 |
| pairwise TKIP-only（无 CCMP） | `!ccmp` → `it does not offer CCMP` 拒绝 | 原拒绝 |
| `station_join` key 安装，CCMP | `key_set(...,4,0,true)` → CCMP 分支 16/8/8/key16；group `key_set(...,4,idx,false)` → 同原 | cipher/keylen/iv/icv/key 字节/ops 调用**完全相同**；`kzalloc` 多 16 B；`group_length==16` 校验通过；日志同原文 |
| `group_rekey`，CCMP | `group_length` 校验 16；`key_set(...,4,...)` | 与原来相同（原先不校验长度，但 CCMP 正常长度 16） |
| `key_drop`，CCMP | `explicit_bzero(key, 16)` | 与原来相同 |
| `station_join` 日志，CCMP | `group_cipher==2` 为假 → 仍 `WPA2 with a passphrase and CCMP: it can be joined` | 同原文 |
| RX，CCMP/非 TKIP | `RX_FLAG_MMIC_ERROR` 不置位 → 不进新分支 | 完全相同 |
| `lx_wpa.c/h` | 新增 Michael 三函数/结构 | 既有函数和数据结构不变（`struct lx_wpa` 未改，未加字段）；纯增量 |
| `lx_base.c` | 新增 include + 6 函数 | 既有函数不变；但 `lx_base.c` 是共享对象，新增符号可能与别的 TU 重名？全树无同名的非静态 `crypto_*`（旧头只有 static inline 名，不产生全局符号）；链接验证见 §6 |
| 其他 ath11k TU | 只有 dp_rx.c/dp.c 含 `<crypto/hash.h>`；其余 `.d` 无该头 | 不受影响（候选 include 只在最前加了 shadow；完整构建时同效） |

**特别注意**：`key_set` 对 CCMP 仍走 `else` 分支；`conf->flags = pairwise ? IEEE80211_KEY_FLAG_PAIRWISE : 0` 在分支外，两种 cipher 一致；`conf->keyidx`、`link_id=-1` 一致。`group_cipher` 是 `unsigned`，`request_elements` 的 `rsn[7]` 仍按原逻辑写入 `group_cipher`；pairwise 列表仍固定写 CCMP（本地原代码），与 mixed AP 的 RSN 组播仅影响 group suite。若 AP 只支持 TKIP group + CCMP pairwise，RSN IE 里 group=2、pairwise=4，0188 的 `give_network`/扫描 elements 无需再改动（0188 已保证 elements 来自 BSS 原文）。

## 6. 构建、预编译对象与验证命令

### 6.1 应用前（仅当触发条件成立，由 lead 决定；本节本身未执行到 w3）

```sh
cd /root/work/w3/hakios-apollo
patch -p1 --dry-run < /mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00/.tmp/draft-0189-wifi-tkip.patch
# 确认后：
patch -p1 < .../draft-0189-wifi-tkip.patch
```

### 6.2 **强制重建 dp_rx.o / dp.o（关键）**

```sh
cd /root/work/w3/hakios-apollo
rm -f xnu-deps/build/ath11k-apollo/obj/ath11k_dp_rx.o xnu-deps/build/ath11k-apollo/obj/ath11k_dp_rx.o.d \
      xnu-deps/build/ath11k-apollo/obj/ath11k_dp.o    xnu-deps/build/ath11k-apollo/obj/ath11k_dp.o.d
devices/mi-10t/tools/mk-ath11k.sh
```

为什么必须删：`mk-ath11k.sh` 的 `compile()` 只在 `src`、脚本本身或 `.d` 列出的依赖比 `.o` 新时重编；旧 `obj/ath11k_dp_rx.o.d` / `ath11k_dp.o.d` 里记录的是 `$S/compat/linuxkpi/common/include/crypto/hash.h`，**不会**列新增的 `$W/include/crypto/hash.h`。新头文件不存在于旧 `.d`，只 `touch dp_rx.c` 也许可迫使重编（源文件比 obj 新），但删 `obj` + `.d` 最稳。改动的 `lx_*.c`/`lx_*.h` 会因源文件新于对象而自动重编；`lx_base.c` 改了必然是。**不要只重编 lx 而不动 dp_rx.o/dp.o**。

### 6.3 构建后必须看的符号（Mach-O 前导下划线）

```sh
cd /root/work/w3/hakios-apollo/xnu-deps/build/ath11k-apollo
llvm-nm -u obj/ath11k_dp_rx.o | grep -E 'crypto_shash|get_tid|michael'
# 必须 7 个：
#   _crypto_alloc_shash _crypto_free_shash _crypto_shash_setkey
#   _crypto_shash_init _crypto_shash_update _crypto_shash_final
#   _linuxkpi_ieee80211_get_tid
llvm-nm -u obj/ath11k_dp.o | grep -E 'crypto'
# 必须 1 个：_crypto_free_shash
llvm-nm out/ath11k-apollo.o | grep -E 'linuxkpi_ieee80211_get_tid|crypto_shash|crypto_alloc_shash|crypto_free_shash'
# 这些在最终对象里应是已定义（T/t）或至少不是 U；链接错误会在此之前被 mk-ath11k.sh 报出
```

`out/ld.err` 必须为空（或看 mk 脚本正常结束）；`out/stubs.txt` 不能新增与本补丁相关的符号（原为空；若新符号落进 stubs 说明链接缺定义，千万不要用 stub 掩盖）。`mk-ath11k.sh` 正常退出会打印 `out/ath11k-apollo.o` 的 code/data 字节数与 undefined 数量；若看到 `nothing defines ...`（特别是 `linuxkpi_ieee80211_get_tid`），说明 `lx_80211.o` 没重编/没带 `get_tid`，或 dp_rx.o 仍是新的而 lx 旧。

### 6.4 离线验证的实测结果（草稿可信度）

- `.tmp/objcheck/lx_wpa.o` 36,952 B、`lx_80211.o` 297,504 B、`lx_base.o` 172,392 B；三个 `.err` 均空。
- `llvm-nm`：`lx_wpa.o` → `T _lx_wpa_michael_begin/more/end`；`lx_base.o` → `T _crypto_alloc_shash/_crypto_free_shash/_crypto_shash_setkey/_crypto_shash_init/_crypto_shash_update/_crypto_shash_final`；`lx_80211.o` → `T _linuxkpi_ieee80211_get_tid`。
- `ath11k_dp_rx_new.o` 517,592 B，`llvm-nm -u` 恰好出现上述 7 个新 U；旧 `obj/ath11k_dp_rx.o`（2026-12-28 21:04，md5 `94a3199c…`）这 7 个全无；`verify_tkip_mic` 是 static/内联，两个对象都不导出该名字，属正常。
- `ath11k_dp_new.o` 261,104 B，`llvm-nm -u` 有 `_crypto_free_shash`；旧 `obj/ath11k_dp.o` 一个 crypto 引用都没有 → **dp.c 也要重编**（其 `crypto_free_shash(peer->tfm_mmic)` 在旧对象里也是空操作/inline 消失的）。
- 这两个“旧对象无引用/新对象有引用”的对比，就是 §6.3 符号检查能判断“有没有真的把新 crypto 路径编进去”的依据。

### 6.5 预编译对象（CI / 仓库）

- 本机当前 `out/ath11k-apollo.o`：759,792 B，2026-12-28 21:04，MD5 `fed563489b7b058daccee1a103507d83`。
- 仓库（Windows）`xnu/prebuilt/ath11k-apollo.o`：759,792 B，2026-12-28 22:38:17，MD5 `2CB3AA1D4767F46527D598DFA2EECA77`。**同大小但不同内容**（不要用当前 out 的 md5 推断 prebuilt 已是它）。WSL 的 `/root/work/w3/hakios-apollo/xnu/` 下没有 `prebuilt/` 目录；CI 取的是 Windows 仓库 `hackios-pdrm00/xnu/prebuilt/`。
- 0189 重编成功后：`cp xnu-deps/build/ath11k-apollo/out/ath11k-apollo.o` 到 Windows 仓库 `xnu/prebuilt/ath11k-apollo.o`（或由 lead 按其提交流程拷贝），并确认新 prebuilt 里 `linuxkpi_ieee80211_get_tid`/`crypto_*` 已定义、没有新增 undefined。**只提交源码不更新 prebuilt，CI 的 xnu 仍链接旧对象，等于没修**；只更新 prebuilt 不提交源码，本地 `xnu-build.sh` 若用 out 也会不一致。两者要同一 commit。
- 本地 `xnu-build.sh` 会用 `xnu-deps/build/ath11k-apollo/out/ath11k-apollo.o`（若存在）；`mk-ath11k.sh` 第 12 行注释也如此写。提交前 `sha256sum`/`md5sum` out 与 `xnu/prebuilt` 对齐。

## 7. 验证日志判据（0188 触发 + 0189 生效）

### 7.1 先确认 0188 真把 `set 20` 送到了 lx

- 在 0188 的串口日志里找 `set 20` / `wifid 20 (JOIN)` 行（0187 的日志格式；或 0188 之后的日志）。若根本没有 `set 20`，是 0188 能力位/elements 还没让框架发 JOIN，**不是 0189 的触发条件**；先回到 0188/扫描日志。
- 找到 `set 20` 后，看 lx 是否打印了 `lx: the network that is wanted: ...`：
  - 若有 `IT CANNOT BE JOINED: it ciphers frames to everybody with something other than CCMP (TKIP, for old stations), which is not done here` → **0189 的触发证据**（AP group cipher = TKIP）。此时可出 0189。
  - 若 `it can be joined` 且随后加入成功（`THE NETWORK IS JOINED`）→ AP group 是 CCMP；**不需要** 0189；若仍有上网问题，是另一层。
  - 若 `IT CANNOT BE JOINED: it does not offer CCMP` → 是 TKIP 单播/WPA1 类，不在 0189 范围。
  - 若 `... neither CCMP nor TKIP` 之前就出现（旧 `protection` 不会打这句）→ 真实 group cipher 不是 2/4，另查扫描 RSN。

> 提示：0189 之前 `protection` 的旧文案明确点了 “(TKIP, for old stations)”，所以不用猜数字也能判定 group=2；若日志里有 `wap`/RSN dump 能看到 group suite 00-0f-ac-2 更直接。

### 7.2 0189 生效后的正常日志（按顺序应看到）

以 `set 20` 后 lx 的 `station_join()` 为主线（行号是旧版，文案为草稿/现有）：

1. `lx: the network that is wanted: an access point on channel ...; ... WPA2 with a passphrase, CCMP, TKIP to everybody: it can be joined`
   - 新文案（group=2）就是 `WPA2 with a passphrase, CCMP, TKIP to everybody: it can be joined`（含 `TKIP to everybody`）。
2. `lx: AUTHENTICATION: the access point accepts (status 0)`
3. `lx: ASSOCIATION: THE ACCESS POINT ACCEPTS (status 0); we are its station number N; its answer has M bytes of elements`
4. `lx: the driver is told of the association (rates ..., HT ..., VHT ..., N streams)`
5. `lx: THE KEYS ARE GIVEN TO THE DRIVER, <ms> ms after the association: ours with the access point, and the group's (number 1, 32 bytes): 0`
   - **关键看 `32 bytes` 与结尾 `: 0`**：`32 bytes` 说明 `wpa.group_length` 与 `group_cipher==2` 匹配；`: 0` 说明 pairwise+group 两次 `set_key` 都返回 0。
   - 若接下来是 `lx: THE GROUP'S KEY IS N BYTES, not the 32 of its cipher`：长度不对，走不到 KEY 行；这是新失败日志（见 7.3）。
6. `lx: THE NETWORK IS JOINED: frames can pass`
7. 状态行（`lx_station_say` 周期打印）：`lx: the network is joined, N s after it was joined: X frames sent (Y could not be), A received for us and B sent to everybody; ... messages of the handshake, the group's key changed R times; ...`
   - **B（`received_group`，即 “sent to everybody” 的组播/广播接收数）必须增长**（ARP、IPv6 RA/NS、DHCP 广播/多播、mDNS 等）；只看到 joined + A 增长而 B 不增长，说明组帧没通。
   - 最终以 **iOS 拿到 DHCP 地址、能开网页/客户端流量** 为准；`THE NETWORK IS JOINED` 只证明握手和密钥安装，不证明 TKIP 组帧的 Michael/解封装都通过。
8. 若 AP 做组密钥轮换：`lx: the group's new key (number N) is given to the driver: 0`（长度错时改为 `lx: the group's new key is N bytes, not its cipher's: it is not taken`，且不更新 key）。

### 7.3 失败/新诊断日志

- **`lx: A FRAME FAILED TKIP'S MICHAEL CHECK: dropped`**（本补丁新增；每帧一条）：
  - 出现在**所有**组播/广播帧上 → 优先怀疑：① `ath11k_dp_rx.o` 仍是旧对象（没重编；按 §6.3 查 7 个 U 符号）；② key 的 TX/RX MIC 顺序、`group_length` 传值；③ `get_tid`/QoS 头（不过非 QoS 的 DHCP 等不走 get_tid；若只有 QoS 组帧失败才查这一项）；④ AP 的 GTK 数据确实与预期不同。不要先加 countermeasures 掩盖。
  - 偶尔一条或仅特定帧（如分片重组的 QoS 组帧）→ 查 `get_tid`/重组路径；先记录 AP 型号、帧类型。
- **`lx: THE GROUP'S KEY IS N BYTES, not the 32 of its cipher`** + `EAUTH`：握手给的 group key 不是 32 B；确认 AP 是否真是 TKIP（可能 lx 解析长度/路径不对，或 AP 实际是 CCMP 而 `group_cipher` 读错）。不会是正常路径。
- **`lx: the group's new key is N bytes, not its cipher's: it is not taken`**：rekey 时长度不合；旧 key 保留（因为先 return），但 AP 可能已换 key → 组帧会开始 MIC fail；不要忽略。
- 驱动侧：`failed to allocate michael_mic shash: ...` 不应出现；若出现按 §4.8 查（OOM/名字）。
- 若 `lx: the network that is wanted ... IT CANNOT BE JOINED: it does not offer CCMP`：不是 group TKIP，是 pairwise/TKIP-only，不在 0189 范围。
- 若 `THE KEYS ARE GIVEN ... : -22/-2/...`（非 0）：`set_key` 失败，看 driver 日志参数；`-22` 多为 key 参数被拒（cipher/keylen/flags），重点核对 `key_set` 与 mac80211/ath11k 期望；此时到不了 station_state，AUTHORIZED 不会设置（应看到后续没有 joined 或失败状态）。

### 7.4 证书/断开类日志（预期，不要误判）

- 加入失败/被 deauth 时原有 `lx: THE ACCESS POINT DEAUTHENTICATES US, reason N` 等；若 reason 14（MIC failure）出现，说明 AP 侧收到我们发出的帧被它判 MIC 失败（**TX 方向**），不是 RX 校验行；先查我们 TX MIC（固件生成，理论上无需软件做；可能 key 装错/固件处理）。本补丁 rx 失败只丢弃、不发 deauth reason 14（除非后续加上 countermeasures；未加）。
- `lx: the network is left` 等正常离开日志；`joined` 变 `NOT joined` 时看是否 DHCP 超时/重新扫描。

## 8. 工作量与下一步（给 lead）

**已完成**：
- 取证两份提交（5da 全量 diff 83 文件、3bd 全文）、比对本地 lx 文件、定位 0189 必需改点。
- 写 391 行草稿 + 5 文件；写本 notes。
- 离线校验：dry-run、applied copy 一致、三 lx TU 编译、dp_rx/dp 重编与 nm 证据。

**若 0188 实测触发（约 2–3.5 h）**：
1. 出 0189（应用草稿 → 删 2 个 obj → `mk-ath11k.sh` → 查符号/`stubs.txt`/`ld.err`）：0.5–1 h。
2. 更新 `xnu/prebuilt/ath11k-apollo.o` 并核 md5/symbol；写 0189 notes/next-session 更新；提交（lead 做）：~15 min。
3. 真机刷入、抓日志、按 §7 判读；若不通加一轮诊断（对象/顺序/驱动日志）：1–2 h。
4. 不建议在没有触发证据时提前出 0189：0188 的验证才是当前主线；若 0188 实测是 CCMP，本 notes 归档备查即可。

**痕迹/产物**：
- `.tmp/draft-0189-wifi-tkip.patch`（草稿，未 apply 到 w3，未 commit）
- `.tmp/w3orig/`、`.tmp/w3cand/`、`.tmp/patchcheck/`、`.tmp/objcheck/`、`.tmp/compilecheck.sh`、`.tmp/compilecheck_dp.sh`、`.tmp/meta.sh`
- `.tmp/iphont/`（上游证据）
- 本文件 `notes/M10-wifi-tkip-prep.md`

## 9. 复核清单（lead 应用前）

- [ ] 0188 实测日志已出现 `set 20 (JOIN)` 且 lx 报旧 `IT CANNOT BE JOINED: ... other than CCMP (TKIP, for old stations)`（证 group=2）。
- [ ] 确认 AP 是 CCMP pairwise + TKIP group；若是 TKIP-only，停（0189 不覆盖）。
- [ ] 草稿只作参考，应用前再看一遍 `git status`（w3 当前有 0188 未提交改动，别覆盖）；草稿不改 w3 里其他文件。
- [ ] 应用后删 `obj/ath11k_dp.o*`、`obj/ath11k_dp_rx.o*` 再 `mk-ath11k.sh`；不放宽 `stubs.txt`。
- [ ] 把新 `out/ath11k-apollo.o` 同步到 `hackios-pdrm00/xnu/prebuilt/ath11k-apollo.o`（当前仓库 prebuilt 与本机 out MD5 不同，不可沿用旧值）。
- [ ] 改 `notes/next-session.md` 顶部状态留给主代理（本子代理未改）。
