# BSS Coloring 的 CCA 卡死：`Cannot set beacons during CCA period`

> 记录 2026-12-01 在 AX6600（IPQ6018 / ath11k）上遇到的 2.4G 全部 SSID 起不来的问题。
> 结论、源码依据、UCI 取值语义、社群证据和修复方法都在这里。

---

## 0. TL;DR

```text
1. 这里的 CCA 不是“空闲信道评估”，是 802.11ax 的 BSS Color Change Announcement。
2. OpenWrt 默认 he_bss_color=128（= 随机颜色，开启着色）。
3. 2.4G 邻居多 → 驱动持续上报颜色冲突 → 冲突持续 ≥50 秒后 hostapd 发起颜色切换。
4. 现场证据能确认的是“颜色切换相关状态卡住或清理失败”：cca_in_progress 长期为 1，
   之后所有 set_beacon 都被拒绝。它不直接证明空口 Beacon 已经停止，也不能单独证明
   ath11k 丢了完成事件；至少有三条待区分的路径（见 2.4 / 7.3）。
5. 缓解（不是根因修复）：uci set wireless.<radio>.he_bss_color_enabled='0'，
   或临时重启该 radio。本次恢复同时做过 radio 重建，不能把恢复单独归因于关着色。
```

---

## 1. 名词澄清

| 缩写 | 在这里的含义 |
| --- | --- |
| CCA | **Color Change Announcement**（BSS 着色变更公告），不是 Clear Channel Assessment |
| BSS color | 802.11ax 给每个 BSS 打的 6 bit 标记（0–63），用于空间复用 |
| color collision | 收到同色邻居的帧，AP 记录冲突，可能触发换色 |

---

## 2. 机制（hostapd 2025.08.26 源码）

### 2.1 报错点

`src/ap/beacon.c:2703`

```c
#ifdef CONFIG_IEEE80211AX
	if (hapd->cca_in_progress) {
		wpa_printf(MSG_ERROR, "Cannot set beacons during CCA period");
		return -1;
	}
#endif
```

只要 `cca_in_progress` 为真，任何 beacon 设置/更新都会被拒绝。

### 2.2 什么时候置位

`src/ap/hostapd.c:4955` 附近（`hostapd_switch_color_timeout_handler`）：

```c
/* CCA can be triggered once the handler constantly receives
 * color collision events for at least
 * DOT11BSS_COLOR_COLLISION_AP_PERIOD (50 s by default). */
delta_t = hapd->last_color_collision.sec - hapd->first_color_collision.sec;
if (delta_t < DOT11BSS_COLOR_COLLISION_AP_PERIOD)
	return;

r = os_random() % HE_OPERATION_BSS_COLOR_MAX;   /* 0..63 */
...
hapd->cca_in_progress = true;
```

### 2.3 什么时候清除

只有驱动上报完成/中止事件时（`src/ap/drv_callbacks.c:2508`）：

```c
static void hostapd_event_color_change(struct hostapd_data *hapd, bool success)
{
	...
	bss->cca_in_progress = 0;
	if (ieee802_11_set_beacon(bss)) {
		wpa_printf(MSG_ERROR, "Failed to remove BCCA element");
		bss->cca_in_progress = 1;      /* 清不掉就再置回去 */
	} else {
		hostapd_cleanup_cca_params(bss);
	}
}
```

对应事件：`EVENT_CCA_NOTIFY` / `EVENT_CCA_ABORTED_NOTIFY`。

**如果驱动不报这两个事件，`cca_in_progress` 永久为真。**

### 2.4 失败后的表现

每次上层尝试刷新 beacon（例如定时器、邻居变化、配置重载），都会：
1. 打一条 `Cannot set beacons during CCA period`
2. 返回 -1
3. 新的 beacon 参数没有被装上

这里必须区分两种状态：

```text
A. BSS 尚未启动 / 正在重载：
   set_beacon 失败 → BSS 无法完成启动 → LuCI 显示「已禁用」、netifd 没有 ifname。
   现场 6 个 SSID 同时是这种表现，控制面可以确认 BSS 没起来。

B. BSS 已经在 beaconing：
   这次 set_beacon 被拒只表示新参数（例如移除 BCCA 元素）没有生效，
   空中仍可能按旧模板继续发 Beacon；LuCI / netifd 状态不能证明空口已经静默。
   要确认只能抓空口。
```

