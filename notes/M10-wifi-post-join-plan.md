# M10 Wi-Fi post-join：TKIP join 之后的数据通路与联网前瞻

日期：2026-12-30  
范围：0191 构建（含 0189 TKIP 重编的 `ath11k-apollo.o`）真机验证前的前瞻；只读代码/日志，不改实现。  
路径约定：下文未带 `/root/work/w3/` 前缀的 `xnu/files/...`、`devices/mi-10t/...`、`wifi/lx/src/...` 均相对 `/root/work/w3/hakios-apollo`（本仓库 `xnu/` 只有 `patches/`、`prebuilt/`，不含源码树）。
结论先行：**`wifi_station=1` 所需的 en0 数据面、link/KEV、IPv4 协议接入和 BPF 都已存在；不要预设 0198 要做“wifi 数据面大补丁”。** 现在真正待验证的是两层：① 0189 的 4-way/TKIP 组密钥安装；② link up 后 configd 是否自动跑 DHCP。两者通过后再按 §4 分流。

---

## 0. 一句话结论与优先级

- **数据面（802.11 TX/RX、en0 桥、中断/ring、en0 link 通知）：静态检查完整，启动日志也已证明就绪。** w20（m7c10）L585 `lx: the radio is started: 0`、L586 `lx: an interface in station mode is added to it: 0 (Ethernet frames to the firmware, from it)`、L589 `SWEET WIFI: W3 DONE`。`wifi_station=1` 已让 `lx_station_offer()` 在 boot 时做完 `ath11k_mac_op_start` + `add_interface`，不是等 join 才初始化。
- **HakiosWLAN / apple80211 不直接搬数据帧。** `hakios.wlan.cpp` 只是给 configd/SpringBoard 的 IOKit nub；`hakios.apple80211.c` 是控制面；真正把 en0 接到 lx 的是 `hakios.apollo_lx.c` 的 `lx_os_net_attach/net_link/net_input` 回调 + `hakios.net.c` 的 ifnet。不要因为 `sweet_wifi.c` 里没有 en0 代码就认为缺桥接。
- **最大未知不是 TX/RX，而是 DHCP 的触发。** 设计上 `configd` 的 IPConfiguration 会为 IOKit Wi-Fi 对象建 “Wi-Fi” service 并自己跑 DHCP；`net_test` 注释明确说只有“没有 IOKit 对象的 kernel”才需要手动 `dhcp("en0")`。w20 能证明 configd 已把 en0 当网络接口并配过 `192.0.0.2`，但因当时 link down，日志中没有 DHCP 租约，不能据此证明 link up 后一定会跑。
- **建议：`0198` 先留空作条件槽。** 先跑 0191：若 `THE NETWORK IS JOINED` 且 DHCP/上网正常，wifi 数据面优先级降为回归项，0198 可让给别的模块；只有 §4 的日志指向具体缺步骤时，才用 0198 做一个最小修复，不要预先写“数据面补丁”。
- 若 0191 连 `THE NETWORK IS JOINED` 都没有，属于 4-way/TKIP 问题，应作为**最高优先级的下一个末尾补丁**，不要等到 0198；具体编号由 lead 在不重排既有补丁顺序的前提下决定。

---

## 1. 从 `set 20` 到 `THE NETWORK IS JOINED`：控制面与 4-way

### 1.1 谁触发 join、凭据从哪来

`wifi_station=1` 路径（`devices/mi-10t/wifi/lx/src/lx_bus_pci.c:846-850`）：

- `lx_station_offer()`（`lx_80211.c:2130`）→ `lx_os_net_attach()`（建/拿 en0）→ `station_up()`（`ath11k_mac_op_start` + `add_interface`）→ `lx_os_station(&boundary)`。
- 之后由内核的 `hakios.sta.c` 线程接收 wifid 请求，再调用 `boundary.join = boundary_join`（`lx_80211.c:2037`）→ `station_join(radio, what)`。

`wifid` 的 `set 20` → `set_join()`（`xnu/files/bsd/dev/hakios.apple80211.c:514-568`）：

- 解析 `apple80211_assoc` 的 SSID/BSSID/key；`key_length==0` → `HAKIOS_STA_OPEN`，否则 `CIPHER_PASSPHRASE` → `HAKIOS_STA_WPA2_PSK`，或 `CIPHER_PMK` → 直接给 PMK。
- 调 `hakios_sta_ask_join(what)`；该函数只是把请求交给 station 线程并立刻返回 0，**真正的 join 结果异步通过 `JOIN_DONE` 事件/report 回报**（所以 wifid 随后 `get 21 ASSOCIATE_RESULT`；成功应为 1，错误码见下）。

> **重要纠正**：`wifi_station=1`（`set 20`）时 join 的 SSID/密码/BSSID **来自 wifid 请求**（`set_join` 的 `what` → `boundary_join` → `station_join(radio, what)`），不是 `fw/network`。`lx_station_join()` 读 `fw/network` 只用于旧 boot-arg 路径 `wifi_join`（`lx_bus_pci.c:851-858`），`fw/network` 的第一行/第二行也就是 `apollo_lx_os_network()`（`hakios.apollo_lx.c:417-451`）读的那份。调试时不要误查 `fw/network`：w20 第 1 次请求 9 字节 SSID（2.4G，BSSID `08:aa:89:b9:6e:ac`）、第 2 次 12 字节（5G，`...:6e:ad`），正好对应 wifid 请求的 9 字节/12 字节名；旧 `fw/network` 固定内容无法解释这个差异。
>
> 另：0189 TKIP 草稿在 `.tmp/draft-0189-wifi-tkip.patch`，走重编 `ath11k-apollo.o`；仓库补丁目录里的 `0189-sweet-bt-w1.patch` 是另一个 BT W1 补丁，不要混。

