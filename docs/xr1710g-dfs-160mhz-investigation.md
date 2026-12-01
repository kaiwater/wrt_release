# XR1710G（mt7996e）DFS 160MHz + 后台雷达调查

> 对象：Gemtek XR1710G（MT7996，Wi-Fi 7，OpenWrt 25.12-SNAPSHOT，kernel 6.12.116，hostapd 2025.08.26）
> 设备地址：`192.0.2.152`（root，用你自己的密钥登录）
> 注意：这台机器 **没有开 MLO**，SSID 里的 `-MLO` 只是名字沿用旧配置。
>
> 本文记录 2026-12-01 的现场实验，区分「已验证事实」与「待验证推测」，供多方并行调查。

---

## 0. 一句话结论

```text
160MHz 在 CN 必然落在 DFS（5150–5350 的 160MHz 跨度包含 52–64）；
要 160 就必须 CAC；要雷达后“秒切/自愈”就必须开 background radar；
而 background radar 在“主信道本身是 DFS”时，这台 mt7996 上确定性失败：
  Could not set channel for kernel driver → Interface initialization failed → AP-DISABLED
非 DFS 主信道（149/80）下 background radar 工作正常。
```

三者关系：**160MHz、DFS、background radar 自愈，在这台机器上不可兼得。**

---

## 1. 现象与复现

### 1.1 配置

```text
# 失败配置
uci set wireless.radio1.channel='auto'
uci set wireless.radio1.htmode='EHT160'
uci set wireless.radio1.enable_background_radar='1'

# 成功配置（对照）
uci set wireless.radio1.channel='149'
uci set wireless.radio1.htmode='EHT80'
uci set wireless.radio1.enable_background_radar='1'
```

### 1.2 失败日志（2026-12-01 15:18，wifi reload）

```text
15:18:25 hostapd: phy0.1-ap0: CTRL-EVENT-TERMINATING
15:18:25 hostapd: phy0.1-ap0: ACS: Automatic channel selection started
15:18:34 hostapd: phy0.1-ap0: ACS-COMPLETED freq=5320 channel=64
15:18:34 hostapd: phy0.1-ap0: interface state ACS->HT_SCAN
15:18:35 hostapd: Could not set channel for kernel driver
15:18:35 hostapd: Interface initialization failed
15:18:35 hostapd: phy0.1-ap0: interface state HT_SCAN->DISABLED
15:18:35 hostapd: phy0.1-ap0: AP-DISABLED
```

### 1.3 失败日志（15:32，整机 reboot 后复现）

```text
15:32:06 hostapd: phy0.0-ap0: AP-ENABLED            ← 2.4G 正常
15:32:15 hostapd: phy0.1-ap0: ACS-COMPLETED freq=5320 channel=64
15:32:16 hostapd: phy0.1-ap0: DFS-CAC-START freq=5320 chan=64 cac_time=60s
15:32:16 hostapd: Interface initialization failed
15:32:16 hostapd: phy0.1-ap0: AP-DISABLED
15:32:16 hostapd: DFS-CAC-START freq=5320 chan=64 width=5 (background)
```

结论：**确定性失败，不是残留状态、不是 ACS 抖动。**

### 1.4 成功对照（15:43，149/80 + bg radar=1）

```text
phy0.1-ap0  Channel: 149 (5.745 GHz)  HT Mode: EHT80
hostapd conf: enable_background_radar=1, channel=149, eht_oper_chwidth=1
日志：只有一次 AP-DISABLED（reload）→ AP-ENABLED，无任何错误
```

---

### 1.5 对照：DFS 80MHz + bg radar=1 成功（17:53）

```text
配置    channel=64 / htmode=EHT80 / enable_background_radar=1
结果    phy0.1-ap0  Channel: 64 (5.320 GHz)  HT Mode: EHT80
        AP-ENABLED（17:53:23），无任何错误
```

**这条把问题从“主信道是 DFS”缩小到“160MHz 宽度”**。

### 1.6 附带发现：关掉 bg radar 后不重启仍会失败

```text
17:54:08  改回 channel=auto / EHT160 / enable_background_radar=0 并 reload
17:54:18  ACS-COMPLETED ch64
17:54:18  Could not set channel for kernel driver
17:54:18  Interface initialization failed → AP-DISABLED
```

