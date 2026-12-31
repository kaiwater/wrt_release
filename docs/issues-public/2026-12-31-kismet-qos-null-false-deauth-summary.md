# Kismet DEAUTHFLOODSUMMARY 假阳性：QoS Null 数据帧被 duplicate fast-path 当作 Deauth 聚合

> 日期：2026-12-31
> 状态：根因已定位；离线 hotfix 已完成 HF01–HF04（Normal 153/153；ASan/UBSan 129/129，**PASS WITH DOCUMENTED EXCLUSIONS**，**LeakSanitizer NOT VERIFIED**）；离线 RC tag `deauth-type-guard-hf04-rc1`；**Path H 独立 observation-OFF 生产 hotfix 已部署（2026-12-31 20:51 CST），24h canary 进行中，尚未最终验收**
> 补丁：`patches/2026-12-31-kismet-deauth-management-type-guard.patch`
> 影响组件：Kismet Wi-Fi deauth event aggregator V1（`phy_80211.cc` duplicate fast-path）
> 受影响构建示例：本地 Kismet 二进制 SHA256 `dfd8cfc7b0e72d2e18dbd925043007be9428b8597c9e23450ea42ee1a6d8cf13`（Kismet 2026.10.R1 基线 + deauth event aggregator V1）

## 1. 现象

某客户端（正常联网的笔记本电脑，非测试流量）与一个正常 AP 之间持续、周期性地产生 `DEAUTHFLOODSUMMARY` 告警，数量可达每小时数十到上百条；告警内容高度重复，典型字段为：

```text
[Deauth event summary] BSSID <AP-BSSID> SSID "<SSID>" (channel 36);
raw 13, unique 0, duplicate 13, retry 0;
protected 0, unprotected 0; reason unknown; seq unknown;
dest 0 clients; from BSSID 0, from other 0, broadcast 0;
semantic_basis duplicate_fallback; observed reason unknown;
observed seq unknown; observed dest <AP-BSSID>;
duration 972 ms; peak 1s 11; sources <remote-source-...>
```

特征：

- 全部为 `unique=0`、`duplicate=raw`、`semantic_basis=duplicate_fallback`；
- `protected 0, unprotected 0`、`reason unknown`、`seq unknown`；
- 告警方向始终是 **客户端 → AP BSSID**；
- 没有对应的 `DEAUTHFLOOD` 强告警；
- 同一客户端在正常工作时持续触发，停止/切换 AP 后告警随之消失；
- 部署多张重叠信道的 5GHz 远程采集卡时，告警数量明显放大。

这容易被误判为低级别 Deauth/Jammer 攻击，但也暴露出 Kismet 聚合器本身的分类错误。

## 2. 根因

### 2.1 802.11 子类型号码碰撞

`packet_ieee80211.h` 中 management 与 data 子类型使用独立枚举，但数值相同：

```c
packet_sub_disassociation = 10,   /* management */
packet_sub_deauthentication = 12, /* management */

packet_sub_data_qos_cf_poll_nod = 10, /* data */
packet_sub_data_qos_null = 12,        /* data */
```

因此只比较 `dot11info->subtype`，不比较 `dot11info->type`，会把 data subtype 12（QoS Null，帧控制首字节 `0xC8`）与 management subtype 12（Deauthentication，帧控制首字节 `0xC0`）混淆；data subtype 10 同理。

### 2.2 duplicate fast-path 缺少 `packet_management` 类型检查

`phy_80211.cc:2405-2412` 的 duplicate 快速路径：

```cpp
// Feed duplicates to the deauth event aggregator before the duplicate fast
// path returns; the unique path is fed from the DEAUTHFLOOD block below.
if ((dot11info->subtype == packet_sub_deauthentication ||
            dot11info->subtype == packet_sub_disassociation) &&
        dot11info->bssid_mac != Globalreg::globalreg->empty_mac &&
        !(dot11info->bssid_mac.bitwise_and(Globalreg::globalreg->multicast_mac))) {
    d11phy->deauth_event_feed(in_pack, dot11info, false);
}
```

正常 unique 路径位于 `if (dot11info->type == packet_management)` 管理帧块（`phy_80211.cc:2438`）内，并在 `phy_80211.cc:2774` 的 DEAUTHFLOOD 分支再次检查 subtype 后于 `2861` 调用 `deauth_event_feed(..., true)`；因此：

