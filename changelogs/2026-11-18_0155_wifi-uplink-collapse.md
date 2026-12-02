# 2026-11-18 01:55 — WiFi 上行塌陷现场记录（ath11k / mt_wifi）

## 变更内容

无代码、无配置变更。记录 2026-11-18 凌晨在两台设备上观察到的
“下行正常、上行塌陷、重启无线后恢复”现场，供后续定位。

## 背景

同网段三台机器，其中两台相距不到 2 米：

| IP | 型号 | 系统 | 无线 | 角色 |
|---|---|---|---|---|
| 192.0.2.150 | JDCloud RE-CS-02（AX6600-P1） | LibWrt 25.12-SNAPSHOT r0-6c363ce | IPQ6018（phy0/phy1）+ QCN9074（phy2），ath11k | 故障 A |
| 192.0.2.151 | JDCloud RE-CS-02（AX6600-P2） | LibWrt 25.12 | 同上 | 噪音遥测 |
| 192.0.2.146 | CMCC RAX3000M | ImmortalWrt 25.12-SNAPSHOT r0-458d2f7 | MT7981，mt_wifi | 故障 B（未动现场） |

- `.146` 与 `.151` 物理距离 < 2 m。
- mt_wifi 没有噪音/底噪接口，环境噪音数据只能取自 `.151` 的 5G#2。
- 两台 CS-02 的 5G#2 都是 QCN9074 + HE160，160 MHz 块都是 36–64
  （center 50 / 5250 MHz）。

## 测试方法

iPhone 作为 STA，LAN 内 LibreSpeed 测速（等效 iperf），不经过 WAN。
A、B 两个现场的数值都来自同一测试方式，因此排除“宽带上行套餐”因素。

## 现场 A：192.0.2.150（ath11k）

### 现象

- 5G#2（`phy2-ap0` / `Aliyun-Connect3`）：LibreSpeed LAN 下行 < 400 Mbps，
  上行 < 100 Mbps。
- 在设置里把信道 44 改成 40 后，恢复到约 1.2 Gbps。

### 信道关系

```text
旧配置（/var/run/hostapd-phy2.conf.prev）
  channel=44
  ht_capab=[HT40+]
  vht/he_oper_centr_freq_seg0_idx=50

新配置（当前）
  channel=40
  ht_capab=[HT40-]
  vht/he_oper_centr_freq_seg0_idx=50
```

44 和 40 都落在 36–48 这半边，500 kHz 上属于同一个 160 MHz 块：

```text
160 MHz: 36–64，center 50 = 5250 MHz
primary: 44 或 40
```

`iw dev phy2-ap0 info`：

```text
channel 40 (5200 MHz), width: 160 MHz, center1: 5250 MHz
```

### 切换日志（关键）

```text
01:28:10 hostapd: Restart interface for phy phy2
01:28:10 hostapd: phy2-ap0: interface state ENABLED->DISABLED
01:28:11 hostapd: phy2-ap0: AP-DISABLED
01:28:17 hostapd: DFS-CAC-START freq=5200 chan=40 ... cac_time=60s
01:29:18 hostapd: DFS-CAC-COMPLETED success=1 ... radar_detected=0
01:29:18 hostapd: phy2-ap0: AP-ENABLED
```

- 实际是 **整个 phy2 被 remove + re-add**，不是 CSA 无感切换。
- 因为 HE160 覆盖 DFS 52–64，还要做 **60 秒 CAC**。
- 从 01:28:10 到 01:29:18，5G#2 上所有 VAP 不可用约 68 秒；
  2.4G（phy1）和 phy0（149）不受影响。

### 信道并不拥挤

```text
ch 40 (5200): busy 131639 / 1525939 ms ≈ 8.6%
ch 44 (5220): busy  22796 /  785968 ms ≈ 2.9%   ← 44 反而更干净
```

### 其它异常

```text
Invalid regulatory domain detected: CN
WARNING: ... reg_get_max_bandwidth+0x360/0x380 [cfg80211]
ath11k_pci 0000:01:00.0: failed to perform regd update : -22
```

`iw reg get`：

```text
global: country CN
phy#2 (self-managed): country US      ← QCN9074 实际按 US 规则
phy#0 / phy#1: country CN
```

hostapd 同时报：

```text
Can't set DFS state for freq 5180 MHz
Can't set DFS state for freq 5200 MHz
Can't set DFS state for freq 5220 MHz
Can't set DFS state for freq 5240 MHz
```

dmesg 里还有：

```text
ath11k c000000.wifi: Failed to add peer: ... for VDEV: 4
ath11k c000000.wifi: Failed to add station: ... for VDEV: 4
```

### 判断

- 44 → 40 没有改变 160 MHz 块，RF 条件基本等价；44 的 busy 还更低。
- 恢复的原因更可能是 **phy2 整体重启清掉了卡住的驱动/固件状态**，
  而不是“信道变干净”。
- regd（CN 无效、phy2 落到 US）是独立的问题，可能影响信道/带宽/DFS
  的判定，也可能解释“设置 44、UI 显示 36”：36 是 160 MHz 块的起始信道，
  如果状态页确实显示 36，则说明主信道被驱动回退了，需要复现确认。

## 现场 B：192.0.2.146（mt_wifi）

> 用户明确这是“没动过的故障现场”，以下数据均在未重启无线的情况下采集。

设备映射（两台都在 `rax0` 上）：

- **iPhone 16 Pro Max**：`02:00:00:00:00:01` = 198.51.100.216
- **iPhone 18 Pro Max**：`02:00:00:00:00:02` = 198.51.100.55

### 现象

- 5G（`rax0` / `<SSID>`）：LibreSpeed LAN 下行 745 Mbps，上行 40.2 Mbps。
- 5G 配置：ch40 / 5200 MHz / HE80 / country CN。

### 现场数据

`iwinfo rax0 info`：

```text
ESSID: "<SSID>"
Mode: Master  Channel: 40 (5.200 GHz)  HT Mode: HE80
Tx-Power: 23 dBm
Bit Rate: 1201.0 MBit/s
```