### 1.2 目标 AP 选择与 RSN 能力

- `station_join()`（`lx_80211.c:1614`）先做安全检查：`what->security != HAKIOS_STA_WPA2_PSK` → `lx: a network without WPA2 and a passphrase is asked for: that is not built`（open/其它安全类型不支持）。已有 `radio->sta` 时会先 `station_leave()`，并打 `lx: the network joined before is left`。
- 在 `radio->heard[]` 里按 SSID（和可选 BSSID）找信号最强的 AP；找不到时最多再扫描 3 次。目标日志：
  - `lx: THE NETWORK THAT IS WANTED WAS NOT HEARD (a name of %u bytes), in three scans`
  - `lx: the network that is wanted: an access point on channel ...; ...; IT CANNOT BE JOINED: ...` 或 `WPA2 with a passphrase, CCMP, TKIP to everybody: it can be joined`。
- `request_elements()`（`lx_80211.c:1286-1322`）构造 22 字节 RSN IE，放在 association request 里；模板是 version=1、group=CCMP、pairwise=CCMP、AKM=PSK、caps=0，并把 `radio->rsn[7]` 改成 `group_cipher`（TKIP 时为 `0x02`）。所以 association request 明确声明：pairwise CCMP + group TKIP + PSK。
- `protection()`（`lx_80211.c:1390` 附近）现接受 `group_cipher == 4 (CCMP)` 或 `2 (TKIP)`；`!ccmp` 拒绝，`!passphrase` 拒绝，PMF（RSN caps bit 0x40）拒绝。仅支持 **WPA2-PSK、pairwise CCMP、group CCMP/TKIP**；纯 WPA/TKIP 单播、WPA3/SAE、802.1X、要求 PMF 的 AP 不在范围内。
- `station_join()` 在 assoc 后把 `vif->bss_conf.bssid = target->address`（`lx_80211.c:1714`）、`vif->cfg.assoc = true`、`bss_changed(...)`（L1815-1818），并通知 driver `BSS_CHANGED_BSSID` 等。AP 的 BSSID 已在握手前就位，`key_set` 才能用这个 BSSID 当 peer 地址。

### 1.3 4-way 握手与 TKIP 组密钥安装

关键函数：

- EAPOL RX 到 `ethernet_received()`（`lx_80211.c:837`）：EtherType `0x888e` 先于 data 判定，交给 `handshake_message()`（L799）；所以即使 `radio->joined` 还是 false，M1/M3 也能进入握手。
- `lx_wpa_message()`（`lx_wpa.c:495-581`）：
  - M1（`INFO_PAIRWISE|INFO_ACK`，无 MIC）：保存 AP nonce，派生 PTK，返回 M2；
  - M3：要求 MIC+ACK，校验 MIC、replay（`memcmp` 必须更大）、nonce、`INFO_ENCRYPTED` 与 key data 的 `aes_unwrap(KEK, ...)`；解析 KDE 里的 group key（TKIP 为 32 字节）和 RSC；回 M4，返回 `LX_WPA_KEYS`；
  - 后续组密钥消息：返回 `LX_WPA_GROUP`，由 `queue_work(group_work)` 在 `group_rekey()`（`lx_80211.c:1458-1472`）里安装新 group key、再 drop 旧 key。
  - 解析失败的 `why` 会原样出现在日志 `lx: the handshake: ... NOT GOOD: <why>` 中，例如：
    - `its signature is not right (a wrong passphrase gives this)`
    - `its length is not a key message's`
    - `its counter is not beyond the last one's (a message played again)`
    - `its key data does not unwrap`
    - `there is no group key in it`
- `station_join()` 在 association 成功后等最多 8 秒（`lx_80211.c:1839-1854`）：
  - 等 `radio->handshake == LX_WPA_KEYS` 或 `BAD` 或 `answer == GONE`；
  - 超时/失败文字：`lx: THE HANDSHAKE DID NOT COME THROUGH in %llu ms: ... (%u of its messages came)`，并用 `the access point has shown us the door` / `a message was not good: ...` / `our message 2 was not answered` / `the access point did not begin it` 区分。
  - 成功后校验 group key 长度：TKIP 必须 32 字节、CCMP 16 字节；否则 `lx: THE GROUP'S KEY IS %u BYTES, not the %u of its cipher`。
  - `lx_pause_ms(30)` 等 M4 未加密发出；随后：
    1. `key_set(radio, radio->wpa.pairwise, 4 /*CCMP*/, 0, true, &ret)`（pairwise）
    2. `radio->group_key = key_set(radio, radio->wpa.group, radio->group_cipher, radio->wpa.group_index, false, &ret)`（group）
  - 打印 `lx: THE KEYS ARE GIVEN TO THE DRIVER, %llu ms after the association: ours with the access point, and the group's (number %u, %u bytes): %d`，`ret` 为 0 成功。
  - `station_state(ASSOC→AUTHORIZED)`；清零 `sent/sent_lost/received/received_group/rekeys`、记 `joined_at`；`radio->joined = true`；`lx_os_net_link(1)`；最后 `lx: THE NETWORK IS JOINED: frames can pass`。