- 正常 QoS Null 数据帧不会进入 unique deauth 聚合；
- 但被 Kismet native dedup 标记为 duplicate 的 QoS Null 数据帧会走 duplicate fast-path，误入 `deauth_event_feed(..., false)`；
- 结果事件 `unique=0`、`duplicate=raw`，达到 `raw >= 10` 后被 `deauth_event_summary()` 提升为 `DEAUTHFLOODSUMMARY`（LOW）。

### 2.3 为什么 reason/seq 是 unknown

`deauth_event_feed()` 内部解析自定义 802.11 header 时只接受 management Deauth/Disassoc 的帧控制字节：

```cpp
if (hdr + 26 <= len && (base[hdr] == 0xc0 || base[hdr] == 0xa0))
    ok = true;
```

QoS Null 的帧控制首字节是 `0xC8`，不满足该条件，因此 `reason_ok=false`、`seq_ok=false`；但 `dot11info` 中的地址字段仍有效，于是出现 `observed dest=<AP-BSSID>`、`reason unknown`、`seq unknown` 的组合。

### 2.4 为什么不是真正的 Deauth 攻击

- 真正 Deauth 帧（management `0xC0` / Disassoc `0xA0`）在同一个 AP/客户端窗口内没有被 Kismet DB `packets` 记录到；反而在对应告警前后窗口内存在大量 `0xC8`、ToDS=1、`addr1=AP BSSID`、`addr2=client`、`addr3=AP BSSID` 的 QoS Null 数据帧（QoS Control 字段 `06 00`，不是 Reason Code）。
- 真正 Deauth 事件（例如另一 SSID 上 AP→STA 的 management 帧）会呈现 `unique>0`、`protected/unprotected` 和可解析 `reason`（如 reason 7）、`seq`，与本类 `duplicate_fallback` 告警明显不同。
- 多张远程采集卡在同一 5GHz 信道重叠捕获同一批 QoS Null 帧，duplicate 数量被放大到 `raw >= 10` 阈值以上；因此告警量取决于采集卡重叠程度和客户端空闲保活流量，而不是空口 Deauth 攻击强度。
- 该告警不会升级为 `DEAUTHFLOOD`：duplicate fast-path 不增加 `bssid_dot11->client_disconnects`/deauth 语义计数，且 unique 路径未受影响。

结论：这是 **Kismet 事件聚合器的类型判断缺陷导致的假阳性/遥测污染**，不是 WiFi jammer/Deauth 攻击证据，也不能用来判断 PMF 是否被绕过。

## 3. 影响

- 产生大量 LOW 级别 `DEAUTHFLOODSUMMARY` 告警，误导值班人员判断；
- 可能向 deauth JSONL 写入 `semantic_basis=duplicate_fallback` 的虚假事件（QoS Null 数据帧不是 Deauth）；
- 多源采集/信道重叠环境会放大告警数量；
- 不影响真实 DeauthFLOOD 判定与既有唯一帧语义计数（但需修复后回归确认）；
- 属于 telemetry correctness / false-positive 缺陷，不是安全漏洞。

## 4. 建议修复

最小修复是让 duplicate fast-path 与 unique 路径使用相同的帧类型前置条件：

```cpp
if (dot11info->type == packet_management &&
        (dot11info->subtype == packet_sub_deauthentication ||
         dot11info->subtype == packet_sub_disassociation) &&
        dot11info->bssid_mac != Globalreg::globalreg->empty_mac &&
        !(dot11info->bssid_mac.bitwise_and(Globalreg::globalreg->multicast_mac))) {
    d11phy->deauth_event_feed(in_pack, dot11info, false);
}
```

建议同时在 `deauth_event_feed()` 入口增加防御性检查：

```cpp
if (in_pack == nullptr || dot11info == nullptr ||
        dot11info->type != packet_management)
    return;
```

不要修改 `DEAUTHFLOODSUMMARY` 的 `raw >= 10` 阈值、Severity、JSONL Schema 或 deauth 检测逻辑；先修复误分类入口，再按回归结果评估是否需要对 duplicate_fallback 展示层/告警配置做进一步降噪。

## 5. 回归测试建议

1. **QoS Null duplicate 负向用例**：构造 client→AP 的 QoS Null（FC `0xC8`，ToDS=1，addr1=AP BSSID，addr2=client，addr3=AP BSSID，QoS Control 字段）重复帧/双源回放，使 Kismet 产生 native duplicate；验证修复后不产生 `DEAUTHFLOODSUMMARY`，也不产生 deauth JSONL 事件。
2. **QoS CF-Poll no-data（data subtype 10）负向用例**：覆盖同类子类型碰撞。
3. **真实 Deauth 正向用例**：保留 management Deauth/Disassoc（AP→STA 和 STA→AP、protected/unprotected、Retry、乱序）的现有 `test/dot11_deauth/run.sh` 场景全部通过。
4. 验证 `DEAUTHFLOOD` 触发阈值与 `DEAUTHFLOODSUMMARY` 的 unique 语义计数不受修复影响。
5. 多源重复捕获场景下对比修复前后同 QoS Null 流量：告警数应降为 0，真实 Deauth 事件仍正常。

