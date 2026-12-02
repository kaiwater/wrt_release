# mt_wifi 噪声数据接口变更（给 OpenWrt Radio Noise Dashboard）

日期：2026-11-19  
上游：`wrt_release/tools/mtwifi-airquality/`  
下游：`$HOME/Other/OpenWrt Radio Noise Dashboard`

## TL;DR

1. **接口格式不变**：仍然是 hostname + `frequency:` / `noise:`，现有
   `rd_parse_sample()` 不用改就能继续采集。
2. **默认行为变了**：`getDbm_mtwifi.sh` 的 `DBM_SOURCE` 默认从 `client`
   改为 `auto`。**没有 STA 的 radio 现在也会返回 dBm**，数值来自背景
   噪声低包络，不再是 `n/a`。
3. **新增可选元数据**：每个 `noise:` 后多三行
   `noise_scope:`、`noise_bg:`、`sta_count:`。旧解析器会忽略；想区分
   “客户端链路”/“背景噪声”或统计 STA 数量的代码可以读它们。

适用 AP（mt_wifi，LuCI command `cfg0a9944` →
`/root/getDbm_mtwifi.sh`）：

```text
192.0.2.144  RAX3000MeH
192.0.2.146  RAX3000M128-2512H
192.0.2.148  RAX3000M256-2512H
192.0.2.149  WR30U-2512H
```

2026-11-19 起，非 mt_wifi 的 getDbm（QCA / mt76 / BE12Pro）也输出同一组
字段：`noise_scope`、`noise_bg`、`sta_count`。它们的 `noise` 本来就是
`iw survey` 的真实 per-channel noise，因此：

```text
noise_scope: bg
noise_bg: <与 noise 相同，保守复制>
```

取不到 noise 时输出 `noise: n/a`、`noise_scope: none`、`noise_bg: n/a`；
`sta_count` 取不到时保守回退为 `0`。

已覆盖的 AP：

```text
192.0.2.145  AP8220-P1      qca-2phy
192.0.2.156  AP8220-P3      qca-2phy
192.0.2.150  AX6600-P1      qca (3 radio)
192.0.2.151  AX6600-P2      qca (3 radio)
192.0.2.155  AP8220-P2      qca (2 radio)
192.0.2.23   AX3600         qca-3phy
192.0.2.152  XR1710G        mt76
192.0.2.153  BE12Pro        mt76
```

**文件名规则**：mt_wifi AP 用 `/root/getDbm_mtwifi.sh`；非 mt_wifi
（QCA/mt76/BE12Pro）用 `/root/getDbm.sh`。`.153` BE12Pro 原来误用了
`getDbm_mtwifi.sh`，2026-11-19 已改名为 `/root/getDbm.sh`，LuCI command
同步指向新文件。升级后务必用 `uci show luci | grep command` 核对路径。

## 现在的输出

```text
WR30U-2512H
	frequency:		2472 MHz [in use]
	noise:			-84 dBm
	noise_scope:		client
	noise_bg:		-93 dBm
	sta_count:		3
	frequency:		5745 MHz [in use]
	noise:			-108 dBm
	noise_scope:		bg
	noise_bg:		-108 dBm
	sta_count:		0
```

- 2.4G 有 3 个 STA：`noise` 是客户端链路估计，`noise_scope=client`。
- 5G 无 STA：`noise` 回退到背景低包络，`noise_scope=bg`。
- `noise_bg` 是该 radio 的背景低包络（窗口内没有收到帧的有效样本时为
  `n/a`），无论当前 `noise` 来自哪里。
- `sta_count` 是该 radio 所有 VAP 的关联 STA 总数；AP 总数把 2.4G +
  5G（以及 6G）相加即可。

非 mt_wifi（`.150` AX6600-P1）示例：

```text
AX6600-P1
	frequency:		2412 MHz [in use]
	noise:			-96 dBm
	noise_scope:		bg
	noise_bg:		-96 dBm
	sta_count:		9
```

## 字段语义

| 字段 | 含义 | 范围 / 备注 |
|---|---|---|
| `noise` | `auto` 模式下：有 STA 用客户端链路估计，无 STA 用背景低包络 | `-110 .. (max_client_rssi-15)`；正常都有值 |
| `noise_scope` | `noise` 的来源 | `client` / `bg` / `none` |
| `noise_bg` | 背景噪声低包络 | `-110 .. -70 dBm`；没有有效样本时 `n/a` |
| `sta_count` | 该 radio 所有 VAP 的关联 STA 总数 | 整数；查询失败可能低估 |
| `noise_dbm`（dat） | 同 `noise` 的纯数字形式 | 无 STA 时在 `auto` 下不再是 `n/a` |
| `per_bg`（dat） | 低包络对应的原始 RX CRC 百分比 | 0–99 |
| `bg_samples`（dat） | 背景窗口已积累的 5s 样本数 | 满窗 60（5 分钟） |