- `key_set()`（`lx_80211.c:1411`）→ `ath11k_mac_op_set_key()`（`ath11k/mac.c:4480-4650`）：
  - `key->flags` 有 `IEEE80211_KEY_FLAG_PAIRWISE` → `WMI_KEY_PAIRWISE`，否则 `WMI_KEY_GROUP`；
  - 对 group：安装 WMI key（`ath11k_install_key`）到 AP peer（`peer_addr = vif->bss_conf.bssid`），并写 `peer->mcast_keyidx = key->keyidx`、`peer->sec_type_grp = ath11k_dp_tx_get_encrypt_type(key->cipher)`（TKIP 为 `HAL_ENCRYPT_TYPE_TKIP_MIC`，`dp_tx.c:61-79`）。
  - 若 peer 不存在：`ath11k_warn`/`cannot install key for non-existent peer`，返回 `-EOPNOTSUPP`，`ret != 0`；这是 4-way 之后最值得查的一个失败点。
  - 注意 `group_index` 来自 M3 的 KeyID/group key KDE 解析；和 AP 实际发帧的 key index 不一致时，TX 可能用错 key，详见 §4。

### 1.4 4-way 失败时还缺什么

静态看 0189 已覆盖 M1/M2/M3/M4、组密钥 TKIP 安装和 `group_rekey`；但**只做过离线编译/prebuilt 更新，未真机验证**。因此这一阶段仍可能需要补丁；优先在 `lx_wpa.c` / `lx_80211.c` 的解析和 key_set 参数，而不是 ath11k 数据面。常见风险：TKIP group KDE 长度/偏移、RSN IE group selector、`group_index` 与 `peer->mcast_keyidx`、AP 的 PMF/FT 要求、PMK 派生或密码错误。

---

## 2. 数据面：TX / RX / 中断与 en0 桥接

### 2.1 结论：桥已完整接上

链路（前向/反向）：

```
en0 TX:
  net_output() [hakios.net.c:143]
    -> n->link->transmit (= lx_link_transmit, hakios.apollo_lx.c:493-513)
    -> 256 帧 FIFO lx_queue_runs 线程
    -> lx_transmit() [lx_bus.c:860] -> lx_station_send() [lx_80211.c:1952]
    -> ethernet_send() [lx_80211.c:747]
    -> ath11k_mac_op_tx() [mac.c:6513] -> ath11k_dp_tx() [dp_tx.c]
    -> WCN6750 firmware（组帧/加密/发送）

FW RX:
  firmware -> ath11k dp_rx -> linuxkpi_ieee80211_rx() [lx_80211.c:918]
    -> RX_FLAG_8023 ? ethernet_received() : to_ethernet() -> ethernet_received()
    -> (EAPOL? handshake_message)
    -> lx_os_net_input() [apollo_lx_os_net_input L566]
    -> hakios_net_input() -> hakios_net_input_unit() [hakios.net.c:170]
    -> ifnet_input() -> ether_demux() -> IPv4/IPv6 栈
```