`iwpriv rax0 stat`：

```text
CurrentTemperature              = 48
Tx success                      = 606087
Tx fail count                   = 54930, PER=8.3%
Rx success                      = 520108
Rx with CRC                     = 98865, PER=15.9%
Rx drop due to out of resource  = 0
Rssi: -50 -48 -48 -109
Last TX Rate                    = NSS2_MCS10, BW80, 0.8us GI, HE_SU, LDPC
Last RX Rate                    = NSS2_MCS11, BW80, 0.8us GI, HE_SU, LDPC
```

`iwpriv rax0 show stainfo`（MacTable dump，两个 STA）：

```text
MAC               MODE BAND AID WCID BSS PSM WMM MIMOPS RSSI0/1/2/3      PhMd(T/R)   BW(T/R) MCS(T/R)     SGI(T/R)   Idle Rate(T/R)
02:00:00:00:00:02 STA  5G   1   1    5   1   1   3      -50/-50/-51/-109 HE_SU/HE_SU 80M/80M 2S-M10/2S-M11 0.8us/0.8us 479 1080/1201
02:00:00:00:00:01 STA  5G   2   2    5   0   1   3      -48/-49/-51/-109 HE_SU/HE_SU 80M/80M 2S-M10/2S-M11 0.8us/0.8us 480 1080/1201
```

- 两个 STA 都是 2SS / 80 MHz / MCS10–11，PHY 速率 1080/1201 Mbps。
- RSSI -48 ~ -50 dBm，链路电平很好。
- 但 `Rx with CRC` 15.9%、`Tx fail` 8.3%，明显偏高。
- 现场 uptime 约 46 分钟；iPhone（`fa:84:...`）在 01:50:01 重新关联，
  01:52 左右完成上述采集。

### 复测（02:07–02:20，条件不变）

同一位置、同一 iPhone 16pm、同一 LibreSpeed：

| 时间 | 下行 Mbps | 上行 Mbps |
|---|---|---|
| 01:50 | 745 | 40.2 |
| 02:07 | 162 | 10.5 |
| 02:12 | 563 | 39.9 |
| 02:15 | 777 | 39.3 |
| 02:20 | 850–641 | 37.0 |

- 上行除 02:07 的 10.5 外，基本锁在 **37–40 Mbps**；下行在 162–850 之间波动。
- 02:08 现场 mactable：iPhone `fa:84:...` 为 2SS/80M/MCS11，
  RSSI -47/-48/-52，Rate 1201/1201，PSM=0，`i/btwt=0/0`（未协商 TWT）。
- 02:20–02:25 抓到关键变化：iPhone 的 `BW(T/R)` 从 `80M/80M` 变为
  `80M/20M`，`Rate(T/R)` 到 `864/172`，`Last RX Rate = NSS2_MCS11, BW20`。
  即 AP→iPhone 仍是 80 MHz，但 iPhone→AP 掉到 20 MHz。
- 02:16 iPhone 18 Pro Max（`02:00:00:...`，198.51.100.55）：**197 / 30.6 Mbps**。
  它同样在 `.146` 的 `rax0` 上；采样时 `BW(T/R)=80M/80M`、
  `2S-M10/2S-M11`、`Rate 1080/1201`、RSSI -49。也就是说，18pm 在满带宽
  下上行也只有 30.6 Mbps，20MHz TX 不能解释全部问题。
- 02:08 起 `ping 198.51.100.216`：min 2.18 ms / avg 132 ms / max 268 ms，
  0% 丢包；同一时刻网关 192.0.2.1 和 .151 都是 0.7 ms。
  min 2 ms 说明空口本身不慢，130–270 ms 的抖动更像客户端省电/唤醒周期。
- 5G VAP 配置：`beacon_int=150`、`dtim_period=3`、`twt=1`、
  `mumimo_ul=1`、`mumimo_dl=1`、`hidden=1`。
- 空口空闲 5 秒采样：Rx success +498、Rx CRC +134（约 21%），
  说明 CRC 不是测速时才出现，空闲时也持续存在。
- `.146` 没有 SQM/QoS/tc 限速，也没有本地 LibreSpeed 服务；
  `tc qdisc` 只有默认 fq_codel。

### reload 后复测（02:34）

为复现 `.150` 的“重启即恢复”，在 `.146` 上执行了一次整 radio 重启：

```text
02:34:13 wifi down
02:34:16 wifi up
02:34:31 rax0 AP-ENABLED, ch40/HE80
```

两台 iPhone 重新关联后复测：

| 设备 | 下行 | 上行 |
|---|---|---|
| 18pm | 209 | 20.2 |
| 16pm | 169 | 10.4 |

- **没有恢复**；16pm 甚至比 reload 前更差。
- 复测时 mactable 仍是 `80M/80M`、`2S-M10/2S-M11`、1080/1201，
  RSSI -43 ~ -52，说明满带宽/满 MCS 下上行仍只有 10–20 Mbps。
- 结论：`.146` 不是 `.150` 那种“重启清掉卡死状态”就能恢复的情况；
  整 radio 重启无效，下一步改为切 BSSID（强制重新关联）。

### BSSID 切换（02:39）

执行 `/root/rmac.sh`：随机化 `mt7981.dbdc.b0/b1.dat` 的所有 `MacAddress*`，
再跑 `/sbin/wifi`。

```text
rax0 BSSID: 02:00:00:00:00:07 -> 02:00:00:00:00:08
ra0  BSSID: 02:00:00:00:00:06 -> 02:00:00:00:00:09
```

切换后两台 iPhone 都重新关联到 `rax0`：

| 设备 | BW(T/R) | MCS(T/R) | Rate(T/R) | RSSI | ping |
|---|---|---|---|---|---|
| 16pm | 80M/80M | 2S-M11/2S-M8 | 1201/864 | -47 | 3.2–3.9 ms |
| 18pm | 80M/80M | 2S-M11/2S-M10 | 1201/1080 | -50 | 46–148 ms |

- 16pm 的 ping 从 avg 132 ms 降到 3 ms，说明旧关联状态确实被清掉了。
- 18pm 仍有 46–148 ms 抖动，省电/唤醒特征还在。

