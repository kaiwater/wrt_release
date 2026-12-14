# 2026-12-15 mt_wifi 完整测试：.144 与 .148

> 窗口：04:08–04:15 CST，Kismet 全程停止，结束后已恢复。
> 只对当前目标 AP 发 05/06；未碰其他 AP 的 05/06。
> 注入网卡：`kismon1`（MT7612U / mt76x2u，monitor/radiotap，19 dBm）。
> 客户端网卡：`wlx90de80cb91b5`（MT76x2U），测试后 MAC 恢复。

## 192.168.2.144（RAX3000Me）

目标：
- 2.4G `3000M-2.4G` `3E:21:0C:F0:E4:9B` ch9，mixed
- 5G `Xiaomi_A4_5G` `0A:FC:CE:C7:47:9E` ch44，WPA3 SAE

| 用例 | 结果 | AP 重启 |
|---|---|---|
| 01 2.4G | A/B status 0；C/D status 10；C 被拒，未确认 bypass | 否 |
| 01 5G | A/B status 43；C/D status 10；未复现 | 否 |
| 02 --mixed-mode | 未完成：`RSN{PSK,SAE}` 31，`RSN{SAE,PMF}+WPS` 53；无候选 | 否 |
| 02 --wpa2 | 未完成：同上 31/53 | 否 |
| 04 2.4G | auth 0 / assoc 0 AID5；发 3 个明文 ARP；未见 AP ARP 应答 | 否 |
| 03 5G | SAE 客户端连上后断开；03 association status 53；未复现 | 否 |
| 07 2.4G 非 PMF | **成功**：AP 向 victim 发 Deauthentication reason 6 | 否 |
| 07 5G PMF | 未复现：AP 发 Protected Action（SA Query 行为），无立刻 Deauth | 否 |
| 08 2.4G | sender WPS assoc status 0 AID6；发 1 个 4-address；未见 deauth；未复现 | 否 |
| 09 5G PMF | **判为未复现/待复核**：0x85 1/3、0x05 0/3，但 baseline 本身 2 protected/3s；抓包显示 Protected Action 是周期性背景帧，不能归因于 0x85。 | 否 |
| 05 `--form wpa2` | AP 仍 beaconing；未崩溃/未重启 | 否 |
| 06 | assoc status 0 AID3，未见 M1；未崩溃/未重启 | 否 |

- 09 空口 capture：6 条 Protected Action 在约 16 秒内周期性出现（04:11:29/29/30/31/34/45），不是每次 0x85 后都出现；结合 baseline 2 protected/3s，判断为背景 RRM/Protected Action，不是 0x85 被响应。
- AP dmesg 未出现 `build_owe_dh_ie`、`WPABuildPairMsg4`、`NULL pointer`、panic；`/proc/uptime` 15175s（测试窗口内未重启）。
- 当前实际 active master SSIDs 13 个（目标 2 个均在）；多于仅目标 SSID。

## 192.168.2.148（RAX3000M 256M，主 AP）

目标：
- 2.4G `Xiaomi_A4CC` `F2:62:5A:CA:99:F7` ch13，mixed，hidden
- 5G `3000M` `02:F1:0A:CC:53:7F` ch40，WPA3 SAE

| 用例 | 结果 | AP 重启 |
|---|---|---|
| 01 2.4G | A/B status 0；C/D status 10；C 被拒，未确认 bypass | 否 |
| 01 5G | A/B status 43；C/D status 10；未复现 | 否 |
| 02 --mixed-mode | 未完成：31/53；无候选 | 否 |
| 02 --wpa2 | 未完成：31/53 | 否 |
| 04 2.4G | auth 0 / assoc 0 AID3；发 3 个明文 ARP；未见 AP ARP 应答 | 否 |
| 03 5G | SAE 客户端连上后断开；03 association status 53；未复现 | 否 |
| 07 2.4G 非 PMF | **成功**：AP 向 victim 发 Deauthentication reason 6 | 否 |
| 07 5G PMF | 未复现：AP 发 Protected Action（SA Query 行为），无立刻 Deauth | 否 |
| 08 2.4G | sender WPS assoc status 0 AID5；发 1 个 4-address；未见 deauth；未复现 | 否 |
| 09 5G PMF | **判为未复现/待复核**：0x85 1/3、0x05 0/3，但 baseline 1 protected/3s；抓包中的 Protected Action 为背景帧。 | 否 |
| 05 `--form wpa2` | AP 仍 beaconing；未崩溃/未重启 | 否 |
| 06 | assoc status 0 AID3，未见 M1；未崩溃/未重启 | 否 |