现场日志每 11 秒出现一条，持续到人工重启 radio；但“每 11 秒”是日志节奏，
不能直接当作攻击频率，也不能单独证明 BSS 在空口上完全消失。

---

## 3. `he_bss_color` 取值语义（重要）

### 3.1 hostapd 配置文件解析

`hostapd/config_file.c:3590`

```c
} else if (os_strcmp(buf, "he_bss_color") == 0) {
	conf->he_op.he_bss_color = atoi(pos) & 0x3f;
	conf->he_op.he_bss_color_disabled = 0;          /* 任何值都会启用着色 */
	if (atoi(pos) > 63)
		conf->he_op.he_bss_color = os_random() % 63 + 1;
}
```

由此：

| 配置值 | 实际行为 |
| --- | --- |
| 1–63 | 固定颜色，着色开启 |
| 64–128 | **随机 1–63（即“自动”）**，着色开启 |
| 0 | 颜色 0，着色**仍然开启**（配置文件路径没有特判 0） |

### 3.2 运行期 `set color 0` 才是“关闭”

`hostapd/ctrl_iface.c:2825` 的命令行路径：

```c
/* Color value is expected to be [1-63]. If 0 comes, assumption is this
 * is to disable the color. In this case no need to do CCA, ... */
if (color == 0) {
	iface->conf->he_op.he_bss_color_disabled = 1;
	... set_beacon ...
}
```

所以「0 = 关闭」只对**运行期控制命令**成立，对配置文件不成立。

### 3.3 OpenWrt 的默认值：128

`/usr/share/schema/wireless.wifi-device.json`：

```json
"he_bss_color": {
	"description": "BSS color to be announced",
	"type": "number",
	"minimum": 1,
	"maximum": 128,
	"default": 128
},
"he_bss_color_enabled": {
	"description": "Enable BSS color",
	"type": "boolean",
	"default": true
}
```

即：

```text
默认 = 128 → hostapd 取随机颜色 1–63 → 着色开启
单独的 he_bss_color_enabled=false 才是“关掉”
```

实测：设置 `he_bss_color_enabled='0'` 后，生成的
`/var/run/hostapd-phyX.conf` 里 **不再出现 `he_bss_color` 这一行**，
hostapd 使用默认的 `he_bss_color_disabled = 1`。

> 注意：schema 的 `minimum` 是 1，所以 `he_bss_color=0` 不是合法 UCI 值；
> 想关掉只能用 `he_bss_color_enabled=0`。

---

## 4. 现场记录（2026-12-01，AX6600-P2，192.0.2.151）

### 4.1 现象

```text
LuCI：radio1（IPQ6018 2.4G，ch10）下 6 个 SSID 全部「已禁用 / 无线未关联」
系统：接口存在（iw dev 能看到 phy1-ap0…ap5），但没有 ifname 上报给 netifd
日志：13:12:20 → 13:16:39 共 968 条
      hostapd: Cannot set beacons during CCA period
```

> 计数口径需要复核：13:12:20–13:16:39 只有 259 秒，968 条约合 3.7 条/秒；
> 这显然不是“每 11 秒一条”能解释的，可能是总日志行数、匹配行数或 6 个 BSS
> 重复输出混在一起。复核时应分别统计总行数、匹配数、按 BSS 去重后的条数。

### 4.2 现场配置

```text
/var/run/hostapd-phy1.conf:  he_bss_color=128   （= 随机颜色，着色开启）
uci:                         没有设置 he_bss_color
schema 默认:                 128 / enabled
```

### 4.3 处理与验证

```bash
# 临时恢复
wifi down radio1 && wifi up radio1
# → kernel: br-iotlan: port 2(phy1-ap0) entered learning state
# → ubus radio1 下 ifname 数量 = 6
# → CCA 报错停止增长

# 持久缓解（已在该机应用）
uci set wireless.radio1.he_bss_color_enabled='0'
uci commit wireless && wifi reload
# → /var/run/hostapd-phy1.conf 不再含 he_bss_color
# → 6 个 BSS 正常
```

> 归因限制：恢复过程中先做了 `wifi down/up`，之后才关闭着色。
> 因此“6 个 BSS 恢复”不能单独归功于 `he_bss_color_enabled=0`；
> 能确认的是关闭后配置里不再出现 `he_bss_color`，以及此后未再复发（需持续观察）。