切换后复测：

| 设备 | 下行 | 上行 |
|---|---|---|
| 16pm | 626 | 38.3 |
| 18pm | 322 | 33.7 |
| 18pm | 516 | 12.1 |

- **BSSID 切换也没有恢复上行**；16pm 在 ping 3 ms、1201/864、80M/80M
  的状态下仍只有 38.3 Mbps。
- 结论：不是旧的关联/BA/省电状态卡住（radio reload + BSSID 切换都无效），
  也不是 PHY/延迟/服务端路径。剩余重点：AP 的 RX/BA/WMM、iOS 侧，
  或 19–21% 的 RX CRC/干扰。
- 下一步必须用非 iPhone 无线客户端，或把两台 iPhone 换到 `.151` 的 5G 复测。

### 对照：iPhone 18 移到 .153（Tenda BE12 Pro）

- `192.0.2.153` = **Tenda BE12 Pro**（MT7992E，Wi-Fi 7 EHT）。
- iPhone 18 移过去后立即测速：**1396 / 1486 Mbps**，上下行对称。
- 同一客户端、同一 LibreSpeed：在 `.153` 上能跑 1.4 Gbps 上行，
  在 `.146` 上只有 12–34 Mbps。客户端、服务端和上游路径都没问题，
  故障锁定在 `.146` 侧（AP RX/BA、mt_wifi 驱动或它的 RF 环境）。

### 重启后（02:53–02:57）

- `02:53:27 reboot`；`02:54:48` SSH 恢复；`02:55` 双频 up。
- BSSID 保持：`rax0 02:00:00:00:00:08`、`ra0 02:00:00:00:00:09`。
- load 3.30 → 0.50，无客户端接入。
- 5G 空闲 `Rx with CRC`：82.8% → 83.3%（10 秒 +468 good / +1617 CRC），
  明显高于重启前的 ~20%。
- `.153` = Tenda BE12 Pro，5G 在 **ch64 / EHT160**，即 36–64；
  与 `.150`（ch40 HE160）、`.151`（ch44 HE160）、`.146`（ch40 HE80）
  完全重叠。四台 AP 共用 36–64，`.146` 的 RX 被强干扰。
- 结论：重启没有恢复，且 5G 空闲 CRC 更高；`.146` 的上行问题不是
  驱动/固件状态，而是 36–64 的共信道/OBSS 干扰（`.153` EHT160 是主要来源）。

### 空口评估（mt_wifi）

mt_wifi 没有真实 noise floor（`iwinfo` 为 unknown，`iw dev/survey` 报
`nl80211 not found`，`iwconfig` 的 Noise level 实际跟随客户端 RSSI），
因此用 **接收 CRC 比例** 作为空口质量依据，并按固定曲线折算成 dBm 估算值。

#### 数据链路

```text
mtwifi_dash.sh  (procd 服务, 每秒)
   -> /tmp/mtwifi_airquality.dat   (key=value, [2g]/[5g] 分块)
        -> rax0_dash.sh             (现场 CLI 看板)
        -> getDbm_mtwifi.sh         (Web API, 瞬时返回)
```

- `mtwifi_dash.sh`：`/etc/init.d/mtwifi_dash`，`S99` 自启；每秒采样，
  维护 30 个样本的滚动窗口；WiFi 比服务晚起来时会重新探测 VAP。
- `rax0_dash.sh`：交互看板；无参数时 2.4G 在上、5G 在下；自动识别所有
  Master VAP，并在标题行列出（如 `2.4G ra0,ra1,ra2,ra3,ra4`）。
  默认刷新间隔 5s（1s 采样会干扰 MT7981 吞吐）。
- `getDbm_mtwifi.sh`：读 dat，不 sleep、不等待 30s，Web API 可高频轮询。

#### 指标

- `per_1s` = 最近 1s 的 `ΔCRC / (ΔOK + ΔCRC)`，反应快，用于现场调位置。
- `per_30s` = 最近 30 个 1s 样本的合计，稳定，用于底噪估算。
- `per_cum` = 开机以来累计，长期趋势参考。
- `per_hist` = 最近 `WINDOW / INTERVAL` 个 `per_1s`（当前 5s × 6 = 30s）。
- `quality`：`per_30s` <5% 优秀、5–10% 良好、10–30% 一般、>30% 差。
- `tx_fail_per`：AP 发送失败率（下行重传）。
- `rssi`：最后一帧的每链信号，不是底噪。

#### 底噪估算

```text
PER <= 1%   -> -110 dBm
PER 60%     -> -90 dBm
PER >= 99%  -> -70 dBm
1–60%:  -110 + (PER - 1) * 20 / 59
60–99%: -90 + (PER - 60) * 20 / 39
```

这是**相对空口质量代理**，不是校准过的仪器底噪；PER 越高，估算值越高。

#### 背景噪声 noise_bg

- `noise`：客户端链路估计；无客户端 `n/a`、`noise_scope=none`。
- `noise_bg`：最近 5 分钟低包络（每个 5s 采样 PER 的最小值），
  始终输出；`per_bg`、`bg_samples` 一起暴露给 API，便于区分
  “客户端链路”和“背景包络”。
- `getDbm_mtwifi.sh` 支持 `DBM_SOURCE=client|bg|auto`。
- 2026-11-19：按下游 API 需求把 `getDbm_mtwifi.sh` 默认改为 `auto`，
  无 STA 也输出背景 dBm；每个 `noise:` 后增加可选行
  `noise_scope: client|bg|none`、`noise_bg: -108 dBm`、
  `sta_count: 3`，旧解析器忽略。`.144/.146/.148/.149` 已更新并验证。
- 2026-11-19：新增 `sta_count`（每 VAP `ubus iwinfo assoclist` 求和，
  缓存 `STA_TTL=30`）；背景低包络不再把“没有收到帧”的空窗算成 PER 0。
  `.144` 17 VAP 一轮约 60ms，`.149` 9 VAP 约 35ms，不锁 I/O。