## 6. 证据摘要（已脱敏）

- 告警记录：同一 AP 上 60+ 条连续 `DEAUTHFLOODSUMMARY`，全部 `unique=0 / duplicate=raw / duplicate_fallback`；未出现对应 `DEAUTHFLOOD`。
- 原始包：告警对应窗口 `packets` 表中只有 `0xC8` QoS Null 数据帧（ToDS=1，client→AP）和正常数据/管理流量，找不到 `0xC0` Deauth 或 `0xA0` Disassoc；QoS Control 字段为 `0x0006`，被误当 Deauth 聚合。
- 对照真实事件：其他 SSID 的 management `0xC0` Deauth（AP→STA，unprotected reason 7/2）呈 `unique>0` 且 `seq/reason` 可解析，与上述 duplicate_fallback 完全不同。

## 7. 修复验证记录（2026-12-31）

| 阶段 | 状态 |
|---|---|
| 误分类根因 | 已定位 |
| HF01 修复前复现（旧二进制） | 已完成 |
| HF02 C++ type guard | 已完成（独立分支，未合入生产） |
| HF03 定向正负回归 + 现有 deauth 全套 | 已通过 |
| HF04-A Disassoc 正向 / 混合 QoS Null+Deauth 补强 + 全套 deauth | 已通过（30/30） |
| HF04-B 更广 Kismet 回归（Normal build） | 已通过（153/153） |
| HF04-C ASan / UBSan 新构建与回归 | 已通过（129/129；PASS WITH DOCUMENTED EXCLUSIONS；LSan 未验证） |
| 生产部署 | 未批准 / 未部署 |
| 历史 SQLite/JSONL/日报原始证据 | 不自动删除或改写 |

### 7.1 HF01 旧二进制复现

使用受影响旧二进制（SHA256 `dfd8cfc7b0e72d2e18dbd925043007be9428b8597c9e23450ea42ee1a6d8cf13`）离线回放脱敏测试 PCAP：

- 12 个相同 QoS Null 数据帧（FC `0xC8`，subtype 12，ToDS=1，client→AP）：旧二进制产生 `DEAUTHFLOODSUMMARY`，`raw=11, unique=0, duplicate=11, semantic_basis=duplicate_fallback, reason/seq unknown`，并向 deauth JSONL 写入 `start`/`summary`（`duplicate_fallback`）。
- 12 个相同 data subtype 10 数据帧：旧二进制产生同类错误 `DEAUTHFLOODSUMMARY`。
- 12 个不同 sequence 的 QoS Null 帧：不触发告警（unique 路径原本有 management type 保护）。
- 正对照：12 个真实 management Deauth（AP→STA，unprotected reason 7）：产生 `DEAUTHFLOOD` + `DEAUTHFLOODSUMMARY`，`raw=12, unique=12, duplicate=0, semantic_basis=unique`，JSONL 正常。
- 以上复现均离线执行，不触碰生产采集链路。

### 7.2 HF02 最小补丁

分支 `fix/deauth-duplicate-frame-type-guard`（基于 `62e991e`，生产代码提交 `5562987`，测试补强提交 `b9a7676`），共改动 4 个文件：

- `phy_80211.cc`：
  - duplicate fast-path 增加 `dot11info->type == packet_management` 前置条件；
  - `deauth_event_feed()` 入口增加防御性 `type == packet_management` 且 subtype 为 Deauth/Disassoc 检查。
- `test/dot11_deauth/deauth_pcaps.py`：新增负向 `qos_null_duplicate`、`qos_null_unique`、`qos_cf_poll_nod_duplicate`，正向 `disassoc_flood`、`disassoc_identical`，以及混合 `qos_deauth_mixed` 场景。
- `test/dot11_deauth/run.sh`：新增场景断言及 deauth JSONL 校验（负向场景不得新增 JSONL；正向/混合场景验证 raw/unique/duplicate/reason 计数不被数据帧污染）。
- `test/dot11_deauth/README.md`：补充场景说明。

完整 diff（含测试补强）见 `patches/2026-12-31-kismet-deauth-management-type-guard.patch`。未修改告警阈值、Severity、JSONL Schema、索引/统计规则或 BARFLOOD/BA Session Stall 开关。