此时 uci 里 `enable_background_radar` 已经是 0，配置层没有任何问题。
整机重启后同样配置恢复正常（17:58:39 AP-ENABLED）。

对应驱动里的 `dev->rdd2_phy` 没有释放、下一次启动拿不到 phy 的行为
（见 3.3 的 `-EBUSY` 分支），也就是说 **background radar 的开关状态会粘在驱动里，
直到驱动重新加载**。

---

## 2. 已验证事实（可直接引用）

| # | 事实 | 证据 |
| --- | --- | --- |
| F1 | 无 background radar 时，auto/160 可以正常起，CAC 恰好 60 秒 | 15:16:14 CAC-START → 15:17:14 CAC-COMPLETED，15:17:15 ENABLED |
| F2 | 有 background radar、主信道 DFS(64/160) 时必失败 | 15:18、15:32 两次 |
| F3 | 有 background radar、主信道非 DFS(149/80) 时正常 | 15:43 |
| F4 | 失败发生在 ACS 完成、主接口 CAC 开始之后 | 日志顺序固定 |
| F5 | 失败后 2.4G（phy0.0）不受影响 | 15:32:06 AP-ENABLED |
| F6 | 后台 CAC 在失败之后仍然启动了 | `DFS-CAC-START ... (background)` |
| F7 | CN 的 160MHz 只能落在 5150–5350（含 DFS 52–64） | `iw reg get`：5250–5350 DFS；5725–5850 只有 125MHz |
| F8 | CAC 下限 60 秒、雷达后 NOP 30 分钟 | `cfg80211.h:166/167` |
| F9 | **DFS 主信道 + 80MHz + bg radar 可以工作**（ch64/EHT80 → AP-ENABLED） | 17:53:23 日志 |
| F10 | 关掉 bg radar 后仅 `wifi reload` 仍会失败，**必须整机重启**才恢复 | 17:54:18 再次 `Could not set channel`，重启后 17:58:39 ENABLED |

---

## 3. 相关机制与代码位置

### 3.1 hostapd（2025.08.26）

```text
src/ap/dfs.c:37    dfs_use_radar_background()
                    = drv_flags2 & WPA_DRIVER_FLAGS2_RADAR_BACKGROUND
                      && conf->enable_background_radar
src/ap/dfs.c:1082  hostapd_dfs_update_background_chain()
                    挑一个 DFS 信道，在备用链上 start_dfs_cac(..., true)
src/ap/dfs.c:1144  hostapd_dfs_start_channel_switch_background()
                    CAC 完成后按缓存参数（含宽度）发 CSA 切过去
src/ap/dfs.c:1167  hostapd_dfs_complete_cac()
src/ap/dfs.c:1509  hostapd_dfs_nop_finished()
                    if (DFS_OFFLOAD) return;  /* TODO add correct implementation */
                    → NOP 到期后 hostapd 什么都不做
```

### 3.2 内核（6.12.116）

```text
include/net/cfg80211.h:166  IEEE80211_DFS_MIN_CAC_TIME_MS = 60000
include/net/cfg80211.h:167  IEEE80211_DFS_MIN_NOP_TIME_MS = 30*60*1000
net/wireless/mlme.c:1076    雷达后把信道标 UNAVAILABLE，30 分钟到期发
                            NL80211_RADAR_NOP_FINISHED
net/mac80211/cfg.c:5009     ieee80211_set_radar_background()
```

### 3.3 mt76 / mt7996

```text
drivers/.../mt76/mt7996/init.c:394  设置 NL80211_EXT_FEATURE_RADAR_BACKGROUND
drivers/.../mt76/mt7996/main.c:1370 mt7996_set_radar_background()
  - if (dev->mt76.region == NL80211_DFS_UNSET) → -EINVAL
  - if (dev->rdd2_phy && dev->rdd2_phy != phy) → -EBUSY
  - dev->rdd2_phy = chandef ? phy : NULL

drivers/.../mt76/mt7915/main.c:1615 同构实现（mt7986/mt7981 使用 mt7915 驱动）
drivers/.../mt76/mt7915/init.c:397  同样声明 RADAR_BACKGROUND
```

### 3.4 OpenWrt 配置层

