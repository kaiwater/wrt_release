# [mt76/mt7996e] 2.4G `channel=auto` 后 hostapd `add_iface failed`，`wifi reload` 无法恢复

> 状态：待提交讨论。文中 MAC/SSID 已用占位符，发出去前再按需替换。

## Summary / TL;DR

Gemtek XR1710G（Airoha an7581 + MediaTek MT7996E，Wi-Fi 7）在
`2.4G channel=auto + htmode=EHT20 + 7 个 AP VAP` 的配置下，ACS 能选出
ch6，但 hostapd 在 beacon 阶段失败：

```text
ACS-COMPLETED freq=2437 channel=6
Failed to set beacon parameters
Interface initialization failed
hostapd.add_iface failed for phy phy0.0 ifname=phy0.0-ap0
```

2.4G 停在 `Channel: 0`、`Tx-Power: 0`。反复 `wifi reload` 无效；
`wifi down; sleep 3; wifi up` 之后 2.4G 正常，之后 `channel=auto` 也能
正常选到 ch11。VAP 数量、EHT20、txpower 都不是根因。

**English summary:** On MT7996E (XR1710G, an7581, ImmortalWrt SNAPSHOT),
switching the 2.4 GHz radio to `channel=auto` with `EHT20` and 7 AP VAPs
makes hostapd fail at beacon setup / `add_iface` after ACS completes.
`wifi reload` never recovers; a full `wifi down/up` does. The same device
also shows an independent `ap-mld0` (6 GHz/MLO) `add_iface` failure on
phy0.2.

## Environment

| 项 | 值 |
|---|---|
| Device | Gemtek XR1710G (UBI) |
| SoC | Airoha an7581 |
| WiFi | MediaTek MT7996E (`14c3:7990` / `14c3:6639`), Wi-Fi 7 |
| Firmware | ImmortalWrt naoki66 XR1710G SNAPSHOT `r0-8b28a83c` |
| Kernel | 6.18.60 |
| hostapd / wpa_supplicant | v2.12 |
| hostapd-common | `2026.08.07~831364bf-r6` |
| wpad | `wpad-wolfssl-2026.08.07~831364bf-r6` |
| mt76 | `2026.10.28~0936617d-r2` |
| mt7996e firmware | Build Time `20260721...`, HW/SW `0x8a108a10` |
| wifi-scripts | `1.0-r4` |
| LuCI | `luci-base` / `luci-mod-network` / `luci-mod-status` `26.315.10273~ad75cde` |
| libiwinfo | `2026.05.26~66bdd1a0-r1` |
| rpcd-mod-iwinfo | `2026.10.28~469d7852-r1` |

## Configuration

2.4G radio（`radio0`）：

```text
option band '2g'
option channel 'auto'
option htmode 'EHT20'
option country 'CN'
option beacon_int '160'
```

- 2.4G 上有 **7 个 AP VAP**（都启用）。
- hostapd 生成的关键行：

```text
country_code=CN
hw_mode=g
channel=0
ieee80211ax=1
ieee80211be=1
```

- 5G：ch36 / EHT160；6G：ch37 / EHT320；MLO `mlo0` 使用 radio1+radio2。

## Steps to reproduce

1. 2.4G 配置为 `channel=auto`、`htmode=EHT20`，保持 7 个 AP VAP；
2. `uci commit wireless; wifi reload`（或 LuCI 里“保存并应用”）；
3. 观察 hostapd 日志和 `iwinfo phy0.0-ap0`。

## Expected

- ACS 完成后 2.4G 正常 beacon，`iwinfo` 显示实际信道与 Tx-Power；
- 或者 ACS 结果无效时 hostapd 给出可恢复的失败，wifi-scripts 能重试。

## Actual

```text
ACS: Automatic channel selection started, this may take a bit
phy0.0-ap0: interface state COUNTRY_UPDATE->ACS
phy0.0-ap0: ACS-STARTED
phy0.0-ap0: ACS-COMPLETED freq=2437 channel=6
phy0.0-ap0: interface state ACS->DISABLED
phy0.0-ap0: AP-DISABLED
hostapd: ACS: Possibly channel configuration is invalid, please report this along with your config file.
hostapd: ACS: Failed to start
hostapd: Failed to set beacon parameters
hostapd: Interface initialization failed
phy0.0-ap0: interface state COUNTRY_UPDATE->DISABLED
hostapd: phy0.0-ap0: Unable to setup interface.
hostapd: hostapd.add_iface failed for phy phy0.0 ifname=phy0.0-ap0
```

结果：

```text
phy0.0-ap0  Mode: Master  Channel: 0 (unknown)  HT Mode: EHT20
            Tx-Power: 0 dBm  Noise: -100 dBm
```

2.4G 实际上不可用；2.4G survey 本身正常（2412/2417 MHz noise
-84/-82），所以不是 survey 数据缺失。

## What was tried