非 mt_wifi 的 `noise` 始终是驱动 survey 的真实背景值，`noise_scope`
固定为 `bg`，`noise_bg` 直接复制 `noise`；没有 `client` 分支。

### 这些值怎么算的

- 每 5 秒读一次 `iwpriv <if> stat` 的累计 `Rx success` / `Rx with CRC`，
  得到该采样周期的 `per_1s`。
- `noise`（客户端链路）：把 `per_30s` 映射成 dBm，再用
  `max_client_rssi - 15` 做上限夹逼；没有关联 STA 就没有这个值。
- `noise_bg`：最近 **5 分钟**内所有 5s 采样 `per_1s` 的**最小值**，
  再映射成 dBm。低包络，不做客户端夹逼，所以空闲时也能输出。没有收到
  帧的空窗不计入；没有有效样本时输出 `n/a`。
- `sta_count`：对 radio 下每个 VAP 调 `ubus call iwinfo assoclist`
  求和；结果缓存 `STA_TTL`（默认 30s），不是每 5s 查询。
- PER → dBm 映射：`≤1% → -110`，`60% → -90`，`≥99% → -70`，中间线性。

> `noise_bg` 是 **CRC 低包络代理**，不是校准过的 noise floor。
> mt_wifi 没有真实底噪接口；它的价值是“环境背景趋势”，不是绝对精度。
> 客户端的重传仍会污染全局 CRC；5 分钟取最小值只能降低影响，不能
> per-STA 隔离。窗口内完全没有 CRC 错误时会停在地板值 `-110 dBm`，
> 这只表示“没观察到 CRC 错误”，不代表真实底噪是 -110。

### STA 数量与 I/O 开销

- `sta_count` 是**只读驱动查询**，不是文件锁，也不占 I/O 锁；
  它不会写 dat，不会和采集循环抢文件锁。
- 每个 VAP 一次 `ubus call iwinfo assoclist`；`.144` 17 个 VAP 一轮
  约 **60 ms**，`.149` 9 个 VAP 约 **35 ms**。
- 默认 `STA_TTL=30`，即每 30 秒才扫一轮，平均 CPU 远低于 0.5%；
  dashboard 每分钟采集一次，30s 的计数延迟可以接受。
- 不建议把 `STA_TTL` 降到 1s：那会退化成高频驱动查询，和之前
  1s `iwpriv stat` 干扰吞吐的问题同类。
- ubus 失败时用 `iwinfo <vap> assoclist` 文本输出兜底；两者都失败时
  该 VAP 计 0，`sta_count` 可能低估。
- 非 mt_wifi（QCA / mt76 / BE12Pro）用只读 `iw dev <vap> station dump`，
  按当前 frequency 找到同频所有 AP VAP，再对 MAC 去重；同样不锁文件。
  实测 HTTP endpoint 总耗时约 `0.27–0.56 s`，低于 collector 的 2 s 超时。
- `clients` 是旧的 0/1 链路活动标志（来自 `Rssi:` 链值），不是 STA
  数量；需要数量请用 `sta_count`。

## 对 dashboard 的影响

### 1. 空闲 radio 不再缺数据

以前 5G 没有 STA 时是 `n/a`，采集器会当作失败样本；现在会得到背景值。
`noise_scope=bg` 表示这条数据不是客户端链路。

### 2. 同一 radio 的序列会在 client / bg 之间切换

STA 关联/断开时，`noise` 可能从 `-108`（bg）跳到 `-90`（client），
这是语义切换，不是环境突变。建议：

- 在 `samples` 表增加 `scope` 列（`client` / `bg`），或至少按
  `noise_scope` 分开统计；
- 做基线/告警时，**不要把 `client` 和 `bg` 混在同一个均值里**；
- 如果暂时不改表结构，至少在变更时间点（2026-11-19）前后把序列
  视为两段，避免历史均值被拉偏。

### 3. 启动后的前 5 分钟

`bg_samples` 从 0 开始积累，刚重启 `mtwifi_dash` 时 `noise_bg` 只是
少量样本的最小值，可能偏高（偏差）。建议：

- `bg_samples < 60` 时标记为“预热”，或直接忽略；
- 满 5 分钟后低包络才稳定。

### 4. dat 不新鲜时的回退

`getDbm_mtwifi.sh` 只在 `/tmp/mtwifi_airquality.dat` 的 `epoch` 距现在
≤10 秒时走上述路径。dat 过期/服务未启动时会回退到
`iwinfo + 累计 PER`，此时：