### 4.4 诊断命令

```bash
logread | grep "Cannot set beacons" | tail
logread | grep -c "Cannot set beacons"        # 总匹配数（含多个 BSS 重复）
grep -nE '^(mbssid|he_bss_color)=' /var/run/hostapd-phy*.conf
ubus call network.wireless status | grep -c '"ifname"'
iw dev | grep -A3 'phy.*-ap'
```

---

## 5. 修复选项（按推荐顺序）

```text
1. 关闭 2.4G 的 BSS coloring（推荐，已应用）
   uci set wireless.radio1.he_bss_color_enabled='0'
   uci commit wireless && wifi reload
   理由：2.4G 邻居最密、颜色冲突最频繁，而 coloring 在 2.4G 收益最小。
   注意：这是稳定性缓解，不是根因修复；关闭后颜色切换流程不再被触发。

2. 看门狗：检测到卡死自动重启该 radio
   条件：最近 N 分钟 "Cannot set beacons" 超过阈值
   动作：wifi down radioX && wifi up radioX
   优点：保留 coloring；缺点：治标，且重启会短暂中断该 radio。

3. 临时解除卡死
   wifi down <radio> && wifi up <radio>

4. 只在高频段保留 coloring（5G/6G 邻居少，冲突概率低）

5. 跟踪上游修复（见下节）

不推荐把“固定颜色”当作解决方案：
   uci set wireless.radio1.he_bss_color='3'
   固定初始颜色只能降低启动时的随机撞色概率，不能禁止后续的冲突检测和颜色切换；
   一旦持续冲突 ≥50 秒，仍会进入同一条 CCA 流程。
   如果要固定颜色，应作为受控实验，并先普查邻居占用（见 12.1）。
```

---

## 6. 社群与上游证据

### 6.1 OpenWrt 论坛（MediaTek MT7988，Wi-Fi 7）

> "MLO enabled spams `daemon.err: hostapd: Cannot set beacons during CCA period`
> every five seconds now so will revert back. That git pull has a patch to fix that it looks like."

– https://forum.openwrt.org/t/support-for-asus-zenwifi-bt8-tri-band-wifi7-mediatek-mt7988/220023?page=27

同一句报错、同样“接口在但起不来”的表现，MediaTek 平台上也有。

### 6.2 Airoha en7523-wifi-feed MR !45（2026-10）

> "A CHAN_SWITCH to a channel that needs CAC restarts the interface. If a BSS color
> collision is seen during CAC, hostapd requests a color change for the BSS that is
> not started yet, and mac80211 installs the color change beacon on the stopped AP.
> START_AP then fails with -EALREADY and the radio stays down until the interface is
> recreated."

修复内容：
- hostapd：只对已启动的 BSS 处理颜色冲突，BSS 释放时重置颜色切换状态
- mac80211：拒绝未 beacons 的 AP 的颜色切换请求，`ieee80211_stop_ap()` 时中止颜色切换

– https://dev.iopsys.eu/airoha/en7523-wifi-feed/-/merge_requests/45/commits

这就是“驱动侧不完成颜色切换 → 接口一直起不来”的正式描述。

### 6.3 hostapd 邮件列表

- 2020：John Crispin 引入 BSS coloring / 冲突事件 / CCA（`hostapd_switch_color_timeout_handler`）
  https://lists.infradead.org/pipermail/hostap/2020-September/038777.html
- 2020：CCA 期间需要在 HE Operation 里置 BSS color disabled 位
  https://lists.infradead.org/pipermail/hostap/2020-July/038633.html
- 2024：颜色切换完成后更新 beacon（移除 BCCA IE）
  https://www.spinics.net/lists/hostap/msg11965.html
- 2024：`cca_settings` 未清零导致 `UNSOL_BCAST_PROBE_RESP` 属性非法，颜色切换失败
  https://git.openembedded.org/meta-openembedded/plain/meta-oe/recipes-connectivity/hostapd/hostapd/0002-hostapd-Fix-clearing-up-settings-for-color-switch.patch

这些补丁说明：这条路径历史上多次出过“切换失败/卡死”的问题，不同内核与驱动的修复进度不一致。

---

## 7. 上游修复状态（截至 2026-12-01 调查）

### 7.1 内核侧：路径 A 已经修了，而且我们这版就有