### 7.3 HF03 回归结果

- 新二进制（`62e991e` + `5562987`，C++ 代码与最终 `b9a7676` 相同）SHA256：`bc5d50baa1e335b0e42caea6bb4f2e82126011a158948234a4c64893d36c7c00`。
- 旧二进制对 `qos_null_duplicate` / `qos_cf_poll_nod_duplicate` 失败（误告警 + JSONL 污染）；新二进制与 `qos_null_unique` 均通过（0 告警、0 新增 JSONL）。
- 定向正负回归与扩展现有 `test/dot11_deauth/run.sh` 全套 **30/30** 场景通过，包括 `deauth_flood`、`retry_flood`、`retry_identical`、`seq_wrap`、protected/SAE/MFP downgrade/STA/req、multi、foreign/zero/broadcast 等；真实 Deauth/Disassoc 聚合与 JSONL 语义计数保持一致。
- 新增 HF04-A 证据：
  - `disassoc_flood`（management Disassoc AP→STA，unique seq）：`raw=12 unique=12 duplicate=0 reason=8 semantic=unique`，`DEAUTHFLOOD` + `DEAUTHFLOODSUMMARY` 正常；
  - `disassoc_identical`（management Disassoc duplicate）：`raw=12 unique=1 duplicate=11 reason=8 semantic=mixed`，`DEAUTHFLOODSUMMARY` 正常；
  - `qos_deauth_mixed`（同 BSSID 12 个 native-duplicate QoS Null + 12 个真实 management Deauth）：修复后 JSONL `raw=12 unique=12 duplicate=0 reason=7 semantic=unique`，`observed_dests` 仅含真实 STA；旧二进制为 `raw=23 unique=12 duplicate=11 semantic=mixed` 且 `observed_dests` 混入 AP BSSID，证明数据帧污染被消除。
### 7.4 HF04-B/C 最终回归与离线候选

分支 `fix/deauth-duplicate-frame-type-guard` 最终提交 `b9a7676`（C++ 代码仍为 `5562987`，后续仅测试补强）；annotated tag：`deauth-type-guard-hf04-rc1`。

- Normal build SHA256：`bc5d50baa1e335b0e42caea6bb4f2e82126011a158948234a4c64893d36c7c00`
- ASan/UBSan build SHA256：`40f048563df03561d9e9d4fd81702c886e7b84f7ac7b1ba6d05b6ea0c180902e`
- Normal 回归（全部 rc=0，153/153）：
  - `test/dot11_deauth/run.sh` 30/30
  - `test/dot11_protocol_anomaly/run.sh` 30/30
  - `test/dot11_bsscolor/run.sh` 9/9
  - `test/dot11_csa/run.sh` 24/24
  - `test/dot11_ba_observation/run.sh` 35/35
  - `final_acceptance.sh` 7/7、`rc2_acceptance.sh` 15/15
  - `clock_jump.sh`、`slow_io_aggregate.sh`、`shutdown_timeout.sh` 各 1/1
- ASan/UBSan 回归（全部 rc=0，129/129；**PASS WITH DOCUMENTED EXCLUSIONS；LSan NOT VERIFIED**；运行期未产生非空 ASan/UBSan 报告文件）：
  - deauth 30/30、protocol anomaly 30/30、BSS Color 9/9
  - BA observation 35/35、final 7/7、rc2 15/15
  - clock_jump、slow_io_aggregate、shutdown_timeout 各 1/1
- Sanitizer 构建/运行说明：沿用既有 `-fsanitize=address,undefined -fno-omit-frame-pointer -O1` 与仅对 `trackedelement.cc` 关闭 UBSan vptr 检查的既有源码级例外；运行时 `ASAN_OPTIONS=use_sigaltstack=0:detect_leaks=0`（`use_sigaltstack=0` 为既有运行期例外；`detect_leaks=0` 表示 LeakSanitizer 未执行有效泄漏检测 → **LSan NOT VERIFIED**；TSan 未执行）。本轮无新增 ASan/UBSan 运行期错误，也没有将 LSan 未执行解释为内存泄漏验收通过。
- 生产不变量：生产 `/usr/bin/kismet` SHA256 仍为 `dfd8cfc7b0e72d2e18dbd925043007be9428b8597c9e23450ea42ee1a6d8cf13`，未重启/替换；未合入 Gate B 候选；DR03 展示层与 DR-SEM-01 未改动。
- 局限：仅完成离线验收，尚未生产 canary/部署；本记录证明该批 QoS Null 告警为假阳性，不排除环境中其他时间点存在真实 Deauth 帧。