```text
/usr/share/schema/wireless.wifi-device.json
  "background_radar"        → 别名，映射到 enable_background_radar
  "enable_background_radar" → boolean（"CAC to be run on dedicated RF chains"）

package/network/config/wifi-scripts/files-ucode/usr/share/ucode/wifi/hostapd.uc
  if (!phy_features.radar_background || band != '5g') delete config.enable_background_radar
  → 只有驱动声明 RADAR_BACKGROUND 且 5g 时才会写进 hostapd 配置

OpenWrt commit f2982bc（2022，stintel）
  “using this feature requires a list of channels in /etc/config/wireless.
   Alternatively, channel can be set to auto.”
```

---

## 4. 目前的推测（按优先级，均未证实）

### H1（最可能）：`rdd2_phy` 拿不到，返回 -EBUSY/-EINVAL

```text
mt*_set_radar_background() 需要把某个 phy 锁给后台 CAC。
mt7996 在这台机器上有 phy0.0(2.4)/phy0.1(5G)/phy0.2(6G)，
但 6G radio2 是 disabled，5G 又在做 160MHz 主 CAC。
→ 没有可用 phy → -EBUSY；或 region 未设置 → -EINVAL
验证：开 dynamic debug / 打点，看 hostapd 收到的是哪个 errno。
```

### H2：160MHz 的“主 CAC + 背景 CAC”在 mt76 驱动里互斥

```text
hostapd 在 HT_SCAN 阶段先给主接口设信道（nl80211 set_channel），
随后设置 background radar；mt76 可能拒绝在 DFS 主信道上同时再占一个 phy。
证据：DFS 80 + bg radar 成功、DFS 160 + bg radar 失败
     → 冲突与“160MHz 需要的额外 CAC/信道上下文”有关，而不是 DFS 本身
```

### H3：hostapd 状态机顺序问题

```text
失败时“主接口 CAC-START → Interface initialization failed → background CAC-START”，
顺序看着像 hostapd 在初始化未完成时就触发了后台链。
上游 Airoha MR !45 修过“未启动 BSS 收到颜色冲突”的类似顺序问题，
说明这条路径历史上确实有竞态。可对比 hostapd 更新版本。
```

### H4：`dev->mt76.region` 未设置

```text
若 country/regulatory 没有把 dfs_region 传进驱动，set_radar_background 直接 -EINVAL。
验证：`iw reg get` 已有 CN/DFS-FCC，但驱动侧 region 需要打点确认。
```

### H5：固件不支持并发 CAC

```text
mt7996 固件版本与 2+3+3 / 4+5+5 配置相关；
若固件只支持单 CAC，则主 CAC 期间的后台请求必然失败。
验证：换 firmware/看 mt76 固件日志（debugfs）。
```

---

## 5. 建议的并行调查分工

### Agent A：驱动层（最优先）

```text
目标：确认 set_radar_background 返回的具体错误码与原因
手段：
  1. 在 mt7996_set_radar_background() 各 goto 前加 dynamic debug 或临时 printk
  2. 打开 mac80211 debugfs:
       echo 0xffff > /sys/kernel/debug/ieee80211/phy0/../debug
  3. 复现失败，抓 dmesg
产出：错误码（-EINVAL / -EBUSY / 其他）+ 对应分支
```

### Agent B：hostapd 层

```text
目标：确认 hostapd 是否在错误时机下发背景 CAC，以及 fail 后能否自愈
手段：
  1. hostapd -dd 或改 wpad 编译内置调试，抓 DFS 状态机
  2. 对比 hostapd 2025.10/2026 版本是否已修（w1.fi 有 bot 防护，可用镜像）
  3. 检查 hostapd_dfs_complete_cac() 对“background 事件”的分支
产出：是否需要升级/打补丁
```

### Agent C：OpenWrt 配置层

```text
目标：确认 ucode 生成的 hostapd 配置是否与预期一致
手段：
  1. 对比 channel=auto 与显式 channels 列表两种配置
  2. 检查 acs_exclude_dfs、acs_chan_bias 对选信道的影响
  3. 检查 /var/run/hostapd-phy0.1.conf 的 enable_background_radar / channel / 宽度
产出：是否存在配置层 workaround（例如显式 channels + 非 DFS 主信道 + 后台预 CAC）
```

