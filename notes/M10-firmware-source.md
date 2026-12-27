# PDRM00 固件来源记录（ColorOS 13 官方全量包，2026-12-27）

来源：`D:\刷机\PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip`（9,795,287,180 B，ColorOS 13 / 2025-06 构建，OPPO Reno5 Pro+ PDRM00 国行全量包）。zip 内是分镜像目录（IMAGES/RADIO/…），以下从其中三块镜像只读提取：

| zip 条目 | 大小 | 解出方式 | 文件系统 |
|---|---|---|---|
| `RADIO/modem.img` | 192,950,272 | 直接 FAT16 挂载 | image/qca6390/ |
| `RADIO/bluetooth.img`（= `RADIO/BTFM.img`） | 454,656 | FAT16 挂载 | image/ |
| `IMAGES/odm.img` | 1,094,435,112（sparse） | unsparse → EROFS 挂载 | firmware/, etc/wifi/ |

## wifi/（modem.img → image/qca6390 + odm/etc/wifi + linux-firmware）
- `amss20.bin` 4,372,624 B sha256 `6397b0d01af8de309630def086c975bbcb2775c2cdcfce033c0d66134eaa006f`（ColorOS 13 版，2025-06-17 时间戳；部署名 amss.bin）
- `m3.bin` 266,684 B sha256 `ffde756249606a38a34474f0a18d023c15e5d44953f77c6adcd28d2a8842bd49`
- `board-2.bin` 231,980 B sha256 `4aa9f0fe15e9e2b6f9bb13b7187ed8ce035d9d46fb65fac5d5eba2c4e7edc091`（linux-firmware ath11k/QCA6390/hw2.0，公开下载）
- `bdwlan.elf` 57,932 B sha256 `7fdcdadb0b12b5e7e8cc5b71a7b429ed02aaf8d65edabcec2a97ad49db95e251`、`bdwlan.e01..e1a`、`bdwlan.e25`（各 57,932 B，modem.img image/qca6390/ 内；PDRM00 没有 bd_j3s.elf，板文件命名是 bdwlan.elf）
- `Data.msc` 650,488 B sha256 `a78174de604937776e4110e70f471d3427f7897091c8ab9fa37ccd815cfa3157`（modem 目录内）
- `wifi/odm/`（odm.img etc/wifi/）：
  - `regdb.bin` 19,348 B sha256 `f9bc516ad0a883f38f694ff53a5856afa41704cad29bbe49422051aa0f74bc90`
  - `bdwlan.elf` 57,908 B sha256 `b712051e0e0212e6484d55991389100c9f8f7a31837b26ec1686f2e109a16b0f`（odm 版，与 modem 版略不同 24 B 差，先保留两份）
  - `bdwlanu.elf` 57,908 B sha256 `7b4605f6600c01d03e7a3d37e1907e8252ce4576082b7435ded356a38922900e`
  - `bin_version`、`regdb_version`
- `wifi/old-superseded/`：之前 `research/fw-pdrm00/wifi/amss20.bin`（4,323,472 B sha256 46c760fb…）与 `m3.bin`（sha256 c8fd9f3b…）——旧版（早先从手机拉取），已被 ColorOS 13 版替代但留档。

## bt/（RADIO/bluetooth.img → image/）
- `htbtfw20.tlv` 205,836 B sha256 `e4d3d107db0e5e76b4d4ee14961c35bdeeb3533f316c6ed23546ea120eaad286`
- `htnv20.bin` 5,815 B sha256 `ad187a1d94c60cb39fd7bb30e1ddbb0c5dffbebc4e61f474dab21d482644eb1b`
- `htbtfw10.tlv` 129,964 B sha256 `c6ac59eaa877786f0c883ce087816d8882e06f4850afd36ec1fcc5c2e0b72c5c`
- `htnv10.bin` 3,569 B sha256 `c7dabb873d4f3e60e698c9ec1521a0ede4f48fe58936aec2c9f0ebc0166c8d28`
- `htbtfw20.ver` 36 B
- 旧 `research/fw-pdrm00/bluetooth-partition.img` 24 B 是坏 dump，可忽略。

## haptic/（odm.img firmware/）
- `aw8697_haptic.bin` 5,765 B sha256 `7b2b4df43c4a6ee4ea1ee8de6be67f0dc8242847dcc906486e2973a289df7be1`
- `awinic_haptic_params.bin` 3,980 B sha256 `917c16c379f866e925f6f0ebb02e238422602ac5fa1d82d0099fa801c1e1117b`
- `awinic_haptic_gun_params.bin` 1,536 B sha256 `14e582415a983bde40f2c179fcee60232be53a0d08f76bb6ef4138e0d36e2ef6`
- `aw8697_listen_pop_53.bin` 48,000 B sha256 `ff50f82ab52947af6257ef831fc5e2d27545bad97ab0b8fa12ee224bb7778800`
- `aw8697_reserved_108.bin` 204 B sha256 `efbd9cf1fbab99e4d7e40153cd0d4fa4e314479e2b84e7b0dae7e259bd3b17f4`
- `aw8697_reserved_109.bin` 204 B sha256 `a334755e6c49a5f8d84a829db0dc8d15a6e3503dfc90613bafc1db7297bdb005`
- `tfa98xx.cnt` 3,979 B sha256 `87f0000376a08f4d073af3e9b9aa18b975cc0a133031f20b8ac796bc39f572d3`（扬声器校准参数，odm firmware/；注意和 rootfs 里已有的 TFA 校准区分）

注：odm.img `firmware/` 里还有 800+ 个 `aw8697_*_RTP_*.bin` 触感波形（未拷）。