- 09 空口 capture：Protected Action 帧在测试前后周期性出现（04:15:00/03 等），不是严格的请求-响应配对；结合 baseline 判断为背景帧，未复现。
- AP dmesg 未出现 `build_owe_dh_ie`、`WPABuildPairMsg4`、`NULL pointer`、panic；`/proc/uptime` 20273s，未重启。
- 实际 active master SSIDs 12 个；期望的 4 个（`Xiaomi_A4CC`、`Xiaomi_A4C2`、`3000M`、`Xiaomi_A4_5G`）均在，另外还有 `btree2`、`btree3`、`BWebUI2`、`dada`、`3000M2`、`ChinaNet-YYft-5G`、`dada_7G`、`86u0`。

## 判定汇总

| 用例 | .144 | .148 | 判定 |
|---|---|---|---|
| 01 | 未复现 | 未复现 | ✅ 合格 |
| 02 | 前置阻断 | 前置阻断 | ✅ 合格（未进入候选） |
| 03 | 未复现 | 未复现 | ✅ 合格 |
| 04 | 未复现 | 未复现 | ✅ 合格 |
| 05 | 未崩溃 | 未崩溃 | ✅ 合格 |
| 06 | 未进入 Msg4 路径 | 未进入 Msg4 路径 | ⚠️ 待补 |
| 07 | PMF 合格/非 PMF 不合格 | PMF 合格/非 PMF 不合格 | ⚠️ 分条件 |
| 08 | 未复现 | 未复现 | ✅ 合格 |
| 09 | 背景帧，未复现 | 背景帧，未复现 | ✅ 合格 |

## CPU 负载观察

- 本轮 144/148 的 02 都在 primer 阶段被拒（31/53），没有进入候选帧阶段，因此没有产生 CPU 压力。
- 整套中只有 **02** 有可能拉高 CPU：
  - 攻击机侧：CCMP/MIC 计算、时钟搜索（`--clock-workers`）、批量候选注入（`--burst`、`--max-candidates`、`--retry-phases`）。
  - AP 侧：大量 M2/M4/受保护探测帧的 EAPOL/CCMP 处理。
  - 只有 target 接受 primer 时才会进入这一阶段；本轮未进入。
- 01/04/07/08/09 只发几帧到十几个帧，CPU 影响很小。
- 05/06 只发 2–3 帧，CPU 负载很小，但存在崩溃/重启风险（本轮未触发）。
- 测试后 AP load average：.144 约 0.11/0.22/0.17，.148 约 0.31/0.16/0.10；未见 CPU 打满。
- 若要做 CPU 压力测试，建议只在业务低峰对可接受 primer 的目标用 02，并显式限制/观测 `--clock-workers`、`--burst`、`--max-candidates`；同时采样攻击机 `top`/`mpstat` 与 AP `/proc/loadavg`。

## 日志

```text
/tmp/mtpoc-full-both-20261215-040859.log
/tmp/mtpoc-full-144-20261215-040901.log
/tmp/mtpoc-full-148-20261215-041220.log
/tmp/mtpoc-full-144-02-short-mixed-mode.log
/tmp/mtpoc-full-144-02-short-wpa2.log
/tmp/mtpoc-full-144-04-arp.log
/tmp/mtpoc-full-144-07-wpa2-24.log
/tmp/mtpoc-full-144-07-pmf-5g.log
/tmp/mtpoc-full-144-09-5g.log
/tmp/mtpoc-full-148-02-short-mixed-mode.log
/tmp/mtpoc-full-148-02-short-wpa2.log
/tmp/mtpoc-full-148-04-arp.log
/tmp/mtpoc-full-148-07-wpa2-24.log
/tmp/mtpoc-full-148-07-pmf-5g.log
/tmp/mtpoc-full-148-09-5g.log
```

测试结束：Kismet HTTP 200，6 source 正常；`.144`、`.148`、`.149` 三台 ping 正常。
