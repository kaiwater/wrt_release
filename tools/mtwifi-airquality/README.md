# mt_wifi 空口质量工具包

用于 MediaTek mt_wifi（MT7981 等）设备的空口评估、Web API 取数和现场看板。

## 文件

| 文件 | 作用 |
|---|---|
| `mtwifi_dash.sh` | procd 服务，每秒采集，维护 `/tmp/mtwifi_airquality.dat` |
| `mtwifi_dash` | `/etc/init.d/mtwifi_dash` 启动脚本（S99） |
| `mtwifi_dash.conf` | 采样间隔、窗口、性能日志配置 |
| `rax0_dash.sh` | CLI 看板：2.4G 在上、5G 在下，自动列出所有 VAP |
| `getDbm_mtwifi.sh` | Web API：输出高通 `getDbm.sh` 兼容格式，读 dat，不阻塞 |
| `restore.sh` | 一键恢复文件、sysupgrade 条目、rc.local 自启 |
| `post_upgrade_check.sh` | 升级后只读检查（型号/固件、VAP、权限、sysupgrade、rc.local、S99、服务、dat、getDbm、看板） |

## 恢复

把整个目录传到路由器，例如：

```sh
scp -r tools/mtwifi-airquality root@192.0.2.146:/tmp/
ssh root@192.0.2.146
cd /tmp/mtwifi-airquality
sh restore.sh
```

恢复后：

```sh
/root/rax0_dash.sh          # 现场看板（默认 5s，避免干扰吞吐）
/root/getDbm_mtwifi.sh      # API 格式
tail -f /tmp/mtwifi_dash_perf.log
```

## 升级后检查

只读检查，不修改任何文件：

```sh
ssh root@192.0.2.149 'sh -s' < post_upgrade_check.sh
```

或在路由器上：

```sh
sh post_upgrade_check.sh
```

输出 `[PASS]` / `[FAIL]` 和汇总；全部通过退出 0，有失败退出 1。
失败时按提示用 `restore.sh` 恢复。

## 升级注意事项

- **普通 `sysupgrade`（保留配置）**：`/etc/sysupgrade.conf` 已包含脚本、
  init 和 conf；`/etc/rc.local` 由 `base-files-essential` 的 keep.d 保留。
  升级后 rc.local 会 `enable` 并 `restart` 服务，`S99mtwifi_dash` 自动重建。
- **`sysupgrade -n`（不保留配置）**：以上全部丢失，需要用本目录
  `restore.sh` 重新恢复。
- `/tmp/mtwifi_airquality.dat`、`/tmp/mtwifi_dash_perf.log` 在 `/tmp`，
  升级/重启后自动重新生成，不需要保留。
- 升级前建议在设备上执行一次：

  ```sh
  sysupgrade -b /tmp/mtwifi-test.tgz
  tar -tzf /tmp/mtwifi-test.tgz | grep -E 'mtwifi|rax0|getDbm|rc.local'
  rm -f /tmp/mtwifi-test.tgz
  ```

  确认备份包含 `etc/init.d/mtwifi_dash`、`etc/mtwifi_dash.conf`、
  `etc/rc.local`、`root/mtwifi_dash.sh`、`root/rax0_dash.sh`、
  `root/getDbm_mtwifi.sh`。

## dat

`/tmp/mtwifi_airquality.dat`，key=value，按 `[2g]` / `[5g]` 分块：

```ini
host=...
epoch=...
updated=...
interval=1
window=30

[2g]
vaps=ra0,ra1,ra2,ra3,ra4
channel=12
freq=2467
frequency=2467 MHz [in use]
noise=-84 dBm
noise_dbm=-84
noise_scope=client
noise_bg=-96 dBm
noise_bg_dbm=-96
per_bg=6
bg_samples=60
sta_count=3
clients=1
client_rssi=-50
per_1s=72
per_30s=72
per_cum=75.5
quality=差
tx_fail_per=0.0
rssi=...
rx_rate=...
tx_rate=...
per_hist=...
```

## noise vs noise_bg

- `noise` / `noise_dbm`：**客户端链路估计**；无客户端时 `n/a`，
  `noise_scope=none`。
