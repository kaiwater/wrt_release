# [MT7981/mtwifi] 跨设备复制无线 profile 导致 BSSID 克隆与 BSS coloring 切换风暴

> 状态：已定位、已恢复；Graylog / 调查报告待补
> 设备：RAX3000M 128M（AP-A）与 RAX3000M 256M（AP-B），MT7981 + mtwifi
> 版本：ImmortalWrt 25.12-SNAPSHOT r1-573c5cd287，内核 6.12.118
> 关联：RAX 128M/256M 重刷、`docs/firmware-update-workflow.md`

## 现象

AP-A 首次刷入 128M OpenClash 镜像后 WiFi 未起。为尽快恢复无线，从 AP-B 复制了 `/etc/wireless/mediatek/` 下的三个 profile 文件到 AP-A，`wifi down/up` 后 WiFi 起来。

随后现场出现：

- 两台 AP 的 BSSID/MAC 相同；
- 客户端在两者之间反复切换；
- Kismet 观察到 802.11ax BSS coloring 切换风暴；
- Graylog 调查报告待补。

## 环境

| 项 | 值 |
|---|---|
| AP-A | RAX3000M 128M，MT7981，mtwifi |
| AP-B | RAX3000M 256M，MT7981，mtwifi |
| 固件 | ImmortalWrt 25.12-SNAPSHOT r1-573c5cd287 |
| 内核 | 6.12.118 |
| 无线 profile | `/etc/wireless/mediatek/DBDC_card0.dat`、`mt7981.dbdc.b0.dat`、`mt7981.dbdc.b1.dat` |
| MAC 维护 | `/root/rmac.sh`（直接写 per-band `.dat` 的 `MacAddress` / `MacAddress1..N`） |

## 证据

### 跨设备复制

时间线（本地时间）：

```text
12-06 22:56  AP-A 首次刷机，WiFi 未起
12-06 23:20  从 AP-B 复制 DBDC_card0.dat / mt7981.dbdc.b0.dat / mt7981.dbdc.b1.dat 到 AP-A
              wifi down/up 后 WiFi 起来
12-06 23:53  AP-A 重刷 corefix 镜像，preserve 恢复 /etc/wireless/mediatek（仍是 AP-B 副本）
12-07 12:17  /root/rmac.sh 在 AP-A / AP-B 重新生成随机 MAC，profile 变为唯一
```

### profile 内含 MAC

`strings` 可见：

```text
MacAddress=aa:bb:cc:dd:ee:01
MacAddress1=aa:bb:cc:dd:ee:02
...
```

复制后 AP-A 与 AP-B 的 `DBDC_card0.dat` / `mt7981.dbdc.b0.dat` / `mt7981.dbdc.b1.dat` 哈希相同；`rmac` 后哈希不同，MAC 也不同。

### UCI 审计

`uci show wireless | grep -E 'bssid|macaddr'` 未发现跨设备重复的 `macaddr`；问题集中在 `/etc/wireless/mediatek/*.dat` 的 profile MAC，而不是 UCI。

## 假设

- H1：`.dat` profile 携带 per-device BSSID/MAC；跨设备复制会克隆 BSSID。**已确认**。
- H2：UCI `macaddr` / `bssid` 重复导致。**已排除**（审计无重复）。
- H3：BSS coloring 参数本身有问题。**排除为主因**；`rmac` 生成唯一 MAC 后风暴停止，说明 coloring 风暴是 BSSID 冲突的次生现象。

## 实验与结果

| 变量 | 改前 | 改后 | 结果 |
|---|---|---|---|
| AP-A 无线 profile | 缺失/默认 | 复制 AP-B 的 3 个 `.dat` | WiFi 起来，但 BSSID 与 AP-B 相同 |
| AP-A/AP-B MAC | 相同 | `rmac` 重新生成 | 两台唯一，Kismet 风暴停止 |

## 结论

- 根因：跨设备复制 `/etc/wireless/mediatek/DBDC_card0.dat`、`mt7981.dbdc.b0.dat`、`mt7981.dbdc.b1.dat`，把 AP-B 的 `MacAddress` / `MacAddress1..N` 克隆到 AP-A。
- 这些文件是 per-device 的，不能跨设备复制；`/root/rmac.sh` 才是维护 BSSID/MAC 的正确入口。
- BSS coloring 切换风暴是 BSSID 冲突的次生现象，不是独立的 coloring 参数问题。

## 恢复

- AP-A/AP-B 已用 `/root/rmac.sh` 重新生成随机本地管理 MAC，profile 唯一。
- 两台 WiFi 正常，AP-A OpenClash 7881 返回 204。
- AP-A `/root/mt7981.dbdc.b0.dat` 保留了更早的自己 profile，仅作参考，未使用。

## 交接

- 刷机/恢复流程：只 preserve/restore **同一台** 的 `/etc/wireless/mediatek`；禁止跨设备复制 `DBDC_card0.dat` / `mt7981.dbdc.b*.dat`。
- profile 缺失时，在目标机运行 `/root/rmac.sh` 生成随机 MAC，或恢复该机自己的 `/root/rmac-backup-*.tar.gz`。
- 验收：
  - `strings /etc/wireless/mediatek/*.dat | grep '^MacAddress'`
  - 对比两台 `.dat` 的 `md5sum` 和 MAC
  - `uci show wireless | grep -E 'bssid|macaddr'`
  - Kismet 不再出现持续 BSS coloring 切换
- Graylog / 调查报告收到后补到本文“证据”。