上游提交 `wifi: nl80211: check link is beaconing for color change`
（Johannes Berg，2026，commit `55308cee9c2196f39cd1ce8ee6c1fed9e12a00d4`，
CVE-2026-98916，stable 回填 `51423d37`）：在 `NL80211_CMD_COLOR_CHANGE_REQUEST`
里先检查该 link 是否真的在 beaconing，否则直接 `-EINVAL`。

**我们的 6.12.116 已经包含**（`net/wireless/nl80211.c:16174`）：

```c
params.link_id = nl80211_link_id(info->attrs);
if (!wdev->links[params.link_id].ap.beacon_interval)
	return -EINVAL;
```

> 版本说明：6.12 分支是从 **6.12.114** 开始包含这个修复的（commit
> `dc4713539da7`），我们的 6.12.116 自然包含。
> 这个补丁只拦“对未 beaconing 的 link 发起颜色切换”，
> 不是通用的“CCA 卡死恢复”补丁，也不能作为本次故障已修复的依据。

mac80211 侧在 `ieee80211_stop_ap()` 里中止颜色切换也已存在（`cfg.c:4077`）。

### 7.2 hostapd 侧：只在厂商分支里

Airoha en7523-wifi-feed MR !45（2026-10）里的 hostapd 改动：

```text
- handle BSS color collisions only for a started BSS on an enabled interface
- reset the color change state when the BSS is freed
- clear the ubus object name after freeing it
```

我们的 hostapd 2025.08.26 源码里 **没有** 这个守卫：
`hostapd_switch_color_timeout_handler()` 不检查 `HAPD_IFACE_ENABLED` / BSS 是否已启动。
也没有在 w1.fi 上游确认到对应提交（站点有 bot 防护，GitHub 镜像未核实到）。

### 7.3 现场可能属于 C，也不能排除 D

颜色切换的失败路径：

| 路径 | 上游状态 |
| --- | --- |
| A. AP 还没起来就收到颜色冲突 | 内核 nl80211 已拦截（我们已有）；hostapd 侧守卫只在 Airoha 分支 |
| B. `stop_ap()` 时有颜色切换在进行 | 内核 mac80211 已中止（我们已有） |
| C. 请求被接受，但驱动始终不上报完成 | **没有看到上游修复** |
| D. MBSSID 启用时，CSA/CCA 的 Beacon 模板更新失败 | 有 2026-10 的 mac80211 回归和 revert，见 7.6 |

路径 C 的机制（我们这台的形态）：

```text
hostapd 发起请求 → nl80211/mac80211 接受（AP 在 beaconing，守卫不拦）
→ mac80211 置 color_change_active，等驱动完成
→ ath11k 只在 ath11k_mac_bcn_tx_event() 里调用 ieee80211_color_change_finish()
   （mac.c:1685，依赖固件上报 beacon tx 事件）
→ 该事件没来 → finish 永不调用 → hostapd 的 cca_in_progress 永远为 1
→ 之后所有 set_beacon 被拒 → BSS 卡死
```

### 7.4 结论

- 「AP 未启动时的颜色切换」这一类：mainline 已修，且我们的 6.12.116 已包含
  （6.12 分支自 6.12.114 起）。
- 「请求被接受但驱动永不完成」这一类：**没有证据表明已在上游修复**，
  OpenWrt snapshot（6.12 + hostapd 2025.08）仍然可能卡。
- 还存在 MBSSID 相关的 CSA/CCA 回归（7.6），但只有在 `mbssid=1` 时才相关。
- 因此当前最实际的规避仍然是关闭 2.4G 的 BSS coloring
  （`he_bss_color_enabled=0`），而不是等快照更新。

### 7.5 触发时机：不是只在启动时

现场时间戳：

```text
设备启动时间    约 23:56（uptime 14:57h 时抓到日志）
最早 CCA 报错   12:40:03
差值            约 12.7 小时
12:40 前后      没有接口重启 / Setup of / started 记录
```

说明这次是**运行中途**触发的，不是开机或接口启动窗口。
更准确的模型（推断，尚缺驱动侧日志验证）是：

```text
必要条件：2.4G 上颜色冲突持续 ≥ 50 秒 → hostapd 发起颜色切换
偶发条件：切换请求被接受，但驱动未在合理时间内完成
          （ath11k 依赖 beacon tx 事件触发 ieee80211_color_change_finish）
          → hostapd 永远等待 → 卡死
```