- `lx_os_net_attach` 在 `apollo_lx_net_early()`（`hakios.apollo_lx.c:548`）创建 en0，并在 `lx_station_offer()` 里再次确保；w20 L153 `net: en0 attached on the phone's radio (ath11k, QCA6390) (a radio), link down` 已出现。
- 数据帧不经过 `HakiosWLAN` IOKit 或 `sweet_wifi.c`。`hakios.wlan.cpp` 是 0182 加的 IOKit 标识/属性；`sweet_wifi.c` 只到 W1–W4 资源与 probe；`hakios.apple80211.c` 是控制面。真正的桥是 `hakios.apollo_lx.c` 的 `lx_link`/`lx_os_net_*` + `lx_80211.c` + `hakios.net.c`。
- `lx_station_send()` 只有在 `radio->joined` 为 true 时接受帧，否则返回 `ENETDOWN`；`ethernet_send()` 要求 `vif`、`sta` 非空。这正好把 en0 数据面与 4-way 完成绑定。
- 发送时候 `ethernet_send()` 设置 `IEEE80211_TX_CTL_HW_80211_ENCAP`，并把 `control.hw_key = radio->pairwise_key`。**Ethernet encap 路径下 `ath11k_dp_tx()` 不拿 `skb_cb->cipher` 设置 `ti.encrypt_type`**（只有 RAW encap 在 `dp_tx.c:155-165` 才按 key 选择 cipher）；Ethernet 帧由固件用已安装的 key 加密，组播/广播使用 AP peer 的 `mcast_keyidx`/`sec_type_grp`（TKIP_MIC）。所以 `pairwise_key` 指针在广播帧上看起来是“错 key”，静态看是无害的（因为 Ethernet encap 忽略它）。这也意味着：**DHCP/ARP 的广播帧能否发出，取决于 group key 是否已正确下发固件（`group_index`、peer BSSID）**。
- TX 队列 256 帧（`LX_QUEUE`，`hakios.apollo_lx.c:460`）；满/超长就丢，TCP 重传。`lx_station_say()` 周期打印 `sent / sent_lost / received / received_group / eapol / rekeys`。注意 `sent++` 在 `ethernet_send()` 调 `ops->tx` 之前就加；`sent_lost` 只计 `frame_new` 等入口失败，不等于空口失败；要严格看 `net_trace` / `net` 计数 / `received`。
- RX：`RX_FLAG_8023` 快路径直接当 Ethernet 交给 `ethernet_received()`；组播/广播 TKIP 在 `dp_rx.c` 由固件/驱动解密后保留 IV 头（`fill_crypto_hdr`：置 `MIC_STRIPPED|ICV_STRIPPED`，不置 `IV_STRIPPED`），`to_ethernet()`（`lx_80211.c:772-796`）在 `(control & 0x4000) && !cipher_header_gone` 时多算 8 字节 TKIP IV 并剥除；这与 `RX_FLAG_IV_STRIPPED` 语义配套。如 gcc 组 TKIP RX 路径异常，先怀疑这里和 `dp_rx` flag。
- `RX_FLAG_MMIC_ERROR`：`linuxkpi_ieee80211_rx()` 直接丢帧并打 `lx: A FRAME FAILED TKIP'S MICHAEL CHECK: dropped`（L925-930）。`lx` 没有实现 TKIP countermeasures（未在 0189 范围），若反复出现该日志，除排查 key 外还要记安全缺口；首次 bring-up 不应出现。
- `ethernet_received()` 对 data 只在 `radio->joined` 后计数并送 `lx_os_net_input`；EAPOL 例外。`ethernet_send()` 用于 M2/M4 和 group rekey，M2/M4 尚未安装 pairwise/group key 时也走同一路径（固件按 open 发 EAPOL）。
- AP 发 DEAUTH/DISASSOC（`management_received` L893-902）会打印 `lx: THE ACCESS POINT DEAUTHENTICATES/DISASSOCIATES US, reason N`、置 `joined=false`、`lx_os_net_link(0)` 并上报 link 事件；若 joined 后马上掉线，先搜这条。

### 2.2 中断 / ring / NAPI / AON

- W3 已把 GIC SPI（800+v）、CE/data-path 中断接入 xnu IRQ 线程；w20 L569 是 GIC distributor 写入，L585 `radio is started: 0`，L589 W3 DONE；L4148 显示各 vector 中断计数和 `the thread found 5950 times work no interrupt had brought`（轮询补偿）在运行。
- `ath11k` ring 由 `ath11k_core_init`/`ath11k_dp_alloc` 等建立；`lx` 侧 `lx_bus` 已启动 copy-engine 与 RX/TX ring（w20 L564 `the driver starts the bus: buffers for the copy engines...`）。`wifi_station=1` 的 `add_interface` 已成功，`SUPPORTS_TX_ENCAP_OFFLOAD`/`RX_DECAP_OFFLOAD` 使 `vif->offload_flags` 打开（w20 L586 `Ethernet frames to the firmware, from it`）。
- 未发现 joined 后还需要额外 enable 的 AON/PM 步骤。当前移植**没有实现 runtime PM/睡眠唤醒省电**；首轮验证请保持亮屏/常开。若未来锁屏后断流，那是 PM/AON 问题，不应混入“刚 join 能否上网”的判据。

---

## 3. en0 link、configd、DHCP/ARP/IPv6

### 3.1 link up 之后发生什么

`station_join()` 成功路径：

1. `lx_station_state(AUTHORIZED)` → `radio->joined=true`；
2. `lx_os_net_link(1)` → `apollo_lx_os_net_link()`（`hakios.apollo_lx.c:558`）→ `hakios_net_link_state()` → `hakios_net_link_state_unit()`（`hakios.net.c:303-313`）：
   - `n->up = true`；
   - 打印 `net: en0's link (the phone's radio (ath11k, QCA6390)) is up`（`n->link->name` 见 `apollo_lx.c:516`）；
   - `net_link_event(ifp, KEV_DL_LINK_ON)`：`KEV_VENDOR_APPLE / KEV_NETWORK_CLASS / KEV_DL_SUBCLASS` + `net_event_data{if_family, if_unit, if_name}`，`ifnet_event()` 发出；
3. `lx: THE NETWORK IS JOINED: frames can pass`（顺序在 `net:` 行之后，因为 link 通知先做）。

**关键门控**：`net_output()`（`hakios.net.c:143-165`）只有在 `n->up` 为 true 时才 `bpf_tap_out`、trace 并调用 `n->link->transmit()`；否则只 `dropped_out++`。因此 join 之前就算 configd 或别的东西发 DHCP/ARP，也会被静默丢弃；link up 才打开 TX 门。若加入后仍完全看不到 `net_trace` 出包，先确认 `n->up` 已翻（如无 `net: en0's link ... is up`，就是 bridge/link 回调没走到）。

