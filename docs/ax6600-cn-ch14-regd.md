# AX6600 / IPQ6018 在 CN 下暴露 ch14：完整调查

> 2026-12-02，AX6600-P1（JDCloud RE-CS-02，LibWrt 25.12 + 6.12.118，
> ath11k / backports 6.18.55）。  
> 本文回答三个问题：
> 1. 为什么 CN 下 `iw phy phy1 channels` 会列出 2484 MHz（ch14）？
> 2. 为什么“升级后默认 US、手动切 CN”在过去看起来没事？
> 3. 当前 `wrt_core/patches/ath11k-regd-cn-ch14.patch` 算不算完整修复？

---

## 0. 结论先行

| 问题 | 结论 |
|---|---|
| ch14 是 hostapd / LuCI 配错了吗？ | 不是。hostapd 只是按 phy 上报的 channel list 选信道。 |
| ch14 是本地改出来的吗？ | 不是。它来自 QCA 的 IPQ6018 BDF/regdb 数据，上游 `firmware_qca-wireless` 的 `board-jdcloud_re-cs-02.ipq6018` 和通用 IPQ6018 BDF 都带同一段 CN regd。 |
| “切到别国再切回 CN”为什么没用？ | ath11k 的 phy 是 `self-managed`，`iw reg set` / UCI `country` 只把国家码再发给固件；固件返回的还是同一套 BDF/regdb 规则。 |
| 以前为什么没报 ACS 错？ | Graylog 里 2.4G 只在 2026-11-28、12-01、12-02 真正跑过 ACS，**5 次全部选到 ch14**；其余时间 `phy1-ap0` 是固定信道启动，没有跑 ACS。不是“ACS 跑了但凑巧没选 14”。 |
| `Invalid regulatory domain detected: CN` 是什么？ | QCN9074（phy2，5G）的 CN regd 里至少一条 rule 过不了 cfg80211 的 `is_valid_reg_rule()`，`regulatory_set_wiphy_regd()` 返回 `-EINVAL`，phy2 继续保留上一次的 `country US`。 |
| 当前补丁算完整修复吗？ | **不算。** 它是 hardcode 兜底：在 ath11k 建 regd 后强行剔除非 JP 的 ch14，并夹掉非法 rule。预期能让 ACS 不再选 14、让 `-22` 消失，但没有修正 BDF/regdb 数据本身。 |

**完整修复有两条路：**

1. **数据层（推荐长期）**：修 QCA IPQ6018 BDF/regdb 里的 CN regulatory 数据，去掉 JP 才允许的 `2474–2494 MHz` 规则，向上游 `firmware_qca-wireless` / `ath11k-firmware` 提 PR。
2. **通用驱动层**：让 ath11k 把固件 regd 与内核 `wireless-regdb` 的当前国家 regd 做**交集**，而不是针对 ch14 写死。这样所有“固件 regd 超出国家法规”的规则都会被收敛，但改动大，需要 6 GHz / DFS / 功率回归测试。

当前仓库里的 `991-ath11k-regd-sanitize.patch` 是过渡方案；固定信道是现场规避。两者都不应被当成最终修复。

---

## 1. 现象

P1 的 2.4G `radio1` 配置为 `channel=auto` 时，ACS 每次都选 `2484 MHz / ch14`，
随后 hostapd 拒绝 HE，ACS 失败，`phy1-ap0` 一直起不来：

```text
hostapd: phy1-ap0: ACS-STARTED
hostapd: phy1-ap0: ACS-COMPLETED freq=2484 channel=14
hostapd: Disable OFDM/HT/VHT/HE/EHT on channel 14
hostapd: ACS: Possibly channel configuration is invalid, please report this along with your config file.
hostapd: ACS: Failed to start
hostapd: phy1-ap0: interface state ACS->DISABLED
```

Graylog 同一时间还有：

```text
kernel: [120914.679436] Invalid regulatory domain detected: CN
kernel:  WARNING: ... at backports-6.18.55/net/wireless/reg.c:4020
kernel:  regulatory_set_wiphy_regd+0x14/0xb90 [cfg80211]
kernel:  ath11k_regd_update+0x120/0x1f4 [ath11k]
kernel: ath11k_pci 0000:01:00.0: failed to perform regd update : -22
```

这两个日志不是同一条路径：

- `ACS-COMPLETED ... channel=14` 是 **IPQ6018 2.4G（phy1）**；
- `Invalid regulatory domain ... -22` 是 **QCN9074 5G（phy2）**。

---

## 2. 现场证据

### 2.1 `iw reg get`