- 2026-11-19：非 mt_wifi 的 getDbm 也统一输出
  `noise_scope` / `noise_bg` / `sta_count`。QCA/mt76 用同频 AP VAP 的
  `iw station dump` 去重计数；`noise_bg` 保守复制 survey noise；缺值时
  `noise=n/a`、`scope=none`、`sta_count=0`。已测试并部署
  `.145/.150/.151/.152/.153/.155/.156/.23`，endpoint 0.27–0.56s，
  计数与逐 VAP `iwinfo assoclist` 求和一致。
- 2026-11-19：修正文件名。非 mt_wifi 一律用 `/root/getDbm.sh`；BE12Pro
  （`.153`）原来误用 `/root/getDbm_mtwifi.sh`，已改名为
  `/root/getDbm.sh`，并把 `luci.@command[1].command` / `name` 同步改到
  新文件；旧 1915 字节版本保留为 `.bak`。升级后需用
  `uci show luci | grep command` 核对实际路径。
- 客户端的重传仍会污染全局 CRC；低包络降低影响，但不是 per-STA 隔离；
  mt_wifi 没有 per-STA CRC，这是目前最接近背景的代理。
- `.144` 实测：5G 无客户端 `noise=n/a`、`noise_bg=-100`；
  2.4G 有客户端 `noise=-72`、`noise_bg=-73`。
- 下游文档：`docs/api/2026-11-19-mtwifi-noise-api-changes.md`。

#### dat 示例

```ini
# mtwifi air quality (auto-generated)
host=RAX3000M128-2512H
epoch=1794944806
updated=2026-11-18 03:46:46

[2g]
label=2.4G
iface=ra0
vaps=ra0,ra1,ra2,ra3,ra4
mode=Master
ht=HE20
channel=12
freq=2467
frequency=2467 MHz [in use]
noise=-84 dBm
noise_dbm=-84
per_1s=72
per_30s=72
per_cum=75.5
quality=差
tx_fail_per=0.0
rssi=0 0 0 0
rx_rate=
tx_rate=
per_hist=63,72,...

[5g]
label=5G
iface=rax0
vaps=rax0,rax1,rax2,rax3,rax4,rax5
mode=Master
ht=HE80
channel=40
freq=5200
frequency=5200 MHz [in use]
noise=-93 dBm
noise_dbm=-93
per_1s=54
per_30s=54
per_cum=52.1
quality=差
tx_fail_per=13.1
rssi=-46 -43 -53 -109
rx_rate=NSS2_MCS9, BW80, ...
tx_rate=NSS2_MCS11, BW80, ...
per_hist=62,28,47,37,...
```

#### 实测与限制

- `.146`：2.4G 30s PER 73% -> -84 dBm；5G 54% -> -93 dBm；
  `getDbm` 返回 0–1 秒。
- `.149`：2.4G 53% -> -93 dBm；5G 27% -> -102 dBm。
- 四台 5G 的 CRC 都高，`.149` 相对最好，`.148` 最差；是整个 5G 环境
  （邻区 + 自家 AP 重叠）拥挤，不是 `.146` 单机。
- 限制：CRC 包含邻区/beacon；无客户端时新定义输出 `noise=n/a / 空闲`，
  不再假装 -110；估算值不能和频谱仪读数直接比较。
- `.153` 是 MT7992E + nl80211（mt76），不是 mt_wifi，未部署这套工具。

#### .148 5G：auto + HE160 的坑

- `.148` 2.4G 改 `auto` 后 reload，5G（`auto` + `HE160`）被 ACS 滚到
  149；149–165 只有 80MHz，HE160 起不来，最终 `Channel: 0`，5G VAP 挂起。
- 先试 `ch161/HE80`：5G 起来，但 iPhone 在 5.8GHz 只有 -75、
  MCS3/80MHz，测速 127/80。
- 改固定 `ch40/HE160`：iPhone -70、MCS3/160MHz，576/576 PHY，
  测速 **455/403 Mbps**；dat `clients=1 client_rssi=-70 noise=-108`。
- 结论：HE160 必须固定在 36–64 块内（40/44 等），不要用 auto；
  高段 149–165 只能 80MHz，且 5.8GHz 路径损耗更大。

#### .155 5G noise +75：ath11k BDF/校准问题

- `.155`（Aliyun AP8220，ipq807x，ath11k）5G survey 的 `noise` 是
  **+75 dBm**；2.4G 是 -104 dBm，正常。链路本身正常：
  2 个客户端 -61 dBm，866/702 Mbps VHT。
- `dmesg` 关键行：

  ```text
  ath11k c000000.wifi: chip_id 0x0 chip_family 0x0 board_id 0xff soc_id 0xffffffff
  ```

  `board_id 0xff/chip_id 0x0` 是启动时的异常观测；但 5G 数据面随后正常，
  删除 VAP + 完整 reload 后 noise 也恢复，说明 BDF 未必是永久性损坏，
  先保留为背景信息。`+75` 是无效值，不是真实底噪。
- 已安装 `ipq-wifi-aliyun_ap8220`（`board-2.bin` 131176）和
  `ath11k-firmware-ipq8074-ddwrt`（装在老的 `/lib/firmware/IPQ8074/`
  q6_fw/m3_fw 布局）。ath11k 路径下只有 `board-2.bin` 和
  `cal-ahb-c000000.wifi.bin`（128 KB），没有 `amss.bin`/`m3.bin`；
  BDF 版本 2026.05.18 与固件 2026.08.21 也不一致。5G 数据面能工作，
  但噪声校准没有正确初始化。
- survey 的 `channel active time` ≈ 43.9h，与 uptime 一致，说明从开机起就是
  +75，不是最近 6 小时才漂移；`wifi reload` 后 active time 不变，survey
  没有被重置（phy 未重启）。
- `getDbm.sh` 已加合理性过滤：只接受 `[-120, -70]` dBm，越界输出 `n/a`。
  已部署 `.150/.151/.155`；`.155` 5G 现在输出 `noise: n/a`，API 不会再
  记录 +75。
