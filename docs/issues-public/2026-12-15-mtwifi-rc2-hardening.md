# mt_wifi 7.6.7.3 安全加固补丁与测试结果（RC2）

日期：2026-12-15
适用：MT7981 / mt_wifi 7.6.7.3 / ImmortalWrt 25.12
基线：chasey `25.12` @ `419ca3e139`（含 042–064）

## 补丁

本仓库附带两个本地补丁，应用于 `package/mtk/drivers/mt_wifi/patches-7673/`：

- `9001-mtwifi-sae-lifecycle-hardening.patch`（15 文件，+740/−222）
  - SAE 实例三态回收（正常 / 待回收 / 回收中），唯一销毁权
  - 定时器回调与 MLME periodic 回调只标记，进程上下文同步 shutdown
  - PMKID 在 ACCEPTED 前预计算，与 PMK/代次一起作为快照发布
  - SAE 认证代次绑定与关联/Msg4 消费
  - APCLI/repeater 回收路径统一；repeater 代次传递
  - err2/err3 初始化失败路径的空指针保护与 deinit 排空
- `9002-mtwifi-wps-eapolstart-gate.patch`
  - `WSC_DISABLE` 时 EAPOL-Start 不再把客户端标记为 WSC-capable

上游 042–064 已覆盖 RNG、PMK、EAPOL 角色、OWE、SAE 状态、RX 分片、
FT/RSN、WNM、A4、广播隔离、PMF 分类/拆除、SAE 失败通知、comeback token
等通用修复；9001/9002 只补上游仍缺的生命周期与 WPS 状态约束。

## 测试范围

三台测试 AP（以下简称 AP-A/AP-B/AP-C），RC2 固件：

```text
DISTRIB_REVISION = r0+35-3fd6146165
mt_wifi.ko 含 "SAE deinit waiting: total="
```

测试项覆盖：

- WPS IE / RSN 关联组合
- zero-PMK WPS 路径
- stale SAE 关联
- pre-auth 明文数据
- OWE 构造与 Msg4 异常帧
- 伪造 Authentication 的客户端移除
- 4-address 源校验
- PMF Action category 处理

不记录真实 SSID、信道、密钥、BSSID/MAC、内网地址。

## 基础验收（非压测）

| 项目 | 结果 |
|---|---|
| 四台设备启动、双频、多 SSID | ✅ 通过 |
| DNS / OpenClash | ✅ 通过 |
| WPA3-SAE 连续重连 | ✅ 15/15 |
| 300 秒间隔后重连 | ✅ 3/3 |
| 2.4G WPA2/WPA3 mixed | ✅ 3/3 |
| `wifi reload` / 正常重启 | ✅ 通过，STA 自动回连 |
| 内核日志 | 无 Oops/BUG/soft lockup/RCU；`SAE deinit waiting` 0 |

## 单点安全测试（非压测）

三台测试 AP 结果一致，未记录真实 SSID、信道、密钥、BSSID/MAC、内网地址：

| 测试项 | 结果 | 判定 |
|---|---|---|
| WPS IE / RSN 组合 | 无 RSN + WPS 被拒绝；带合法 RSN 的关联正常接受 | ✅ 合格 |
| zero-PMK WPS | 前置关联被拒，未进入候选阶段 | ✅ 合格（前置已阻断） |
| stale SAE | 关联被拒（status 53/1），未进入 zero-PMK | ✅ 合格 |
| pre-auth 明文 | 无 AP ARP 应答，AP ARP 表无测试条目 | ✅ 合格 |
| OWE 异常帧 | AP 未崩溃、未重启 | ✅ 合格 |
| Msg4 异常帧 | 未触发目标路径（未观察到 Msg1） | ⚠️ 待补测 |
| 伪造 Authentication | PMF 客户端由 SA Query 保护；非 PMF 客户端仍可被移除 | ⚠️ PMF 合格 / 非 PMF 协议限制 |
| 4-address | 未复现客户端移除 | ✅ 合格 |
| PMF Action category | AP 日志显示 `NOT_ROBUST_UNICAST_FRAME` 丢弃；0x85 的 1/3 命中与周期性背景帧重合 | ✅ 合格（背景帧误报） |

补充说明：

- 非 PMF 的 WPA2 客户端无法用管理帧加密保护，伪造 Authentication 移除属于
  802.11 固有限制；需要防护时应使用 PMF required。
- Msg4 项需要先触发真实 Msg1 后再注入异常帧；当前结果不能判定为已覆盖。
- PMF Action 项需要结合 AP 侧日志/抓包排除背景帧，单次空口命中不足以判定绕过。

## 构建与运行

- 内核：6.12.118
- 四台设备均运行 `r0+35-3fd6146165`，测试窗口内无 Oops/BUG/soft lockup/RCU。
- 观察指标：内存、load、timer 告警、`SAE deinit waiting`、认证失败循环。

## 备注

本目录只发布脱敏后的补丁与测试结论；设备拓扑、真实参数、故障现场和后续
测试计划不在公开仓库中。