- 输出仍然有 `frequency:` / `noise:`，但**没有** `noise_scope` /
  `noise_bg` 行；
- 数值来自累计 CRC，和 dat 的窗口值不完全可比。

dashboard 侧建议：缺 `noise_scope` 时按“未知来源”处理，不要默认当成
客户端链路。

### 5. 校准基线

`config/profiles.json` 里 2.4G/5G 的 `baseline_dbm` / `min_dbm` /
`max_dbm` 是按旧的客户端链路值/真实底噪调的。背景低包络通常更负
（例如 `.149` 5G `-108`），接入后可能出现“长期偏低”的观感。建议：

- 先观察一周，按 `scope=bg` 的 P10/P50 重新设基线；
- 告警阈值区分 `scope`；
- 不要把 `bg` 的低包络直接和非 mt_wifi AP 的 `survey noise` 做绝对
  数值比较，两者定义不同。

## 兼容性 / 解析建议

现有解析逻辑（`lib.php: rd_parse_sample()`）只读：

```text
frequency: <n> MHz [in use]
noise: <n> dBm
```

新增行不会破坏它：`noise_bg:` 不匹配 `^noise:`（`noise` 后必须紧跟
冒号），而且解析器找到第一条 `noise:` 后就 `break`。

如果要利用新维度，可以这样扩展（伪代码/PHP）：

```php
if (preg_match('~^noise:\s*(-?[0-9]+)\s*dBm~i', $ln, $n)) {
    $noise = (int)$n[1];
    $scope = null;
    $bg    = null;
    $stas  = null;
    for ($k = $i + 1; $k < min($i + 8, count($lines)); $k++) {
        if (preg_match('~^noise_scope:\s*(client|bg|none)~i', trim($lines[$k]), $m)) {
            $scope = strtolower($m[1]);
        }
        if (preg_match('~^noise_bg:\s*(-?[0-9]+)\s*dBm~i', trim($lines[$k]), $m)) {
            $bg = (int)$m[1];
        }
        if (preg_match('~^sta_count:\s*([0-9]+)~i', trim($lines[$k]), $m)) {
            $stas = (int)$m[1];
        }
    }
    // 没有 noise_scope/sta_count 说明是 dat 过期回退，记为 null/unknown
}
```

建议 `samples` 表：

```sql
ALTER TABLE samples ADD COLUMN scope TEXT;  -- client / bg / NULL
```

写入时 `scope` 缺失就存 `NULL`；查询/绘图时按 `scope` 分组或过滤。

## 需要你确认/选择

1. 是否接受 `noise` 在无 STA 时返回背景值（当前上游已按此默认）？
2. 是否给 `samples` 加 `scope` 列，还是只在应用层按变更日期分段？
3. 基线是否按 `scope=bg` 重新采样一周后再调？
4. 如果希望某个 AP 保持旧行为（无 STA 就 `n/a`），上游可以把该 AP 的
   LuCI command 换成 wrapper：

   ```sh
   # /root/getDbm_client.sh
   #!/bin/sh
   DBM_SOURCE=client exec /root/getDbm_mtwifi.sh
   ```

   然后把 `luci.@command[...].command` 指向它即可。

## 验证命令

在 AP 上：

```sh
# 当前 endpoint（dashboard 实际采集的）
curl -s http://127.0.0.1/cgi-bin/luci/command/cfg0a9944

# 三种数据源
/root/getDbm_mtwifi.sh
DBM_SOURCE=client /root/getDbm_mtwifi.sh
DBM_SOURCE=bg /root/getDbm_mtwifi.sh

# 原始 dat
grep -E '^\[|^iface|^channel|^clients|^client_rssi|^noise|^noise_scope|^noise_bg|^per_bg|^bg_samples' \
  /tmp/mtwifi_airquality.dat
```

在 dashboard 主机上：

```sh
cd "$HOME/Other/OpenWrt Radio Noise Dashboard"
php collector.php
```

## 变更记录

- 2026-11-19：`getDbm_mtwifi.sh` 默认 `DBM_SOURCE=auto`；新增
  `noise_scope` / `noise_bg` / `sta_count` 可选行；
  `.144/.146/.148/.149` 已部署验证。
- dat 新增 `noise_scope`、`noise_bg`、`noise_bg_dbm`、`per_bg`、
  `bg_samples`、`sta_count`；背景低包络跳过无帧空窗。
- 相关文档：`tools/mtwifi-airquality/README.md`、
  `changelogs/2026-11-18_0155_wifi-uplink-collapse.md`。