- 用户删除第 9 个 VAP 并 reload 后，5G survey 被完整重启：
  `channel active time` 从 ~43.9h 变为 100s，noise 恢复 **-107 dBm**；
  当前 5G 7 个 VAP、2.4G 6 个 VAP，`getDbm` 正常
  （5200 -107 / 2412 -104）。
- 之前单独 `wifi reload` 没有重置 survey（active time 不变）；这次是配置
  变更触发了 phy 重启，才重新校准。根因更像 **stale survey / 多 VAP +
  160MHz 状态**，不一定是 BDF 永久损坏。
- 社区相关（没有逐字命中“第 9 个 VAP → +75”）：
  - OpenWrt #12229（ath11k QCN9024 160MHz：`Survey is missing noise floor`）；
  - ath11k 部分路径使用 `ATH11K_DEFAULT_NOISE_FLOOR -95`，真实 NF 上报
    并不完整（“TODO: Use real NF”）；
  - 每 radio 的 AP VAP 通常按 8 个算（WAX202 论坛：8/band、16 total），
    第 9 个 VAP 已到/超过常见上限；
  - OpenWrt #16537（多 SSID + 80→160MHz 导致 radio down）是类似的
    “多 VAP + 宽频”触发模式。
- 建议 A/B：重新加回 VAP，用完整 `wifi down/up`（不是 reload）看 +75 是否
  复现；若复现，VAP 数/160MHz 是触发条件；若不复现，原 +75 是 stale
  survey，完整 phy 重启即可修复。
- 仍建议：每 radio VAP ≤8；异常 noise 时做完整 phy 重启；`getDbm` 的
  `[-120,-70]` 过滤保留。

#### .152 2.4G auto 卡死：hostapd add_iface

- `.152` Gemtek XR1710G（MT7996E，ImmortalWrt naoki66，an7581）
  2.4G `channel='auto'`：ACS 完成 ch6，但 hostapd 报
  `Failed to set beacon parameters` → `add_iface failed`，2.4G 停在
  `Channel: 0`、`Tx-Power: 0`。
- 固定 ch6、HE20、txpower 20、把 2.4G VAP 从 7 减到 4，单独 `wifi reload`
  都无效；说明不是 ACS/信道参数，而是 hostapd/phy 卡死。
- `wifi down; sleep 3; wifi up` 完整重启后 2.4G 起来（ch6 HE20，20 dBm）；
  再把 `channel` 设回 `auto`，ACS 选 **ch11**，2.4G 正常。
- 结论：这种 `add_iface failed` / `Failed to set beacon parameters` 用
  `wifi reload` 不够，要 `wifi down/up`。VAP 数和 EHT20 都不是根因。
- 已恢复原配置并验证：`channel=auto`、`htmode=EHT20`、`txpower` 删除
  （auto）、7 个 2.4G VAP 全部启用；`wifi down/up` 后 2.4G 在
  **ch11 / EHT20 / 20 dBm / noise -81**，7 个 VAP 都起来了。
  说明“切 auto”触发了 hostapd/phy 卡死，完整重启后 auto 可以正常工作。
- 6G/MLO `ap-mld0` 仍 `add_iface failed`（phy0.2，6G ch37 EHT320 /
  `mlo0` 用 radio1+radio2），是另一个独立问题；2.4G/5G 正常。
- 操作建议：切换 2.4G auto 后如果 2.4G 起不来，不要反复 `wifi reload`，
  直接 `wifi down; sleep 3; wifi up`；之后再切信道/auto 也会正常，除非
  再次卡在 hostapd add_iface。
- 另一个 LuCI 健壮性问题：禁用默认 2.4G VAP `default_radio00024g`
  （保留其余 6 个 `xr_*`）会让无线页抛
  `TypeError: Cannot read properties of undefined (reading 'indexOf')`；
  uhttpd/rpcd 正常、HTTP 200，是前端 JS 假设默认接口存在。重新启用该
  section + `wifi down/up` 后，浏览器硬刷新恢复。LuCI 应对缺失默认接口兜底。

#### .152 5G 复盘：beacon_int 不一致（根因）

- 11-15 的 `/root/wireless.bak.214714` 里，2.4G **没有** `beacon_int`
  （默认 100），5G 也是 100，5G 一直稳定。
- 后来 2.4G 配置增加了 `beacon_int='160'`，5G 仍是默认 100。
- MT7996E 的 2.4/5/6G 共用一个 wiphy，`iw phy phy0 info` 明确写着
  `STA/AP BI must match`。2.4G=160、5G=100 时，5G 在 set beacon 阶段被
  驱动拒绝。
- 02:46 为恢复 2.4G auto 做了一次完整 `wifi down/up`，5G 重新初始化：
  DFS CAC 成功后 `Failed to set beacon parameters` → `DFS->DISABLED`。
  之后 5G 一直 `Channel 0`。
- 排障时试过：关闭 `mlo0`、关闭 `radio2`、ch36/ch149、EHT160/EHT80/
  HE80/VHT80/HT20、SAE/开放、beacon_prot/ocv 开关、随机/固定 MAC、
  txpower 30/auto，全部无效——因为 BI 仍然不一致。
- 20:26 设置 `wireless.radio1.beacon_int='160'`（与 2.4G 对齐）后：
  5G `ch36 / EHT160 / DFS->ENABLED`，noise -84，endpoint 正常输出 5G；
  MLO `ap-mld0` 的 link1（5G）也起来了。
- 6G 仍因 CN 不允许 5955/6135（`Frequency 5955 is not allowed`）失败，
  `ap-mld0` 只有 link1，没有 link2；这是预期的独立问题。
- 结论：同一 wiphy 下所有 AP 必须使用相同 `beacon_int`。2.4G、5G、6G
  要统一成 160 或统一成 100；改完必须 `wifi down/up`，5G 还要等 60s CAC。
  建议在 `/etc/config/wireless` 里显式给每个 `wifi-device` 写
  `beacon_int`，避免以后只改一个频段又踩同一个坑。

#### mt76 的 noise 是否准确