```text
global
country CN: DFS-FCC
        (2400 - 2483 @ 40), (N/A, 30), (N/A)
        ...

phy#2 (self-managed)
country US: DFS-FCC
        ...

phy#1 (self-managed)
country CN: DFS-FCC
        (2402 - 2482 @ 40), (N/A, 27), (N/A)
        (2474 - 2494 @ 20), (N/A, 27), (N/A), NO-OFDM   ← ch14
        (5170 - 5250 @ 80), (N/A, 36), (N/A), AUTO-BW
        (5250 - 5330 @ 80), (N/A, 36), (0 ms), DFS, AUTO-BW
        (5735 - 5835 @ 80), (N/A, 36), (N/A), AUTO-BW

phy#0 (self-managed)
country CN: DFS-FCC
        ...
```

`phy0/phy1` 来自 IPQ6018（`c000000.wifi`），`phy2` 来自 QCN9074
（`ath11k_pci 0000:01:00.0`）。三个 phy 都是 `self-managed`。

`2474 - 2494 @ 20 NO-OFDM` 是 `wireless-regdb` 里 **JP** 才有的 ch14 规则；
CN 的 `wireless-regdb` 规则是 `(2400 - 2483 @ 40)`，没有 2474–2494。

### 2.2 Graylog 时间线：ACS 并不是“以前跑过但没选 14”

查询 `source:AX6600-P1`，2026-11-15 至 2026-12-02：

| 本地时间（GMT+8） | 事件 | 结果 |
|---|---|---|
| 2026-11-21 14:56 | `phy1-ap0: AP-ENABLED` | 没有 `ACS-STARTED`，当时不是 ACS 启动 |
| 2026-11-28 09:21 | `ACS-STARTED` | `ACS-COMPLETED freq=2484 channel=14` → `ACS: Failed to start` |
| 2026-11-28 09:46 | `phy1-ap0: AP-ENABLED` | 失败后改成固定信道 |
| 2026-11-28 14:58 / 15:07 / 18:25 | `AP-ENABLED` | 没有 ACS，固定信道 |
| 2026-11-30 22:44 | `AP-ENABLED` | 没有 ACS，固定信道 |
| 2026-12-01 13:12 | `AP-ENABLED` | 没有 ACS，固定信道 |
| 2026-12-02 07:23 | `ACS-STARTED` | 又一次 ch14 → 失败 |
| 2026-12-02 09:23–09:25 | 连续 3 次 `ACS-STARTED` | 全部 ch14 → 失败（用户切国家/切 auto） |
| 2026-12-02 09:50 | 固定 `channel=1` | `AP-ENABLED`，五个 SSID 恢复 |

结论：

- Graylog 里 **没有** 一次“ACS 成功选 1/6/11”的记录。
- 2.4G 大多数时间是固定信道启动，根本没有跑 ACS；所以“以前没报错”不等于
  “以前 ch14 不可用”。
- 只要 ACS 真正跑起来，它就会选 14。ch14 在 2484 MHz，周围几乎没有合法
  AP，干扰评分天然最低，ACS 几乎必然优先选它。

### 2.3 P2 对照

P2（`192.0.2.151`，同一个镜像）`radio1.channel='10'` 固定信道：

```text
phy#1 (self-managed)
country CN: DFS-FCC
        (2402 - 2482 @ 40), (N/A, 27), (N/A)
        (2474 - 2494 @ 20), (N/A, 27), (N/A), NO-OFDM
        ...

iw phy phy1 channels | grep 2484
        * 2484 MHz [14]
```

P2 的 channel list 里同样有 ch14，只是固定信道没有触发 ACS。这排除了
“P1 单台配置问题”。

---

## 3. ch14 到底从哪里来

### 3.1 不是 hostapd，也不是 UCI country

hostapd 的 `country_code=CN` 只影响它自己的 802.11d/DFS 行为；它枚举 AP
可用信道时用的是 nl80211 从 wiphy 拿到的 regdomain。`iw phy phy1 channels`
已经列出 2484 MHz，说明问题在 phy 的 regd，不在 hostapd。

### 3.2 数据在上游 IPQ6018 BDF 里

设备上的：

```text
/lib/firmware/ath11k/IPQ6018/hw1.0/board-2.bin
md5 189f814bfd26ce6b8346636d0276b147
size 65640
```

与上游 `openwrt/firmware_qca-wireless` 的
`board-jdcloud_re-cs-02.ipq6018` 完全一致。该文件由提交
`c585e435c61149dddec65c8e32f6f0f3e363c9cf`（2025-08-18，
`ipq6018: add jdcloud_re-cs-02 BDF`）加入。

把 BDF 拆开后可以看到：