`hakios.apple80211.c` 事件面：join 成功 `JOIN_DONE` 的 `join_result=1`；`get 21 (ASSOCIATE_RESULT)` 应返回 1（旧失败二进制是 2/9/21 等），`get 1 (SSID)/13 (state)/2/4/16/103` 等依赖 `HAKIOS_STA_JOINED` 的 get 不再 `error 6`；`get 12` 能力位保持 0188 的集合（TKIP/Michael 已含，PMF/SAE 不含）。这些是 wifid/SpringBoard 看到“已关联”的信号，但**不等于拿到 IP**。

### 3.2 configd 已经知道 en0（m7c10 证据）

w20 里与 configd 有关的行：

- L1087 `exec configd`；L1100 `exec wifid`；
- L1569/1570 `SWEET NET: configd lo0 add address 127.0.0.1`、`configd route add 127.0.0.0 ...`；
- L1659 `HakiosWLAN: a user client of type 0 is asked for: there is none`；
- L1660 `apple80211: configd gets 12 (CARD_CAPABILITIES), value 0, 13 bytes: answered`；
- L1661 `apple80211: configd gets 1 (SSID), value 0, 32 bytes: error 6`（还没 join）；
- L1686 `SWEET NET: configd route add 224.0.0.0 gw 0.0.0.0 ifindex 0 flags 0x901`；
- L1731/1732/1733 再次 HakiosWLAN user client / get 12 / get 1；
- L1738 `SWEET NET: configd en0 delete address 192.0.0.2`。

解读：configd 不只是看见 en0，它还通过 HakiosWLAN/apple80211 查询过能力，并给 en0 配过 IPv4（192.0.0.2）后删除（link down 时清掉）。**日志没有直接打印 “Wi-Fi service” 名称，也没有 DHCP 行**，不能把 `delete 192.0.0.2` 当成最终失败；它发生在 join 之前。需要真机看 link up 之后 configd 是否新增地址/路由。

### 3.3 DHCP 由谁做，需要什么

- `wifid` 不做 DHCP；真正做的是 `configd` / `IPConfiguration`。这份认识来自 upstream `userland/src/net_test.m:192-238, 382-430` 的注释与实现：
  - 有 IOKit 对象（`hakios.wlan.cpp`）时，configd 自己建 “Wi-Fi” service，**“That service runs DHCP by itself”**；
  - `net_test wifi` 只是给“没有 IOKit 对象的 kernel”的兜底：轮询 dynamic store `Setup:/Network/Service/[^/]+/Interface` 中 `DeviceName == "en0"`，找不到才调 `dhcp("en0")`；后者是向 `com.apple.network.IPConfiguration` 发 Mach 消息 `20011`，binary plist `{ConfigMethod=DHCP}`，**不是 net_test 自己发 DHCP**；
  - 并且 `net_test wifi` 只在 boot-args 有完全匹配 `wifi=1` 时才执行。我们的 boot-args 是 `sweet_wifi=6 ... wifi_station=1 ...`（w20 L729），**没有 `wifi=1`**，所以 `net_test` 即使存在也不会自动跑；PDRM00 的 stock rootfs 里也未在日志看到 `/redwood/bin/net_test` 或 `com.hakios.wifi`。这条只需作为参考，不是必须补的步骤。
  - `wifid` 判定接口“usable”还要求地址出现在 settings 名称为 `en0` 的服务下；若 service 缺失，可能表现为已 join/已 link 但 Settings 一直转圈（net_test 注释描述）。

- 既有桥已提供 DHCP 所需内核面：
  - BSD ifnet：`hakios.net.c:350-430`，`ifnet_attach`（L406）、`bpfattach(ifp, DLT_EN10MB, ETHER_HDR_LEN)`（L414）、`ether_add_proto`、`net_ioctl`（SIOCSIFFLAGS/SIOCGIFMEDIA 等）；
  - **BPF 已 attach 到 en0**；PF_ROUTE/PF_INET 路径在 w20 已被 configd 自身验证（configd 加了 lo0/224.0.0.0 路由、给 en0 配了 192.0.0.2）；
  - `sweet_usb.c:1034-1079` 是同仓库先例：`ue0` 用 `ifnet_allocate_extended` → `ifnet_attach` → `proto_plumb(PF_INET)`，并静态配 192.168.7.2。`hakios.net.c` 省略了 `proto_plumb(PF_INET)` 而是用 `ether_add_proto` + configd 配置，w20 的 `configd en0 ... 192.0.0.2` 说明 IPv4 已挂上；
  - apollo 上游端口本身带有 `hakios.net.c`、`net_test.m`、`com.hakios.wifi.plist`，README 以能联网为目标；W3 里已把这些对象随 0173/0175 等链引入（具体补丁号见 `M10-wifi-w3-*`）。
  - 注意：XNU 这里 en0 是 **BSD ifnet**（`ifnet_attach` + `bpfattach`），不是 macOS 的 IONetworkInterface 驱动模型；不要去找 IONetworkingFamily 类。

### 3.4 ARP / IPv6 / DNS