- mt76（MT7996E，`.152`）`iw dev ... survey dump` / `iwinfo` 报的是
  **真实 per-channel NF**（当时 2.4G -83、5G 5180 -83），hostapd ACS
  也用它；比 mt_wifi（没有接口）和 ath11k（`.155` +75 bug）可靠。
- 但仍是驱动/固件估计，不是校准过的频谱仪；会受干扰/desense 影响，
  个别 chip/firmware 会报默认值或 stale 值（例如 `.152` 5G 接口
  channel 0 时 `iwinfo` 显示 -100，而 survey 5180 是 -83）。
- 对 mt76 设备，背景监控直接用 `survey`/`iwinfo` 的 noise；客户端链路
  仍看 per-STA RSSI/rate，不需要 mt_wifi 那套 `noise_bg` CRC 代理。

#### 低内存优化（.149 重点）

`mtwifi_dash.sh` 旧版每秒为每个字段 fork `grep/cut/tr`，在内存敏感的
WR30U 上峰值偏高。现在：

- `iwpriv stat` 用**单个 awk** 一次解析 ok/crc/per/tx/rssi/rate，
  不再逐字段 fork。
- `iwinfo` 的 channel/freq/mode/ht 缓存 30s
  （`/tmp/mtwifi_dash_<if>.meta`），不再每秒调用。
- 30s 窗口求和改用 shell 内建循环，不再每秒 fork awk。
- 每轮只调用一次 `date`。
- `getDbm_mtwifi.sh` 正常路径只做 1 次 awk + 1 次 date，直接读 dat，
  不调用 iwinfo/iwpriv。

`.149` 实测：守护进程 RSS ≈ 1.2–1.4 MB，`MemAvailable` 约 43–45 MB；
优化主要降低每秒 fork 峰值，平均 RSS 变化不大。`per_hist` 当前为
`INTERVAL=5` 下的 6 个样本（30s 窗口）。

#### 性能观察与降频

- `/etc/mtwifi_dash.conf`：

  ```ini
  INTERVAL=5
  WINDOW=30
  PERF_LOG=1
  PERF_EVERY=60
  ```

- `INTERVAL` 是采样间隔；窗口样本数 = `WINDOW / INTERVAL`，
  `per_30s` 仍是 30 秒。内存/CPU 敏感时改成 2 或 5，再
  `/etc/init.d/mtwifi_dash restart`。
- `PERF_LOG=1` 时每 `PERF_EVERY` 秒写 `/tmp/mtwifi_dash_perf.log`：

  ```text
  cpu=0% mem_avail=752264kB rss=1220kB load=0.10 0.26 0.59
  ```

  超过 1000 行自动截到 500 行。
- `.149` 实测：`INTERVAL=1` 时单核 CPU ≈ 1%；`INTERVAL=5` 预计 ≈ 0.2%，
  RSS ≈ 1.2 MB，`MemAvailable` ≈ 43 MB。
- 2026-11-18 起四台改为 `INTERVAL=5`（30s 窗口 = 6 个样本，`per_1s`
  分辨率变为 5s，`per_hist` 6 个点）。原因：MT7981 双核，近期 WiFi
  吞吐疑似受每秒采样影响。
- `.146` 验证：`INTERVAL=1` 时上行长期 30–40 Mbps；改 `INTERVAL=5`
  （同期 5G 到 ch157）后 dl/up 都轻松 >900 Mbps，perf log 的 daemon
  CPU 从 ~1% 降到 0%（整数），5G noise -110。确认 1s 一次的
  `iwpriv stat`（含 MCU 温度查询）会干扰 MT7981 数据面。
- `rax0_dash.sh` 默认刷新间隔也从 1s 改为 5s；测吞吐时不要用 1s 看板。
- `/etc/mtwifi_dash.conf` 已加入 `/etc/sysupgrade.conf`。

#### 持久化

- `/etc/sysupgrade.conf` 增加：
  `/root/mtwifi_dash.sh`、`/root/rax0_dash.sh`、`/root/getDbm_mtwifi.sh`、
  `/etc/init.d/mtwifi_dash`。
- `/etc/rc.local` 增加（与 `trusted-nr` 相同的方式）：

  ```sh
  chmod +x /etc/init.d/mtwifi_dash /root/mtwifi_dash.sh /root/rax0_dash.sh /root/getDbm_mtwifi.sh
  /etc/init.d/mtwifi_dash enable
  /etc/init.d/mtwifi_dash restart
  ```

- `/etc/rc.d/S99mtwifi_dash` 由 rc.local 的 `enable` 在升级后重建；
  `/etc/init.d/done` 的 `S95done` 已启用，保证 rc.local 执行。
- 四台已验证：sysupgrade 条目、rc.local 块、S99 链接、服务进程、
  dat 的 `epoch` 在 1s 内。

#### 升级准备

- `sysupgrade -b` 测试备份 4.0 MB，包含
  `etc/init.d/mtwifi_dash`、`etc/mtwifi_dash.conf`、`etc/rc.local`、
  `root/mtwifi_dash.sh`、`root/rax0_dash.sh`、`root/getDbm_mtwifi.sh`。
- 普通 `sysupgrade`（保留配置）会通过 `/etc/sysupgrade.conf` 和
  `base-files-essential` 的 keep.d（`/etc/rc.local`）恢复；rc.local
  会重建 `S99` 并启动服务。
- `sysupgrade -n` 不保留配置，上述文件会丢失；用恢复包
  `tools/mtwifi-airquality/`（`restore.sh` 已在 `.149` 实测，幂等）。
- `/tmp/mtwifi_airquality.dat`、`/tmp/mtwifi_dash_perf.log` 在 `/tmp`，
  升级/重启后自动重建，不需要保留。
- `tools/mtwifi-airquality/post_upgrade_check.sh`：只读检查脚本，覆盖
  型号/固件、2.4G/5G VAP、文件权限、sysupgrade、rc.local、S99/S95、
  服务进程、dat 新鲜度/字段/per_hist、getDbm、rax0_dash。
- `.149` 升级后实测 **28 PASS / 0 FAIL**。新镜像没有 BusyBox `timeout`，
  检查脚本已改为直接调用；最初两项 FAIL 是检查脚本的假阴性，不是工具问题。