所以它不是“必然触发”，也不局限于启动时机；Airoha 那个 bug 只是启动窗口的
一个特例。任何一次长时间的颜色冲突都可能落到同一条卡死路径上。

### 7.6 MBSSID 与颜色切换的兼容性回归（2026-10）

上游 2026-10 的修复提案
（`[PATCH wireless-next 0/2] wifi: mac80211: fix CSA/CCA regression`，
Aloka Dixit）指出：

– https://patchew.org/linux/20261002-csa._5Fcca._5Ffix-v1-0-b83a998aeb44@oss.qualcomm.com/

```text
commit a519be2f5d95 ("wifi: mac80211: do not use old MBSSID elements")
修掉了“已停止的 non-transmitted profile 仍被写进 Beacon”的问题，
但它同时破坏了 hostapd 的 CSA / CCA 流程。
```

原因：

```text
hostapd 给内核两份 Beacon 模板：
  1. beacon_csa / beacon_color_change  倒计时期间用
  2. beacon_after / beacon_next        倒计时结束后用
hostapd 依赖内核在发送第 1 份模板时自动带上旧的 MBSSID 元素；
a519be2f5d95 之后这条路径不再带，导致 CSA/CCA 失败。
修复是 revert 该提交（2026-10 进 wireless-next）。
```

和本次的关系：

```text
- 配置了 6 个 SSID ≠ 启用了 MBSSID；
- 先看实际生成的配置里有没有 mbssid=1；
- 如果启用了 MBSSID，还要确认实际运行的 mac80211/backports
  是否包含这个 revert；只看 uname 的内核版本不够。
```

检查命令：

```bash
grep -E '^(mbssid|he_bss_color)=' /var/run/hostapd-phy1.conf
```

如果现场配置里没有 `mbssid=1`，这条路径可以直接排除。

---

## 8. 判断是否命中

同时满足以下三条，基本可以判断是这条路径（但仍是控制面证据）：

```text
[ ] logread 里反复出现 "Cannot set beacons during CCA period"
[ ] /var/run/hostapd-phyX.conf 里 he_bss_color 存在（默认 128）
[ ] ubus 里该 radio 的接口没有 ifname / LuCI 显示已禁用
```

补充：

```text
[ ] 生成配置里的 mbssid 状态已确认（只有 mbssid=1 才需要看 7.6）
[ ] 如果要证明“空口 Beacon 是否消失”，用独立 monitor 接口抓包
    （在 phy1-ap0 上直接 tcpdump 不能把 AP 接口变成 monitor）
```

反例：如果只是 `iw dev` 能看到接口，但 ubus 没有 ifname，说明 BSS 没启动；
如果 logread 只有 DFS/radar 记录，那是另一类问题（CAC 等待），不要混为一谈。

---

## 9. 未解的问题

```text
1. 本次没有任何驱动侧日志证明 ath11k 收到了 COLOR_CHANGE_REQUEST 却没回完成事件；
   只能从 hostapd 的状态和已知上游 bug 推断。也没有证据区分：
   - 倒计时未完成 / 完成通知未送达
   - 收到通知但移除 BCCA 元素失败（"Failed to remove BCCA element"）
   - BSS 重载/停止/启动过程中残留切换状态
2. he_bss_color=128 的来源已定位到 UCI schema 默认值，但 netifd 具体在哪一步把它
   写进 hostapd 配置（脚本里没有 he_bss_color 字样）尚未追到。
3. 关掉 coloring 后是否还会在极端情况下出现同类卡死（例如 DFS 切换期间），
   需要长期观察。本次恢复同时做过 radio 重建，不能单独归因于关着色。
4. 日志计数口径不一致：13:12:20–13:16:39 共 259 秒、968 条，与“每 11 秒一条”
   对不上。需要分别统计总行数、错误匹配数、按 BSS 去重后的条数。
5. 还没有空口证据：LuCI 禁用和 netifd 缺 ifname 只能证明控制面没起来，
   不能证明原 Beacon 已经停止；需要独立 monitor 接口抓包。
6. 现场是否启用 MBSSID（mbssid=1）尚未核对；如果启用，还要确认运行的
   mac80211/backports 是否包含 7.6 的 revert。
```