### Agent D：固件/硬件层

```text
目标：确认 mt7996 固件是否支持“主 CAC + 后台 CAC”并发
手段：
  1. 记录固件版本（dmesg | grep mt7996；/sys/kernel/debug/ieee80211/phy0/mt76/fw_version）
  2. 换 OpenWrt 的 mt7996 固件组合（2+3+3 / 4+5+5）复测
  3. 观察失败时固件是否有 assert / recovery
产出：固件矩阵（版本 × 结果）
```

---

## 6. 证据采集命令

```bash
# 当前状态
iw reg get
iw dev | grep -A4 phy0.1-ap0
cat /var/run/hostapd-phy0.1.conf | grep -E 'channel|width|radar|acs'

# 复现
uci set wireless.radio1.channel='auto'
uci set wireless.radio1.htmode='EHT160'
uci set wireless.radio1.enable_background_radar='1'
uci commit wireless && wifi reload
sleep 10
logread | tail -40

# 驱动调试（临时）
echo 'module mt7996 +p' > /sys/kernel/debug/dynamic_debug/control
dmesg -c >/dev/null
# 复现后
dmesg | tail -80

# 固件信息
dmesg | grep -iE 'mt7996|firmware'
ls /sys/kernel/debug/ieee80211/phy*/mt76/ 2>/dev/null
```

---

## 7. 判定标准

```text
修复 = 同时满足：
  1. channel=auto + EHT160 + enable_background_radar=1 可以 AP-ENABLED
  2. 注入雷达（可用 debugfs 的 radar 注入或 hostapd_cli 测试命令）后，
     能在 ≤10 秒内切到另一个 160MHz DFS 信道并恢复 beacon
  3. 反复注入 3 次不出现 AP-DISABLED / initialization failed
```

> 注意：第 2 条依赖“预先 CAC 好的备用信道”，第一次仍可能要 60 秒；
> 判定时以“第二次及以后 ≤10 秒”为准更合理。

---

## 8. 当前状态与回退

```text
现行配置（可用但无自愈）：
  channel=auto / htmode=EHT160 / enable_background_radar=0
  实测：ACS → ch64 → CAC 60s → AP-ENABLED

回退方案：
  A. 149 / EHT80 / enable_background_radar=1   （稳定，80MHz，可自愈）
  B. 36 / EHT80 / enable_background_radar=0    （稳定，80MHz，非 DFS）
  C. auto / EHT160 / enable_background_radar=0 （160MHz，雷达后需手动 reload）
```

---

## 9. 参考

```text
hostapd 源码（本地）: hostapd-2025.08.26~ca266cc2
  构建目录: libwrt-807x/build_dir/target-aarch64_cortex-a53_musl/
            hostapd-wpad-mesh-openssl/

内核源码（本地）: linux-6.12.116（linux-mediatek_filogic）

OpenWrt:
  commit f2982bc  hostapd: introduce background_radar option
  hostapd.uc      ucode 生成器对 enable_background_radar 的处理
  issue #17159    160MHz + DFS 初始化失败（不同根因，错误文案相同）
  issue #16646    5GHz DFS starts on incorrect band（open）
  issue #20285    mt76: DFS channels do not work with MT7922E/MT7925E（open）
  mt76#926        DFS support on MT7925E（open）

hostapd 邮件列表:
  2022-04 Ben Greear: allow enabling background radar（默认关闭的原因）
  2022-06 stintel: OpenWrt background_radar 选项引入
```

---

## 10. 未解问题清单

```text
[ ] set_radar_background 返回的具体 errno
[x] 失败是否只在“主信道 DFS + 160”：是，DFS/80 成功、DFS/160 失败
[ ] 显式 channels 列表 + 非 DFS 主信道 + 后台预 CAC 能否实现“雷达后秒切 160”
[ ] mt7996 固件版本是否影响
[ ] mt7986（mt7915）在同样组合下是否也失败（无 upstream 驱动设备可测）
[ ] hostapd 新版本（2026）是否已处理“background CAC 与主 CAC 冲突”
[ ] 关掉 bg radar 后为什么必须重启才能恢复（rdd2_phy 未释放的具体路径）
```