- `noise_bg` / `noise_bg_dbm`：**背景噪声低包络**；最近 5 分钟窗口内
  每个采样 PER 的最小值，不做客户端 clamp；`per_bg` 是原始 PER，
  `bg_samples` 是已积累的样本数（用 5s 采样时满窗 60 个）。空窗
  （该周期没有收到帧）不计入低包络；没有有效样本时输出 `n/a`。
- `sta_count`：该 radio 所有 VAP 的关联 STA 总数（按 VAP assoclist
  求和）。由 `STA_TTL` 控制刷新，默认 30s，不跟随 5s 采样。
- `getDbm_mtwifi.sh` 支持选择数据源：

  ```sh
  /root/getDbm_mtwifi.sh                 # auto，默认：有客户端用 client，否则 bg
  DBM_SOURCE=client /root/getDbm_mtwifi.sh # 只输出客户端链路，无 STA 为 n/a
  DBM_SOURCE=bg /root/getDbm_mtwifi.sh     # 只输出背景低包络
  DBM_SOURCE=auto /root/getDbm_mtwifi.sh   # 显式指定默认行为
  ```

- `getDbm_mtwifi.sh` 在每个 `noise:` 后额外输出三行可选元数据，旧解析器会忽略：

  ```text
  noise_scope:  client | bg | none
  noise_bg:     -108 dBm
  sta_count:    3
  ```

  `auto` 模式下，`noise` 无 STA 时就是 `noise_bg`；API 侧可用
  `noise_scope` 区分“客户端链路”和“背景低包络”。

- 客户端的重传仍会污染全局 CRC，`noise_bg` 用低包络降低影响，但不是
  per-STA 隔离；mt_wifi 没有 per-STA CRC，这是目前最接近背景的代理。
  `noise_bg` 不是仪器级底噪；窗口内完全没有 CRC 错误时会停在地板值
  `-110`，只表示“没观察到 CRC 错误”。

## STA 数量与 I/O

- `sta_count` 由每个 VAP 的 `ubus call iwinfo assoclist` 求和；这是
  **只读驱动查询**，不锁文件、不占 I/O 锁，也不写 dat，不会和采集循环
  抢锁。
- 结果按 `STA_TTL` 缓存（默认 30s），不跟随 5s 采样。`.144` 17 个 VAP
  一轮约 60 ms，`.149` 9 个 VAP 约 35 ms，平均 CPU 远低于 0.5%。
- 不要把 `STA_TTL` 设成 1s：那会退化成高频驱动查询，和之前 1s
  `iwpriv stat` 的问题类似；30s 对 dashboard（每分钟采样）足够。
- ubus 失败时用 `iwinfo <vap> assoclist` 文本输出兜底；两者都失败时该
  VAP 计 0，`sta_count` 可能低估，属于尽力而为。
- `clients` 仍是旧的 0/1 链路活动标志（来自 `Rssi:` 链值），不是 STA
  数量；需要数量请用 `sta_count`。

## 调参与性能

`/etc/mtwifi_dash.conf`：

```ini
INTERVAL=5       # 采样间隔（当前省 CPU 配置）
WINDOW=30        # 窗口秒数，样本数 = WINDOW / INTERVAL = 6
STA_TTL=30       # STA 数量刷新间隔（秒）
PERF_LOG=1
PERF_EVERY=60
```

- 内存/CPU 敏感设备把 `INTERVAL` 改成 2 或 5，再
  `/etc/init.d/mtwifi_dash restart`；`per_30s` 仍是 30 秒。
- 性能日志：`/tmp/mtwifi_dash_perf.log`，每分钟一行
  `cpu=...% mem_avail=...kB rss=...kB load=...`，超过 1000 行自动截断。
- `.149`（WR30U）：`INTERVAL=1` 时单核 CPU ≈ 1%；当前 `INTERVAL=5`
  预计 ≈ 0.2%，RSS ≈ 1.2 MB。

## 说明

- `.153`（Tenda BE12 Pro，MT7992E + nl80211/mt76）不是 mt_wifi，
  `iwpriv` 不可用，不适用本工具包。
- noise 是 CRC 补偿估算（PER ≤1% → -110，60% → -90，≥99% → -70 dBm），
  不是仪器级底噪。