### 对照：有线 iPad（USB 网卡）

- iPad + USB 有线网卡，同一 LibreSpeed：**360 / 342 Mbps**，上下行基本对称。
- 说明 LibreSpeed 服务端和 `.146` 的转发路径至少能跑 ~342 Mbps 上行；
  iPhone 的 37–40 Mbps 不是服务端/转发上限，而是 WiFi 上行瓶颈。
- 342 Mbps 也可能是 USB 网卡本身的上限（USB 2.0 约 350 Mbps），
  所以这是“路径至少 342”的下界，不是路径峰值。

### 判断

- 多数采样里 PHY 仍是 2SS/80M/MCS10–11，不是一直处在 1SS/20MHz/低 MCS；
  但 16pm 在部分时段 TX 会掉到 20MHz（`80M/20M`），所以既有瞬时降带宽，
  也有“满带宽但上行仍低”的情况（18pm）。
- 下行 745 Mbps 与 2SS/80 MHz 的效率基本相符；上行 40.2 Mbps 与
  1201 Mbps 的 PHY 严重不匹配。
- 下行能到 850 Mbps，说明 AP 空口和转发路径本身可以跑高速；上行稳定锁在
  37–40 Mbps，更像客户端侧/ACK 路径的稳定上限，而不是随机 RF 掉速。
- 关键证据是 iPhone 的 TX 带宽掉到 20 MHz（`BW(T/R)=80M/20M`，
  `Last RX Rate = ... BW20`），而 AP→iPhone 仍是 80 MHz。20 MHz 2SS
  的 PHY 上限约 286 Mbps，叠加 18–21% CRC/重传后正好落在 37–40 Mbps。
- 这更像 OBSS/干扰触发的客户端降带宽，而不是 AP 的 PHY 或协商问题；
  ping 的高 RTT 可能是 20 MHz + 重传的副产物，而不是主因。
- 但 18pm 在 `80M/80M`、`2S-M10/2S-M11`、`1080/1201` 的满带宽状态下仍只有
  30.6 Mbps 上行，说明 20MHz TX 只是 16pm 的加重因素，不是唯一原因。
- radio reload 和 BSSID 切换都无效，且 16pm 在 ping 3 ms、80M/80M 下仍只有
  38.3 Mbps，进一步排除“旧关联/省电状态卡住”和“RTT/TCP 窗口”两条线。
- 整机重启也没有恢复，且重启后 5G 空闲 CRC 升到 83%；同时 `.153` 的
  EHT160 也在 36–64。故障不是 `.146` 的驱动/固件状态，而是 36–64 的
  共信道/OBSS 干扰（`.153` 是主要来源）。
- 2 m 内 `.150`（ch40 HE160）和 `.151`（ch44 HE160）与 `.146` 的
  ch40 HE80 完全重叠，是 OBSS 的首要嫌疑。
- 20% 的空闲 RX CRC 是另一个独立问题，可能来自 2 m 内 `.150`/`.151` 的
  重叠 BSS，也可能来自外部干扰；它会影响重传和延迟，但不像是 40 Mbps
  硬上限的唯一原因。
- 有线 iPad 360/342 Mbps 已排除服务端和 `.146` 转发路径；问题锁定在
  WiFi 上行（iPhone→AP），不是“服务器/路由只有 40 Mbps”。
- 已确认是 LAN 内 LibreSpeed（等效 iperf），不经过 WAN，因此 40.2 Mbps
  不是宽带上行套餐限制，是真实的空口/转发故障。
- 还需确认 LibreSpeed 服务器位置：若在 192.0.2.x，iPhone（198.51.100.x）
  的上行要经过 `br-lan → br-wan-bypass` 的路由/flow offload；
  若服务器就在 `.146` 本机或同桥，则是纯 WiFi 路径。

## 噪音遥测（来自 192.0.2.151 的 5G#2）

用户提供的噪音图（图注 `5G #2 @ 5200 MHz`）：

```text
base  -102 dBm
min   -113 dBm
max    -72 dBm
日常平稳，只有两个 -101 的小峰（05:25、11:09）
01:13 出现一次 -72 dBm 尖峰（约 +30 dB）
```

说明：

- `.151` 的 5G#2 当前实际是 **ch44 / 5220 MHz / HE160 / center 50**，
  与 `.150` 的 ch40 / HE160 属于同一个 160 MHz 块。
- 图注 5200 MHz 可能是切信道前的记录，或噪音工具固定采样 5200；
  无论哪种，尖峰发生在 01:13，早于 `.150` 在 01:28 的切信道动作。
- mt_wifi（`.146`）没有噪音接口，因此环境底噪只能由 `.151` 代表；
  `.146` 与 `.151` 距离 < 2 m，这个遥测对 `.146` 也有参考价值。
- 用户确认故障前后没有并发测速，也没有人为拥堵；当前两台机器的空口
  占用都很低：`.150` ch40 busy ≈ 7.4%，`.151` ch44 busy ≈ 5.8%。
  因此 01:13 的 -72 dBm 尖峰不是本网测速流量造成的，更可能是外部/
  瞬时干扰。

## 分析

### 共同点

- 下行基本正常，上行塌陷；
- 空口 PHY 速率正常（`.150` 是 160 MHz，`.146` 是 2SS/80 MHz）；
- `.150` 整 phy reload 后恢复；`.146` 尚未重启，现场保留。

### 倾向结论

1. `.150`：44 → 40 是同一个 160 MHz 块内的 primary 变化，不应带来 3 倍
   差异；恢复主要来自 phy2 重启。01:13 的 -72 dBm 噪音尖峰与故障时间相关，
   但不是本网并发测速（当前空口占用仅 6–7%），更可能是外部/瞬时干扰；
   干扰过去后驱动状态没有自行恢复，直到 01:28 重启才清掉。