- **ARP**：DHCP 之前/之后都需要，广播帧走 en0 → lx → FW group TKIP。若 group key 或广播 TX 有问题，DHCP 和 ARP 会一起失败；反之若看到 ARP 解析成功，说明组播 TX/RX 已经通。
- **IPv6**：en0 是 Ethernet ifnet，IPv6 与 IPv4 共用 `ether_demux`/`ether_add_proto`；未发现额外代码缺口。w20 因为 link down，日志里没有 IPv6 证据。首轮可先用 IPv4 验证；若 IPv4 正常但 IPv6 无地址，再作为 P2 看 configd 的 IPv6/RA 配置（`net_trace=1` 会打印 IPv6/ICMPv6），不需要预先写内核补丁。
- **DNS/默认路由**：由 configd/IPConfiguration 在拿到 lease 后写路由/解析器；`net_names=1` 时 `trace_frame()` 会打印 `net: asks for the name ...` 与 `net: connects to a.b.c.d port P`（最多 3000 次），是判断 TCP/DNS 是否出网的直接证据。`net_trace=N` 打印前 N 帧双向 IPv4/ARP/IPv6 摘要。这两个都是既有 boot-arg，不需要新补丁即可加来观察。

---

## 4. m7c10/m7c9 日志：joined 前最后状态与缺失步骤检查

- 仓库实际有 `logs/serial-root29w20.txt`（m7c10，6057 行按 LF）和 `logs/serial-root29w21.txt`（更短的早先捕获，2335 行；没有 Wi-Fi join 过程）。**没有 `serial-root29w19.txt`**；lead 消息里的 m7c10/m7c9 与 w19/w20 的对应关系不影响下面按文件名的结论（w20 是唯一有完整 join 尝试的日志）。
- w20 启动/注册：L585-586（radio start=0、station interface added=0，Ethernet 双向 offload）、L588 `apollo_lx_start: 0`、L589 W3 DONE、L569 GIC、L4148 中断计数。**没有缺失的 data path 初始化或 add_interface 步骤**。
- w20 joined 前最后状态：
  - L4985/4986 wifid `set 20 (ASSOCIATE)` 592 字节；L5061 scan 听到目标；L5094 被下一条记录在 CR 捕获中回退覆盖（只能看到 “THE SCAN HEARD 33 NETWORKS ... the strongest at...”）；L5095 `a join is over, 45`（45 s 超时），L5096 `get 21 value 2`。
  - L5438/5439 第 2 次 join：可见旧二进制的拒绝串 `... IT CANNOT BE JOINED: it ciphers frames to everybody with something other than CCMP (TKIP, for old`（`\r` 覆盖后的前缀），L5440 `a join is over, 45`，L5442 `get 103 ... error 6`。
  - L5741-5743 第 3 次是 32 字节 open 网络，`lx: a network without WPA2 and a passphrase is asked for: that is not built`，L5744 45 s。
  - L4146 周期状态：`lx: the network is NOT joined, 0 s after it was joined: 0 frames sent (0 could not be), 0 received for us and 0 sent to everybody; 0 messages of the handshake, the group's key changed 0 times; ...`（这是 link down、从未join 的形态）。
  - L729 boot-args 含 `sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a`；L149 `boot-arg sweet_wifi=6: probe up to W3`。
- 所以旧日志的失败是**单点**：旧二进制在 `protection()`/`station_join` 阶段就因 group TKIP 拒绝，没走到 auth/assoc/4-way；不是数据面/中断/校准缺失。0189 之后应至少能越过该检查。
- 若新构建仍然打印旧串 `something other than CCMP (TKIP, for old`：**先确认真机跑的是 0191 带新 prebuilt 的 kernel，而不是旧镜像**；这篇笔记不把旧串当作代码现状。

---

## 5. 真机验证分流判据

> 建议 boot-args 仅追加 `net_trace=1 net_names=1`（纯日志；已有 `net_trace`/`net_names` 的解析在 `hakios.net.c:434-439`）。不要改 `sweet_wifi=6 wifi_station=1 wifi_mac=...`。按以下顺序读日志。