- 板名：`bus=ahb,qmi-chip-id=0,qmi-board-id=255,variant=JDC-RE-CS-02`
- board data：65536 字节
- 内嵌 regdb 的 CN 条目：`v=87`，规则表偏移 `z=162`

更关键的是：**通用 IPQ6018 BDF 的 board-id=255 数据与 CS-02 BDF 的内嵌
regdb 段落完全相同**（同一 CN 条目、同一偏移）。也就是说，这不是 CS-02
专用 BDF 写坏了，而是 QCA IPQ6018 BDF 的通用 regulatory 数据里就带
`2474–2494 MHz`。

### 3.3 独立 `regdb.bin` 也不是“干净”的

DDWRT/ath11k-firmware 还带一份：

```text
/lib/firmware/IPQ6018/regdb.bin
md5 b6a43ffba420567aedf8d75a95d5c006
size 24348
```

它的 CN 条目是 `v=116`，但同样包含 `2474–2494 @ 20 NO-OFDM`。
VIKINGYFY `ath11k-firmware-ddwrt` 的历史里：

```text
2024-11-21  3f62b0c2...  regdb.bin  md5 b6a43ff...
2025-06-14  8aa18a95...  regdb.bin  md5 b6a43ff...
```

两版完全相同，说明这套 CN 规则至少在 2024-11 就已经存在，不是最近才
“升级坏”的。

### 3.4 驱动实际可能根本没加载独立 `regdb.bin`

`ath11k_core_fetch_regdb()` 的查找顺序是：

1. `board-2.bin` 里的 `REGDB` IE；
2. `ath11k/IPQ6018/hw1.0/regdb.bin`；
3. 其他 fallback。

用 `ath11k-bdencoder -i` 检查 `board-2.bin`：

```text
BoardNames[0]: 'bus=ahb,qmi-chip-id=0,qmi-board-id=255,variant=JDC-RE-CS-02'
```

没有 `REGDB` IE。而 DDWRT 包把 `regdb.bin` 装到了
`/lib/firmware/IPQ6018/`（legacy 路径），不是
`/lib/firmware/ath11k/IPQ6018/hw1.0/`。因此最可能的路径是：

```text
驱动 fetch regdb 失败 → 固件使用 BDF 内嵌的 regd → WMI 上报 CN 规则（含 ch14）
```

这一点可以通过“把 `regdb.bin` 放到 `ath11k/IPQ6018/hw1.0/` 后重启，观察
`iw reg get` 是否变化”来确认；当前文档把它标为**高置信度推断**，不是
已经做过重启实验的结论。

### 3.5 为什么切国家没用

`ath11k` 的 phy 标记了 `REGULATORY_WIPHY_SELF_MANAGED`。对 self-managed
phy，cfg80211 不会把用户/内核的 country regd 应用到它；驱动必须自己调用
`regulatory_set_wiphy_regd()` 上报 regd。

`iw reg set CN` / UCI `country=CN` 对 ath11k 来说只是触发
`ath11k_reg_notifier()`，驱动把国家码发给固件，固件再回一个
`WMI_REG_CHAN_LIST_CC_EVENT`。固件回的仍然是 BDF/regdb 里那套 CN 规则，
所以 ch14 不会消失。

### 3.6 为什么以前“默认 US，手动 CN”看起来正常

- **global** country 在升级后确实可能先是 US/00，直到 UCI/`iw reg set CN`
  把它设为 CN。
- 对 **self-managed** phy，这个 global 设置不改变 phy 的 regd：
  - IPQ6018（phy1）一直按 BDF 的 CN 规则，带 ch14；
  - QCN9074（phy2）因为 CN regd 非法，`regulatory_set_wiphy_regd()` 失败，
    继续保留上一次的 US。
- 过去没看到 ACS 报错，是因为 2.4G 当时是固定信道（或 ACS 没启动），
  不是因为 phy1 当时没有 ch14。

Graylog 的 5 次 ACS 记录全部选 14，已经直接否定了“凑巧没选到 14”。

---

## 4. `Invalid regulatory domain detected: CN` 的另一半

QCN9074 的 CN regd 是固件构造后交给 cfg80211 的。cfg80211 在
`__regulatory_set_wiphy_regd()` 里调用 `is_valid_rd()`；只要有一条 rule
不满足：

```c
start_freq_khz > 0
end_freq_khz > start_freq_khz
max_bandwidth_khz <= end_freq_khz - start_freq_khz
```