2. `.146`：下行可到 850 Mbps，说明 AP→iPhone 的 80 MHz 方向正常；
   但 mactable 抓到 iPhone→AP 掉到 20 MHz（`80M/20M`，`864/172`），
   20 MHz 2SS 的 PHY 上限约 286 Mbps，叠加 CRC/重传后就是 37–40 Mbps。
   这是客户端降带宽，首要嫌疑是 2 m 内 `.150`/`.151` 的 160 MHz BSS
   造成的 OBSS/干扰；20% 的空闲 RX CRC 与此吻合。有线 iPad 的
   360/342 Mbps 对照已排除服务端和 `.146` 转发路径。18pm 在 80 MHz
   满带宽下仍只有 30.6 Mbps，说明还需要非 iPhone 无线客户端或换 AP
   复测，才能把 AP RX/BA 与 iOS 侧分开。
3. 两台以上 AP 在 2 m 内同时使用 36–64（`.150` ch40 HE160、`.151` ch44
   HE160、`.146` ch40 HE80），160 MHz 块完全重叠；但从 survey 看当前
   空口占用只有 6–7%，所以这不是“本网自己把空口打满”的拥堵，而是
   重叠 BSS 带来的潜在干扰/退避风险，仍建议错开主信道。

## 已验证项

- `.150` 切信道触发的是 phy2 整体重启 + 60 s CAC（日志时间戳完整）。
- `.150` 的 40 和 44 属于同一个 160 MHz 块，且 44 的 channel busy 更低。
- `.150` 的 phy2 regd 实际为 US，与 global/phy0/phy1 的 CN 不一致。
- `.146` 的 5G PHY 为 2SS/80 MHz/MCS10–11，RSSI -48，Rx CRC 15.9%。
- `.146` 与 `.151` 距离 < 2 m；`.151` 5G#2 当前 ch44/HE160。
- `.150` ch40 busy ≈ 7.4%（149369/2030919 ms），`.151` ch44 busy ≈ 5.8%
  （7966075/137060501 ms），故障前后没有并发测速。
- 两台故障设备的测速均为 LAN LibreSpeed（等效 iperf），不经过 WAN。

## 未验证项 / 待办

- `.146` 的 LibreSpeed 服务器位置只影响路径解释；有线 iPad 360/342 已证明
  服务端和转发路径至少能跑 ~342 Mbps 上行，不再是 40 Mbps 的主嫌疑。
- `.146` 在 `wifi reload` 后上行是否恢复；恢复则同样指向驱动状态卡死。
- `.150` “设置 44、UI 显示 36” 是 LibWrt 状态页还是 iPhone Wi-Fi 详情；
  若是前者，需要复现并抓 `iw dev phy2-ap0 info`。
- 01:13 -72 dBm 尖峰的来源（已排除本网并发测速；待查外部干扰/邻区）。
- 用 `hostapd_cli -i phy2-ap0 chan_switch` 做 CSA（不拆 phy）是否也能恢复，
  以区分“信道”与“重启”。
- `.146` 的 WMM/BA/队列状态（mt_wifi 缺少 `show tid` / `show ba` 私有命令）。
- 两台 iPhone 在 `.151` 的 5G 上复测（同一 LibreSpeed），看上行是否恢复；
  若恢复，说明 `.146` 的 AP/干扰是主因；若仍 30–40 Mbps，则更偏 iOS/
  客户端侧。
- `.146` 做 OBSS 隔离：临时停掉 `.150`/`.151` 的 5G#2，或把 `.146` 移到
  149/157，观察 iPhone 的 `BW(T/R)` 是否回到 `80M/80M`、上行是否恢复。
- `.146` 用非 iPhone 的无线客户端（Windows/Android 笔记本）在同位置跑
  LibreSpeed，区分 AP RX/BA 与 iOS Wi-Fi 栈。
- `.146` 临时关闭 `twt` / `mumimo_ul` 后复测（需要 reload，先记录现场）。
- `.146` 的空闲 RX CRC 来源：将 `.150`/`.151` 的 5G 临时停掉或改信道，
  观察 CRC 是否下降。

## 建议

- 四台 5G 都在 36–64：`.146` ch40 HE80、`.150` ch40 HE160、
  `.151` ch44 HE160、`.153` ch64 EHT160。HE160/EHT160 的 36–64 只能
  留一台，其余移到 149–165 或降低带宽/功率。
- 验证：临时停掉 `.153` 的 5G，或把 `.146` 移到 149/157，复测 18pm
  上行；若恢复，OBSS 实锤。
- `.150`：先修 regd（CN 无效、phy2 落到 US），再决定是否保留 HE160；
  不需要 1.2 Gbps 时改 HE80 + 36/40/44/48 可避免 CAC。
- `.146`：先做 OBSS 隔离测试（停掉 `.150`/`.151` 的 5G#2，或把 `.146`
  移到 149/157），看 iPhone 的 TX 是否回到 80 MHz、上行是否恢复；
  再用非 iPhone 无线客户端在同位置复测，区分 iOS 与 AP。之后对比 `wifi reload`
  前后的 `iwpriv rax0 stat` 与 MacTable，重点看 RX BW 和 Rx CRC。
- 下次复现时优先保留：`iwpriv rax0 stat`、`show stainfo`、`iwinfo`、
  `iw survey dump`（ath11k）、`dmesg`、以及噪音图时间点。

## 影响范围

- 仅新增记录，不改动任何设备配置或构建产物。

## 涉及文件

- `changelogs/2026-11-18_0155_wifi-uplink-collapse.md`
- `192.0.2.144/.146/.148/.149:/root/rax0_dash.sh`（CLI 看板）
- 同上 `/root/mtwifi_dash.sh`（dat 采集服务）
- 同上 `/etc/init.d/mtwifi_dash`（S99 自启）
- 同上 `/etc/mtwifi_dash.conf`（采样间隔/性能日志）
- 同上 `/root/getDbm_mtwifi.sh`（Web API；旧脚本已备份为 `.bak-*`）
- `tools/mtwifi-airquality/`（恢复包：脚本 + init + conf + restore.sh + README）
- `docs/issues/2026-11-19-mt7996e-2g-auto-add-iface.md`（issue 草稿）

## 风险与回滚

- 无。后续若按建议调整信道/固件，需单独提交并记录回滚方式。