| # | 观察到的日志 / 现象 | 卡点 | 含义 / 下一步 |
|---|---|---|---|
| 0 | 仍出现 `something other than CCMP (TKIP, for old` 或 `THE NETWORK IS JOINED` 完全不出现且 `get 21=2` | 构建/旧二进制 | 先核对 0191 镜像/新 `ath11k-apollo.o`；不是 4-way 问题 |
| 1 | `lx: the network that is wanted ... IT CANNOT BE JOINED: ...`；或 `THE NETWORK THAT IS WANTED WAS NOT HEARD` | RSN/目标选择 | 看 `IT CANNOT BE JOINED` 的 `obstacle` 文案（PMF、pairwise 非 CCMP、无 passphrase）；本次旧日志是 group TKIP 拒绝。若是 `NOT HEARD`：扫描/BSSID 不匹配，检查 wifid 选的 AP 是否在 scan 里 |
| 2 | 已 assoc，但 `THE HANDSHAKE DID NOT COME THROUGH ... (0 of its messages came)` + `the access point did not begin it` | 4-way / EAPOL RX | M1 没进 lx。查 `lx: the handshake` 是否一条都没有；查 unicast EAPOL 是否以 `RX_FLAG_8023` 到 `ethernet_received`；AP 可能要求 PMF/FT/其它安全 |
| 3 | `NOT GOOD: its signature is not right (a wrong passphrase gives this)` | 凭据/PMK | 密码或 SSID 不匹配（wifid 请求凭据）；不是数据面。核对 Settings 输入/PMK 派生；不要先改 lx 数据路径 |
| 4 | `NOT GOOD: its key data does not unwrap` / `there is no group key in it` / `its length is not a key message's` / `its counter is not beyond...` | M3/TKIP KDE 解析 | 0189 的 `lx_wpa.c` 边界问题（TKIP group key data 32 字节、KDE 偏移、replay 初始化）；用 0198 最小修 `lx_wpa` |
| 5 | `NOT GOOD: ...` 指向 M2 未被回答，或 `our message 2 was not answered (a wrong passphrase gives this)` | M2 TX / AP 拒绝 | 先确认 M2 是否由 `ethernet_send` 发出（`eapol`/`sent` 计数）、AP 是否回 M1 重试；若 `sent` 不涨查 `ethernet_send`/TX；若是 AP 回 deauth，看 `THE ACCESS POINT DEAUTHENTICATES...` |
| 6 | `THE GROUP'S KEY IS %u BYTES, not the 32` | group key 长度解析 | 修 `lx_wpa.c`/`lx_80211.c` 中 TKIP KDE 解析（应为 32 字节）；不是 ath11k 加密问题 |
| 7 | `THE KEYS ARE GIVEN TO THE DRIVER ...: <非0>` 或 `cannot install key for non-existent peer` | key_set / peer | 看 `ath11k` warn；确认 `vif->bss_conf.bssid` 已设（L1714）、AP peer 存在；分别看 pair/group `key_set` 返回值；可能需修 `key_set` 顺序/peer 地址/group index |
| 8 | 已 `THE NETWORK IS JOINED`，随后出现 `lx: A FRAME FAILED TKIP'S MICHAEL CHECK: dropped` | RX TKIP MIC | 组密钥/RX 解密不对（或 AP 侧真的 MIC 错）；先核对 group key/index、RSC；这是 RX 层，不是 en0 桥。注意无 countermeasures |
| 9 | 有 `THE NETWORK IS JOINED`，但**没有** `net: en0's link (... QCA6390) is up` | link 通知 | 查 `lx_os_net_link`→`apollo_lx_os_net_link`→`hakios_net_link_state_unit`；看 w20 L153 `en0 attached ... link down` 是否存在、`lx_link_attached` 是否 true。若仅此处断，0198 修桥/回调（小补丁） |
| 10 | 有 `net: en0's link ... is up`，但无 DHCP 包、也没有新的 `configd en0 add address`/默认路由（只有旧 L1738 的 `delete 192.0.0.2`） | configd/KEV/service | 先看 `net_trace=1` 是否有任何 en0 出包；若 0 包，查 KEV 是否到达 configd、configd 是否建了 en0 service（`net_test store`/`waitaddr` 若 rootfs 有）；这是用户态/服务问题，不是 802.11 TX/RX。0198 可做 helper（参考 `net_test.m dhcp` 的 Mach 消息）或修 IOKit 属性 |
| 11 | `net_trace` 看到 DHCP DISCOVER/ARP 出包，但无回包/OFFER；`lx` 的 `sent` 涨、`received_group` 不涨 | TX 广播/组密钥 | 看 `sent_lost`（lx 队列满）、`group_index` 与固件 `mcast_keyidx`、TKIP group key 是否真下发成功。若 `sent` 不涨且 `dropped_out` 涨，回看 `n->up`；若 `sent` 涨但空口无包，重点查 `group_index`/TX key/mcast（0198 可能改 key 安装或 TX 路径） |
| 12 | 出包后 `received_group` 涨，但 DHCP 仍失败，或 `net_trace` 看不到回包 | RX 组播/TKIP | 对照 §2.1 的 `to_ethernet` 8 字节 IV 逻辑、`dp_rx` 解封装 flag；查 `MICHAEL CHECK` 日志；若 RX 已进 `received_group` 但 `ethernet_received` 未转 `lx_os_net_input`，查 `joined` 与长度；0198 修 RX 路径 |
| 13 | configd 添加了 DHCP 地址/默认路由，但 DNS/Internet 不通 | configd/路由/DNS | 用 `net_trace=1 net_names=1` 看 `asks for the name ...`、`connects to ...`；查是否 NAT/上游 AP 限制、DNS 配置；不是 802.11/en0 数据面 |
| 14 | 已 DHCP，但 Settings 仍转圈/显示异常 | wifid/service 绑定 | wifid 需要地址在 settings 名称 en0 的 service 下（net_test 注释）；检查 configd dynamic store / service 创建；0198 视情况补 userland/IoK 属性 |

**最省事的首轮验证顺序**：先只加 `net_trace=1 net_names=1`，看 ① `THE NETWORK IS JOINED` → ② `net: en0's link ... is up` → ③ 是否有 DHCP/ARP 出包、地址/路由 → ④ `net_names` 的 DNS/TCP。任何一步缺，按上表落在哪层；不要一看到“不能上网”就先改 `hakios.net.c`/ath11k。

---

## 6. 建议补丁编号排期

按当前 lead 给出的计划（0192 相机、0193/0194 GPU、0195/0196 BT、0197 H2）：**wifi 数据面不预占编号；先让 0191 真机给证据。**

