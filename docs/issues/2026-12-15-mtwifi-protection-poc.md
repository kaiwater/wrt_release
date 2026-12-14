# 2026-12-15 mt_wifi 防护短测试（PoC）

> 范围：仅测试自有 AP `192.168.2.149`（WR30U，RC2）。未触碰 `192.168.2.148`。
> 方式：使用 `https://git.sr.ht/~paravoid/mtpoc` 的 `01/03/04/07/08/09`；`02` 仅 dry-run；**未运行 05/06 崩溃脚本**。
> 测试期间临时停 Kismet，完成后已恢复。

## 环境与网卡

- 注入：`kismon1`（MT76x2U，monitor），ch4 / ch149
- 客户端：`wlx90de80cb91b5`（MT76x2U，managed）
- 目标：
  - `btree2` `D2:C7:5B:4E:2C:BE` ch4（WPA2/WPA3 mixed，hidden）
  - `Xiaomi_A4_5G` `5A:B8:BD:6A:E4:E9` ch149（WPA3 SAE）
- Kismet 在测试窗口（约 2 分钟）停止，结束后 `restore-kismet` 恢复；测试后 HTTP 200，6 个 source 正常。
- 第一次尝试用 `wlx1ca770b814c9` 注入，但该网卡上有 `airodump-ng` screen 占用，结果无效，已丢弃；以下为第二次 `kismon1` 有效结果。

## 结果

| 用例 | 目标 | 结果 |
|---|---|---|
| 01 WPS IE assoc | btree2 | A(RSN) status 0；B(RSN+WPS) status 0；C(no RSN+WPS) status 10；D(no RSN) status 10。B 是带合法 RSN 的 WPA2 关联，A 也正常接受；**C 被拒，未见明确 bypass**。脚本因 B 被接收打印 “affected pattern”，但需结合 A/C 解读。 |
| 01 WPS IE assoc | Xiaomi_A4_5G | A/B status 43；C/D status 1；**未复现**。 |
| 04 preauth plaintext | btree2 | 认证 status 0；WPA2-PSK 关联 status 0；发送 3 个明文 ARP；tcpdump 只看到 3 个 ARP 请求，**未看到 AP 的 ARP 应答**；AP 侧 `/proc/net/arp` 也没有 `00:11:22:33:44:54` 条目。**未复现**。 |
| 07 auth client removal | btree2 | 非 PMF WPA2-PSK 客户端：1 个伪造 Authentication 后 AP 向 victim 发 Deauth reason 6（无 PMF 保护，符合预期）。**PMF 客户端（ieee80211w=2）不复现**：AP 改发 Protected Action / SA Query，victim 保持连接。 |
| 08 4-address removal | btree2 | sender WPS 关联 status 0；发送 1 个 4-address 帧；**未看到 AP 向 victim 发 deauth**，未复现。 |
| 02 zero-PMK WPS | btree2 | **仅 dry-run**，未实际发送。 |
| 03 stale SAE zero-PMK | Xiaomi_A4_5G | **未复现**：旧 MAC/USB 新 MAC 的关联分别被 status 53/1 拒绝，未进入 zero-PMK handshake（首轮 SAE 失败是密码末尾点问题，修正后已复测）。 |
| 09 PMF category bit | Xiaomi_A4_5G | **未复现**：AP 日志 `PMF_PerformRxFrameAction: NOT_ROBUST_UNICAST_FRAME` 连续丢弃 0x05/0x85 测试帧；脚本 1/3 轮的 “reply” 与 baseline 3 秒内 1 个 Protected Action 一致，判断为背景帧误报。 |
| 05/06 | — | **未运行**（崩溃脚本）。 |

每次测试后 AP `192.168.2.149` ping 正常；未重启 AP。Kismet 已恢复。

## 补充轮：PMF 客户端与 Xiaomi SAE

### btree2 PMF-required 客户端

- wpa 配置：`key_mgmt=WPA-PSK WPA-PSK-SHA256`、`ieee80211w=2`、`bssid=D2:C7:5B:4E:2C:BE`；连接成功（`wpa_state=COMPLETED`，`key_mgmt=WPA2-PSK`）。
- **07（alg 1）**：AP 没有立刻 Deauth，而是向 victim 发多条 **Protected Action** 帧（SA Query 行为）和 Shared Key challenge；victim 保持 `COMPLETED`。PMF 客户端未复现 07。
- **09（PMF category bit）**：category 0x05 / 0x85 均无 reply；未复现（可能邻居报告未开启/该 BSS 未受影响）。

### Xiaomi_A4_5G SAE

- 失败原因确认是**密码少了末尾点**。使用 `99889988z998wwwXM3600.` 后：
  - `sae_pwe=0`：连接成功
  - `sae_pwe=1`：连接成功
- 换成新客户端 MAC `90:de:80:cb:91:b6` 后：
  - **09（PMF category bit）判为未复现**：脚本在 round 1 的 0x85 后看到 1 个 Protected Action，但 AP 日志在同一秒起对 0x05/0x85 均打印 `NOT_ROBUST_UNICAST_FRAME` 并丢弃；且测试前 baseline 3 秒内本就有 1 个 Protected Action。该 1/3 为背景帧误报，不是 category 0x85 被响应。
  - **07（alg 1）**：AP 发出 Protected Action（SA Query 行为）+ Shared Key challenge，没有立刻 Deauth；victim 保持 `COMPLETED`。PMF 客户端未复现 07。
- **03（stale SAE zero-PMK）未复现**：
  - 旧客户端 MAC：association status 53 AID 2（被拒）
  - 新客户端 MAC：association status 1 AID 0（被拒）
  - 均未进入 zero-PMK handshake。
- 旧 MAC 断开后立即重连曾被 `ASSOC-REJECT status 1` 拒绝；换新 MAC 后可正常 SAE 连接。

## 日志

```text
/tmp/mtpoc-brief-dryrun-20261215-021513.log
/tmp/mtpoc-brief-live-20261215-021900.log   # 第一次，wlx1ca 被 airodump 占用，无效
/tmp/mtpoc-brief-live-20261215-022402.log   # 第二轮，01/04/07/08 有效结果
/tmp/mtpoc-brief-live-20261215-023123.log   # 第三轮，btree2 PMF + Xiaomi SAE PWE 0/1
/tmp/mtpoc-brief-live-20261215-023448.log   # 第四轮，Xiaomi 03/09/07（新 MAC）
/tmp/mtpoc-brief-04-arp.log
/tmp/mtpoc-brief-07-pmf-btree2.log
/tmp/mtpoc-brief-07-pmf-xiaomi.log
/tmp/wpa-wlx90de80cb91b5.log
```

## TODO

- [ ] 以后基于这些 Kismet 采集扩展 **mt_wifi 攻击指纹识别**：
  - WPS IE 关联绕过（RSN/WPS 组合）
  - 伪造 Authentication 触发客户端移除
  - 4-address 数据帧客户端移除
  - PMF category bit 绕过
  - stale SAE zero-PMK / 02 zero-PMK WPS 路径
- [x] 09 已结合 AP 日志判断为背景帧误报，未复现。
- [x] 03 未复现；04 已查 AP `/proc/net/arp`，无条目，未复现。
- [ ] 02 zero-PMK WPS 仅 dry-run，可在维护窗口补一次短跑。
- [ ] 05/06 崩溃脚本未运行，需在专用测试 AP 上做一次受控验证。
- [ ] 非 PMF WPA2 客户端的伪造 Authentication 移除属于无 PMF 的固有限制；如需防护应评估将 SSID 改为 PMF required。