- `wifi reload` 多次：每次都停在同一处；
- 固定 `channel=6`：仍然 `Failed to set beacon parameters` / `add_iface failed`；
- `htmode=HE20`（关闭 EHT）：仍然失败；
- `txpower=20`：仍然失败；
- 把 2.4G VAP 从 7 减到 4：仍然失败；
- `wifi down; sleep 3; wifi up`：**2.4G 起来**；
- 完整重启后把 `channel` 设回 `auto`，ACS 选 ch11，2.4G 正常；
- 再把 `htmode` 恢复 `EHT20`、`txpower` 恢复 auto、7 个 VAP 全部启用，
  仍然正常（当前状态：ch11 / EHT20 / 20 dBm / noise -81）。

## Analysis: failure is below LuCI

```text
LuCI（写 UCI）
  -> /sbin/wifi + wifi-scripts（生成 /var/run/hostapd-phy0.0.conf）
       -> hostapd（ACS / beacon / add_iface）
            -> mt7996e 驱动/固件
```

- LuCI 只负责把 `channel=auto` 写进 UCI；
- 失败发生在 hostapd → mt7996e 的 beacon/add_iface 阶段；
- `wifi reload` 只重载 hostapd，不重启 phy；这个状态下清不掉；
- `wifi down/up` 才会重置 phy，之后 ACS/auto 正常。

怀疑点：

1. `wifi-scripts` 对“切换 channel/htmode/auto”使用 reload，而
   hostapd/phy 在某些状态下需要完整 down/up；
2. hostapd 的 `ACS: Possibly channel configuration is invalid` /
   `add_iface failed` 只进 syslog，LuCI 仍显示“已应用”；
3. MT7996E 的 `EHT20 + ACS` / 多 VAP / MLO 状态机可能没有完全对齐；
4. 接口组合本身是 `#{ AP, mesh point } <= 16, total <= 19`，7 个 2.4G
   VAP 并未超过驱动声明的上限，所以不是明显的组合超限。

## Workaround

- 切 2.4G `auto` 或改 `htmode` 后，如果 2.4G 没起来，直接：

  ```sh
  wifi down
  sleep 3
  wifi up
  ```

- 不要在失败后反复 `wifi reload`。
- 6G/MLO 不用时，可以禁用 `mlo0` / radio2，避免 `ap-mld0` 反复失败。

## Additional observation: disabling the default 2.4G VAP breaks LuCI

- 把 2.4G 的 **默认 VAP** `default_radio00024g`（`3000M8_2.4G`）禁用、但保留
  其余 6 个 `xr_*` VAP 时，LuCI 无线页会抛：

  ```text
  TypeError: Cannot read properties of undefined (reading 'indexOf')
  ```

  页面不可用；`curl http://<router>/` 仍返回 200，uhttpd/rpcd 正常。
- `ubus call network.wireless status` 里不再有 `default_radio00024g` 的
  section；LuCI 的 JS 假设默认无线接口一定存在。
- 重新 `uci set wireless.default_radio00024g.disabled='0'` + `wifi down/up`
  后，ubus 数据恢复，浏览器**硬刷新**（Ctrl+Shift+R / 无痕）即可恢复页面。
- 建议 LuCI 对“默认无线接口被禁用/缺失”做兜底，而不是抛 `indexOf`。

### Community references for the LuCI default-interface assumption

- **openwrt/openwrt#11725** — “Disabling wifi in LuCI fails in most cases”：
  LuCI 的 Disable 会写 `wireless.default_radio0.disabled=1`；日志出现
  `Bug: PHY is undefined for device 'radio0'`。根因是 netifd 的
  `wireless_set_data`/SET_DATA 竞态，最后由
  `7a58b995 wireless: update prev_config on SET_DATA notify` 修复
  （23.05 / 22.03.5 一带）。不是同一个 `indexOf`，但同样是
  “LuCI 假设 default_radio* 一定存在”。
  <https://github.com/openwrt/openwrt/issues/11725>
- **openwrt/luci#5468 / #5726 / #5771** — 改无线设置后出现
  `TypeError ... (reading 'value')`，常见于 country/无线配置不完整、
  旧版 LuCI/libiwinfo；新版 LuCI 已修一部分。
  <https://github.com/openwrt/luci/issues/5468>
  <https://github.com/openwrt/luci/issues/5726>
  <https://github.com/openwrt/luci/issues/5771>
- **openwrt/luci#5800** — radio/interface 缺失时
  `TypeError chan.options[0] is undefined`；同样是前端没处理缺失对象。
  <https://github.com/openwrt/luci/issues/5800>
- **openwrt/luci#769** — 无线配置（monitor 等）导致 LuCI Lua/前端错误；
  有对应修复。
  <https://github.com/openwrt/luci/issues/769>
- 没有搜到逐字命中 `Cannot read properties of undefined (reading
  'indexOf')` 的无线 issue；这类错误通常需要浏览器 console 的 stack +
  `ubus call network.wireless status`（默认 VAP 禁用时）才能定位到具体
  LuCI JS 行。建议单独给 LuCI 开 issue，而不是混在 MT7996E 驱动 issue 里。