| 编号 | 内容 | 触发/备注 |
|---|---|---|
| 0191 | 含 0189 TKIP 重编 prebuilt 的验证构建 | 先跑；重点只看 `THE NETWORK IS JOINED`、4-way 行、en0 link up |
| 0192 | 相机 C1（按计划） | 不变 |
| 0193 | GPU G1（按计划） | 不变 |
| 0194 | GPU G2（按计划） | 不变 |
| 0195 | BT B1（按计划） | 不变 |
| 0196 | BT B2（按计划） | 不变 |
| 0197 | H2（按计划） | 不变 |
| 0198 | **条件槽：wifi-postjoin-1** | 仅当 0191 join 成功但 §5 判据指向需补丁的最小项（`lx_wpa`/group key、link 事件、DHCP helper、TX/RX 单点之一）。不是“数据面大补丁”；若 0191 全通，优先把 0198 让给别的模块或后续 IPv6/PM |
| 0199 | 可选：wifi-postjoin-2 / 验证 helper | 仅当 0198 需要拆分，或需 `net_test` 式用户态 DHCP/诊断 helper；否则释放 |

- 若 0191 的 join 本身失败：**wifi join 修复优先级高于相机等新功能**，尽早作为末尾新补丁（具体编号由 lead 在不改既有补丁上下文的前提下安排），不要等 0198。
- 不建议预写“wifi 数据面 0198 + DHCP 0199”两个大补丁：静态代码已显示数据面/桥接/BPF/路由都具备，预先大改反而增加回归面。经验证的缺口出在哪，0198 就只修哪。

---

## 7. 代码与日志定位索引

- 日志：
  - `logs/serial-root29w20.txt`：m7c10；L149/L729 boot-args；L153 `en0 attached ... link down`；L569 GIC；L585-586 radio start/station interface；L589 W3 DONE；L1659-1661/L1686/L1731-1738 configd；L4146 周期“NOT joined”；L4148 中断；L4985-4986 set20；L5094-5096 第一次 join 45s；L5438-5442 第二次 TKIP 拒绝；L5741-5744 open 拒绝。
  - `logs/serial-root29w21.txt`：短捕获，无 join；`serial-root29w19.txt` 不存在。
- 控制面/桥：
  - `xnu/files/bsd/dev/hakios.apple80211.c:514-568` `set_join`；`:240-330` `elements_for_ios`/`give_network`/能力位（0188）；`:616-640` 事件。
  - `xnu/files/bsd/dev/hakios.sta.c:281-298` `hakios_sta_ask_join`；`hakios.wlan.cpp`（0182 IOKit nub）；`xnu/files/bsd/dev/hakios.net.c`（en0）。
  - `devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_lx.c:417-451` `fw/network`（仅 `wifi_join`）；`:460-513` lx queue/transmit；`:515-571` `lx_link`/net attach/link/input；`:548-555` `net_early`。
- lx：
  - `/root/work/w3/hakios-apollo/devices/mi-10t/wifi/lx/src/lx_bus_pci.c:846-863` `wifi_station`/`wifi_join` 分支。
  - `wifi/lx/src/lx_80211.c:747-762` `ethernet_send`；`:772-796` `to_ethernet`；`:799-833` `handshake_message`；`:837-845` `ethernet_received`；`:918-943` RX 入口；`:948-997` `station_up`；`:1286-1322` `request_elements`；`:1411+` `key_set`；`:1458-1472` `group_rekey`；`:1614-1888` `station_join`；`:1894-1916` `lx_station_join`（`fw/network` 旧路径）；`:1920-1930` `lx_station_say`；`:1952-1960` `lx_station_send`；`:2037-2050` `boundary_join`；`:2130-2145` `lx_station_offer`。
  - `wifi/lx/src/lx_wpa.c:495-581` 4-way/TKIP group 处理；`wifi/lx/src/lx_bus.c:860` `lx_transmit`。
- ath11k（W3 构建树）：
  - `/root/work/w3/hakios-apollo/xnu-deps/build/ath11k-apollo/src/ath11k/mac.c:4480-4650` `ath11k_mac_op_set_key`；`:6513-6558` `ath11k_mac_op_tx`；
  - `dp_tx.c:61-79` cipher→encrypt type；`:144-165` RAW 才用 `skb_cb->cipher`；`dp_rx.c` `undecap_eth`/`fill_crypto_hdr`/MIC error 处理。
- 既有网络先例：
  - `/root/work/w3/xnu/bsd/dev/sweet_usb.c:1034-1079` `ue0` ifnet + `proto_plumb(PF_INET)`；
  - `/root/work/w3/xnu/bsd/dev/hakios.net.c` 在 W3 树中；上游 `/root/work/w3/hakios-apollo/userland/src/net_test.m`（DHCP/`store`/`waitaddr`/`tcp`/`fetch` 参考）。
- 相关笔记：`notes/M10-wifi-tkip-prep.md`（0189 设计与预期握手日志）、`notes/M10-wifi-join-userspace.md`、`notes/M10-wifi-w3-plan.md`、`notes/M10-wifi-w3-gaps.md`、`notes/M10-wifi-w2b-plan.md`、`notes/M10-wifi-w3-ipcr.md`。