---

## 10. 安全性：BSS coloring 会被攻击利用吗

### 10.1 它不是安全边界

```text
颜色值 0–63 写在 HE Operation 元素里，任何能收到 beacon 的设备都能读到；
它只影响 CCA/空间复用判决（同色按 intra-BSS 处理，异色可用更高 OBSS-PD 阈值），
不参与认证、不参与密钥派生、不影响 WPA2/WPA3。

改颜色 ≠ 能接入
知道颜色 ≠ 能解密
同色 ≠ 能冒充 BSS（还要过 SAE/PSK）
```

### 10.2 但它有一个真实的可用性（DoS）面

```text
标准流程（hostapd）：
  驱动/STA 上报 color collision
  → 持续 ≥ 50 秒（DOT11BSS_COLOR_COLLISION_AP_PERIOD）
  → 选新颜色，进入 CCA（cca_in_progress = true）
  → 等驱动完成；期间拒绝任何 set_beacon

攻击者能做的：
  1. 在射程内发送同色 BSS 的帧，让目标 AP 或其 STA 认为存在颜色冲突
  2. 或伪造 STA 的“颜色冲突报告”给 AP
  3. 冲突持续 50 秒，即可把目标推进 CCA 流程
```

叠加本文第 2 节描述的驱动 bug（切换永不完成），结果就是：

```text
CCA 卡死 → 该 radio 的 BSS 全部起不来 → 只能重启 radio / 重启设备
```

Cisco 有专门专利 **US11012469B2**（2021）：
"Detecting and preventing denial of service attacks due to fraudulent
BSS color collision events" —— 说明这是被产业界承认的攻击面。

### 10.3 威胁等级

| 维度 | 评估 |
| --- | --- |
| 机密性 | 无影响（颜色本来就公开） |
| 完整性 | 无影响（不改配置、不伪造数据） |
| 可用性 | **有**：目标 radio 的 BSS 可能长时间不可用 |
| 前提 | 攻击者在射频覆盖内，能发送 802.11 帧 |
| 成本 | 比直接干扰/去认证更高，但可自动化、更隐蔽 |
| 与 bug 的关系 | 攻击负责“触发”，驱动 bug 负责“放大成卡死” |

结论：**是可用性风险，不是入侵风险**。只有颜色切换流程无法完成或清理失败时，
才会退化成“长时间不可用”。

---

## 11. 为什么只有靠窗的两台（AX6600-P1 / XR1710G）

### 11.1 最可能的解释：邻居密度 + 随机颜色

```text
OpenWrt schema 默认 he_bss_color = 128 → hostapd 取随机 1–63
窗边能收到更多邻居 BSS → 撞色概率显著上升
撞色 → 冲突事件 → 50 秒后 CCA
```

### 11.2 不能排除的其他因素

```text
- 驱动差异：ath11k 与 mt7996 对 color change 的完成路径不同
- 固件版本对 BSS color 的支持程度
- 邻居里存在异常设备（固定 color 0、低质 AP、Mesh）
- 真正的恶意设备（需要第 12 节证据排除）
```

**拿到证据之前不假定是攻击。**

---

## 12. 证据采集（交给调查 agent）

### 12.1 邻居 BSS Color 普查（最关键）

```bash
# 需要独立 monitor 接口：普通 AP 接口 (phy1-ap0) 不能直接抓 802.11 管理帧
iw phy phy1 interface add mon0 type monitor
ip link set mon0 up
# monitor 跟随该 phy 当前信道；要轮询其他信道需另设 channel / 跳频
tcpdump -i mon0 -y IEEE802_11 -w /tmp/beacons.pcap 'type mgt subtype beacon'

# 抓完后清理，避免多一个接口影响现场
iw dev mon0 del
```

用 Wireshark 打开 pcap，看 HE Operation → BSS Color。

邻居清单（`iw scan` 不显示 color，但能看数量/信道/信号）：

```bash
iw dev phy1-ap0 scan | grep -E '^BSS|SSID|freq|signal'
```

产出：

```text
- 邻居数量、信道分布
- 每个邻居的 BSS Color（重点：有没有和本机相同的）
- 是否有固定 color 0 或明显异常的 AP
```

### 12.2 驱动层冲突上报