就会 `WARN` 并返回 `-EINVAL`。可能的原因是固件把某个小频段（例如
6 GHz 的 `6425–6525 MHz`）的 `max_bw` 报成 320 MHz，或者给出零宽 rule；
具体是哪一条，需要用 `ath11k` 的 `ATH11K_DBG_REG` 打印或临时加日志确认。
本文没有把“具体非法 rule”作为已证结论。

`ath11k_regd_update()` 收到 `-EINVAL` 后打印：

```text
ath11k_pci 0000:01:00.0: failed to perform regd update : -22
```

phy2 于是继续用上一次的 `country US`。这不是 ch14 的直接原因，但和
ch14 同属“固件 regd 不可信”的问题。

当前补丁里的 `max_bw` 夹取和零宽 rule 丢弃预期可以消掉这个 `-22`；但它是
**兜底**，不是对 QCA 数据的修正。

---

## 5. 当前补丁做了什么，以及它为什么是 hardcode

补丁：

```text
wrt_core/patches/ath11k-regd-cn-ch14.patch
→ $BUILD_DIR/package/kernel/mac80211/patches/ath11k/991-ath11k-regd-sanitize.patch
```

在 `ath11k_reg_build_regd()` 生成 regd 后：

1. 丢掉 `start_freq == 0` 或 `end_freq <= start_freq` 的 rule；
2. 把 `max_bandwidth_khz` 夹到 `end_freq - start_freq`；
3. 对非 `JP` 国家，剔除覆盖 `2484 MHz` 的 rule；如果 rule 同时覆盖
   ch13，则把上界收到 `2482 MHz`；
4. 清洗后 rule 数为 0 时返回 NULL，走 ath11k 原有的 fallback。

**它解决的问题：**

- 重编后 P1/P2 的 2.4G `iw phy phy1 channels` 预期不再出现 2484 MHz；
- ACS 预期不会选 ch14，`channel=auto` 预期可以正常工作；
- QCN9074 的 CN regd 不再因非法 rule 被整包拒绝，`-22` 预期消失。

**它没有解决的问题：**

- BDF/regdb 里的 CN 数据仍然是错的；补丁只是让驱动不信那条 ch14；
- 如果固件还有其他“超出国家法规”的 rule（功率、带宽、DFS），补丁不会
  自动纠正，除非它们也恰好触发 `is_valid_rd()`；
- 这是按“非 JP 就删 2484”写的策略，属于 hardcode；未来如果出现
  “某个非 JP 国家确实允许 ch14”或“JP 之外的特殊 regdmn”，需要重新评估；
- 依赖 backports 6.18.55 的 `reg.c` 结构；升级无线栈要先复核补丁。

所以：**它是可接受的过渡兜底，不是完整修复。**

---

## 6. 完整修复选项

### A. 修 BDF/regdb 数据（推荐长期）

目标：让 QCA IPQ6018 的 CN regulatory 数据本身就不包含
`2474–2494 MHz`。

做法：

1. 用 QCA 的 bdencoder / regdb 工具，从 BDF 中定位 CN 的 regulatory
   条目；
2. 删除或修正 `2474–2494 @ 20 NO-OFDM`（以及任何 JP-only 规则）；
3. 重新打包 `board-jdcloud_re-cs-02.ipq6018` 和通用 IPQ6018 BDF；
4. 在 `openwrt/firmware_qca-wireless` 提 PR，附：
   - 修改前后的 `iw reg get`；
   - `iw phy phy1 channels` 不再有 2484；
   - ACS 在 CN 下选 1/6/11 的日志；
5. 同步更新 `ath11k-firmware` 的 `regdb.bin`（如果它也被使用）。

优点：一次修好所有 IPQ6018 设备；不引入驱动策略。
缺点：需要 QCA regdb 工具/数据；上游周期长；BDF 还承载 calibration，
不能随便用通用 BDF 覆盖。

### B. 通用驱动/cfg80211 交集（推荐中期）

目标：不针对 ch14 写死，而是让 self-managed 固件 regd **永远不超过**
内核 `wireless-regdb` 的当前国家规则。

思路：

- cfg80211 里已经有 `regdom_intersect(rd, get_cfg80211_regdom())` 的逻辑
  （`reg_set_rd_driver()` 的 `intersect` 分支就是用它）；最干净的做法是
  把 self-managed 的 `regulatory_set_wiphy_regd()` 也接到这条路径，在
  cfg80211 内部完成交集，而不是在 ath11k 里再写一套；
- 如果坚持在 ath11k 做，可以复用 `905` 补丁删掉的
  `ath11k_regd_intersect()`，但交集对象必须是 **kernel global regd**，
  不是 `ab->default_regd`（后者也是固件数据，交不出正确结果）；