**社区常见结论/规避**：`default_radio*` 在 netifd/驱动层不是特殊不可删的
section，但 LuCI 的无线/网络页面长期假设它存在；要减少/改名 SSID 时，
保留 default 接口、只禁用额外的 `wifinet*`/`xr_*` 是常见做法。确实要删
default 的话，用 UCI 管理并接受 LuCI 可能报错，或给 LuCI 打前端兜底补丁。

## Additional observation: 6G/MLO `ap-mld0`

同机同固件，6G/MLO 还有一个独立失败：

```text
hostapd: ap-mld0: interface state COUNTRY_UPDATE->DISABLED
hostapd: hostapd.add_iface failed for phy phy0.2 ifname=ap-mld0
```

```text
ap-mld0  ESSID: "<MLO-SSID>"
         Mode: Master  Channel: 0 (unknown)  HT Mode: EHT320
         Tx-Power: 0 dBm
```

- 6G radio2：`channel=37`、`htmode=EHT320`；
- `mlo0` 使用 radio1+radio2；
- 5G `phy0.1-ap0` ch36 EHT160 正常，只有 6G/MLO 失败。
- 不确定 CN 下 6GHz/MLO 是否是预期支持范围；如果上游认为这是独立问题，
  可以单独开 issue。

## Related observation: ath11k multi-VAP + noise +75

另一台设备（Aliyun AP8220，ipq807x，ath11k）也出现了“多 VAP + 全量重启”
才能恢复的状态：

- 5G survey noise 变成 **+75 dBm**（2.4G 正常 -104）；
- `wifi reload` 不重置 survey（`channel active time` 仍是 43.9h）；
- 删除第 9 个 VAP 并 reload（触发 phy 重启）后，survey active time 变
  100s，noise 恢复 **-107 dBm**；
- dmesg 有 `chip_id 0x0 chip_family 0x0 board_id 0xff soc_id 0xffffffff`，
  但 5G 数据面一直正常（客户端 -61，866/702 Mbps）。
- 这台和 MT7996E 不是同一个驱动，但“多 VAP + 自动/重载 + 需要完整 phy
  重启”的模式相似，可作为参考。

## Related upstream reports

- OpenWrt #12229 — ath11k QCN9024 160MHz：`Survey is missing noise floor`，
  缺少 RX/busy time：
  <https://github.com/openwrt/openwrt/issues/12229>
- OpenWrt #16537 — 多 SSID + 80→160MHz 导致 radio down（MT7981）：
  <https://github.com/openwrt/openwrt/issues/16537>
- ath11k 默认 noise floor 补丁（`ATH11K_DEFAULT_NOISE_FLOOR -95`，
  “TODO: Use real NF”）：
  <http://lists.infradead.org/pipermail/ath11k/2021-December/002374.html>
- OpenWrt 论坛 WAX202 “max number of SSIDs”：接口组合 16 total、8/band：
  <https://forum.openwrt.org/t/wax202-max-number-of-ssids/166389>

## Questions for maintainers

1. `wifi reload` 在 hostapd `add_iface failed` 后是否有设计上的恢复路径？
   还是应该由 wifi-scripts 对 channel/htmode 变化做 full restart？
2. MT7996E 上 `2.4G EHT20 + ACS` 是否是受支持的组合？失败时 hostapd
   是否应该回退到固定信道或 HE？
3. `ap-mld0` 的 6G EHT320 / MLO 在 CN 下是否受支持？失败是否预期？
4. LuCI/wifi-scripts 是否应该把 hostapd 的 `ACS failed` / `add_iface failed`
   回传到“应用”结果，并自动重试一次 full restart？

## Data collection (before posting)

请在设备上补充并附上（替换 MAC/SSID）：

```sh
cat /etc/openwrt_release
uname -a
hostapd -v
apk list --installed | grep -E 'hostapd|wpa|mt76|wifi-scripts|mt7996'
uci show wireless > /tmp/wireless.txt
iw phy phy0 info > /tmp/phy0.txt
iwinfo > /tmp/iwinfo.txt
logread -e hostapd > /tmp/hostapd.log
dmesg > /tmp/dmesg.log
```

并在复现后附上：

```sh
iwinfo phy0.0-ap0 info
grep -E '^(interface|bss=|channel|hw_mode|ieee80211ax|ieee80211be)' /var/run/hostapd-phy0.0.conf
```

## Checklist before posting

- [ ] 替换 MAC / BSSID / SSID / 密码
- [ ] 确认是否只保留 2.4G auto 的最小复现配置
- [ ] 附上 `logread -e hostapd` 的完整失败段
- [ ] 说明 `wifi down/up` 后是否稳定、是否再次复现
- [ ] 如果 6G/MLO 不是本 issue 重点，拆成单独 issue