```text
ath11k：dmesg / debugfs 是否有 color collision 日志
mt76 ：/sys/kernel/debug/ieee80211/phy*/mt76/ 统计
hostapd：调高 log_level，观察是否打印冲突与换色过程
```

### 12.3 时间线对齐

```text
把 CCA 卡死时间与以下事件对齐：
- 邻居 AP 上下线（扫描记录）
- 本机 wifi reload / ACS
- 客户端大量上下线
```

### 12.4 受控实验（需批准）

```text
用一台测试 AP 设置与目标相同的 BSS Color，持续发送 beacon 50 秒以上，
观察目标是否进入 CCA、是否卡死。
这是验证“攻击可行性”的直接方法，但会把目标 radio 打挂，必须约时间。
```

### 12.5 重启前保存现场

```bash
# 先取证，再 wifi down/up；重启会清掉 cca_in_progress 和相关状态
logread > /tmp/logread.txt
dmesg > /tmp/dmesg.txt
ubus call network.wireless status > /tmp/wireless-status.json
iw dev > /tmp/iw-dev.txt
grep -E '^(mbssid|he_bss_color)=' /var/run/hostapd-phy*.conf > /tmp/hostapd-color.txt
```

重点找：

```text
- 首次异常前后的接口 started / stopped / reload 记录
- "Failed to remove BCCA element"
- 驱动侧 color change / beacon tx 事件
- 同一时间窗口内的 DFS / CAC / CSA 记录
```

---

## 13. 不禁用 coloring 的缓解方案

```text
1. 只在 2.4G 关闭，5G/6G 保留（当前采用）
     uci set wireless.radio1.he_bss_color_enabled='0'
   2.4G 邻居最密、coloring 收益最小

2. 看门狗：检测到卡死自动重启该 radio
   条件：最近 N 分钟 "Cannot set beacons" 超过阈值
   动作：wifi down radioX && wifi up radioX
   优点：保留 coloring；缺点：只损失几秒，但治标

3. 固定一个邻居不用的颜色（仅限受控实验）
   先普查（12.1），再选 1–63 里没被使用的值：
     uci set wireless.radio1.he_bss_color='17'
     uci commit wireless && wifi reload
   注意：固定初始颜色不能禁止后续冲突检测和颜色切换；
   持续冲突 ≥50 秒仍会进入 CCA，所以不能当作根因修复。

4. 跟踪上游修复（见第 7 节）

5. 监控指标
   每分钟 CCA 报错计数 / 颜色变化次数 / 邻居同色 BSS 数量
```

---

## 14. 判定标准

```text
“被攻击”成立需要同时满足：
  [ ] 邻居中存在长期使用相同 color 的设备，且不是正常邻居
  [ ] 该设备帧特征异常（固定 color、异常 HE Operation、非标准间隔）
  [ ] 受控实验能在目标上复现 CCA 卡死
  [ ] 换色/隔离该邻居后问题消失

“环境问题”成立：
  [ ] 邻居数量多、同色 BSS 确实存在
  [ ] 关闭该 radio 的 coloring 后长期不再复发
      （固定颜色只能作为辅助证据：换色后仍需观察是否再次进入 CCA）
```

注意：以上只是归因标准，不是“攻击已发生”的证据。正常邻居和恶意设备
都可能走同一条颜色冲突 → CCA 路径；没有空口和驱动证据时，默认按环境问题处理。

---

## 15. 分工建议

```text
Agent 1（协议/安全）
  梳理 802.11ax BSS color 流程与攻击面；读 US11012469B2，
  提炼“伪造冲突”的可检测特征；判断现有日志能否区分真伪。

Agent 2（射频测量）
  在 .151 / XR1710G 上做邻居 BSS Color 普查；与靠里的设备做对照。

Agent 3（驱动/固件）
  打开 color collision 调试，确认冲突来源（AP 自身 vs STA 上报）；
  记录卡死时的 cca_in_progress / color_collision_bitmap；
  对比 ath11k 与 mt7996 的完成路径。

Agent 4（运维缓解）
  实现 13.3 的 watchdog（先 dry-run 只记录）；
  评估固定颜色的长期稳定性；制定复发处置流程。
```

---

## 16. 参考（安全与范围部分）

```text
Cisco 专利 US11012469B2
  Detecting and preventing denial of service attacks due to
  fraudulent BSS color collision events
  https://patents.google.com/patent/US11012469B2
```