- 对 6 GHz、DFS、功率、带宽做回归；如果 global regd 没有 6 GHz 规则，
  要明确是“按国家禁用 6 GHz”还是“保留固件 6 GHz”。

优点：通用、可解释；CN 下 ch14 自然消失；也能收敛 QCN9074 的非法规则。
缺点：改动跨 cfg80211/ath11k；锁和 RCU 要处理；6 GHz/DFS 行为变化大；
需要上游讨论，不能作为当天热修。

### C. 当前 sanitizer（过渡）

保留 `991-ath11k-regd-sanitize.patch`，但把它标记为 workaround：

- 修 `-22` 和 ACS 选 14 的现场问题；
- 等 A 或 B 落地后删除；
- 不在文档/发布说明里把它称为“完整修复”。

### D. 固定信道（现场规避）

```sh
uci set wireless.radio1.channel='1'
uci commit wireless
wifi reload
```

优点：立即恢复 2.4G；不依赖重编。
缺点：ch14 仍在 channel list；换信道要人工；不能解决 QCN9074 的
`Invalid regulatory domain`。

---

## 7. 建议

1. **现在**：P1 固定 `channel=1`（P2 已是 10），先保证 2.4G 可用。
2. **本次构建**：保留 sanitizer 作为过渡，但在 changelog / release note
   明确写“workaround，不是完整修复”。
3. **下一个开发窗口**：优先做 B 的最小版本（只对 2.4/5 GHz 做交集，
   6 GHz 单独开关），在 P1/P2 上跑一轮：
   - CN 下 `iw phy phy1 channels` 无 2484；
   - ACS 选 1/6/11；
   - QCN9074 `iw reg get` 为 CN，且 `Invalid regulatory domain` 为 0；
   - 5 GHz 149–165、DFS 36–64 行为符合预期；
   - `radio2` 当前 ch40 不受影响。
4. **并行**：把 BDF/regdb 证据整理成上游 issue/PR（A），附本文的
   `iw reg get`、BDF md5、`firmware_qca-wireless` 提交号。
5. A 或 B 任一落地后，删除 `991-ath11k-regd-sanitize.patch`，把
   `radio1` 改回 `auto`。

---

## 8. 验收清单

```sh
# 1. ch14 不再出现在 2.4G phy
iw phy phy1 channels | grep 2484          # 期望：无输出

# 2. CN 下 ACS 选 1/6/11
uci set wireless.radio1.channel='auto'
uci commit wireless
wifi reload
logread | grep -E 'ACS-COMPLETED|ACS: Failed|AP-ENABLED'

# 3. QCN9074 按 CN，且不再 WARN
iw reg get | sed -n '/phy#2/,/phy#1/p'    # 期望：country CN
logread | grep -c 'Invalid regulatory domain detected: CN'   # 期望：0

# 4. 5G 业务未回退
iw dev | grep -A6 'phy#0\|phy#2' | grep -E 'Interface|channel|ssid'
```

---

## 9. 附录

### 9.1 关键文件哈希

```text
board-2.bin (IPQ6018, CS-02)   md5 189f814bfd26ce6b8346636d0276b147  size 65640
board data blob (CS-02)        md5 a5a500c63456056beaceee4b4b8496e1  size 65536
board data blob (generic 255)  md5 cced52e1de70e715df60e27da17553b7  size 65536
regdb.bin (IPQ6018, DDWRT)     md5 b6a43ffba420567aedf8d75a95d5c006  size 24348
```

### 9.2 上游来源

```text
openwrt/firmware_qca-wireless
  board-jdcloud_re-cs-02.ipq6018
  commit c585e435c61149dddec65c8e32f6f0f3e363c9cf
  2025-08-18  ipq6018: add jdcloud_re-cs-02 BDF

VIKINGYFY/ath11k-firmware-ddwrt
  IPQ6018/hw1.0/regdb.bin
  2024-11-21  3f62b0c2...
  2025-06-14  8aa18a95...
  两版 md5 相同
```

### 9.3 Graylog 查询

```text
source:AX6600-P1 AND "ACS-STARTED"
source:AX6600-P1 AND "ACS-COMPLETED"
source:AX6600-P1 AND "ACS: Failed to start"
source:AX6600-P1 AND "Invalid regulatory domain"
source:AX6600-P1 AND "phy1-ap0: AP-ENABLED"
```

### 9.4 相关记录

- `changelogs/2026-11-18_0155_wifi-uplink-collapse.md`
- `changelogs/2026-11-28_ath11k-regd-acs.md`
- `changelogs/2026-12-02_0955_ax6600-cn-ch14.md`
- 本仓库补丁：`wrt_core/patches/ath11k-regd-cn-ch14.patch`
