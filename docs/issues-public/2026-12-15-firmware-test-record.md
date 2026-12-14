# 固件测试记录

本仓库构建的固件按“构建检查 → 刷机验收 → 无线/代理/DNS → 长稳”分级记录。
本文只保留型号、版本、测试项和结论，不记录现场拓扑、真实 SSID/信道/密钥、
BSSID/MAC、内网地址和具体故障现场。

## 测试分级

| 级别 | 内容 |
|---|---|
| 构建 | 源码/内核/commit、manifest 包清单、镜像 sha256 |
| 刷机 | 启动、版本、内核、配置保留、回滚可用 |
| 基础 | 有线/WAN、DNS、时间、overlay、LuCI |
| 无线 | 2.4G/5G radio、SSID 数量、加密模式、客户端接入/重连 |
| 代理 | PassWall / OpenClash / sing-box / xray 主链路 |
| 长稳 | 多客户端、GTK rekey、reload/重启、内存/RCU/soft lockup |

## 近期记录

| 日期 | 构建/型号 | 主要测试 | 结果 |
|---|---|---|---|
| 2026-12-15 | mt_wifi RC2：RAX3000M 256M/128M、RAX3000Me 256M、WR30U | 启动、双频/多 SSID、DNS、OpenClash、WPA3-SAE 首连/重连、PMKSA、reload、重启、公开 PoC 套件 | ✅ 通过；Msg4 项待补测，非 PMF 客户端移除属协议限制 |
| 2026-12-13 | RAX3000M 256M/128M、RAX3000Me 256M、WR30U（R3） | WPA3-SAE、2.4G mixed、GTK rekey（4 小时）、DNS/OpenClash、DAT 校验、重启 | ✅ 通过 |
| 2026-12-12 | Xiaomi AX6000 NSS-EDMA | 合并 UBI 布局、刷机、NSS Offload/QoS、3 radio、PassWall、WAN/DNS | ✅ 通过；早期 `034310` 布局错误已作废 |
| 2026-12-11 | LibWrt：AP8220 1G/2G、AX6600、AX3600 | 5 台刷机、版本/内核、基础工具、PassWall/OpenClash、DNS、无线、geo 文件哈希 | ✅ 通过；AP8220 2G 单元未升级 |
| 2026-12-10 | LibWrt：AP8220 1G/2G、AX6600、AX3600 | 全量刷机、SmartDNS 移除、board.json 重建、PassWall/OpenClash、DNS/无线 | ✅ 通过 |
| 2026-12-10 | Tenda BE12 Pro | 刷机、配置保留、无线 DAT 校验、15 个接口、5G 160 MHz、DNS、PassWall | ✅ 通过 |
| 2026-12-06/02 | AP8220 1G/2G、AX6600、AX3600、BE12 Pro | 重建后全量刷机、版本/内核、代理/DNS、无线、board.json | ✅ 通过 |

## mt_wifi RC2 安全测试

详细补丁与测试说明见
[2026-12-15-mtwifi-rc2-hardening.md](2026-12-15-mtwifi-rc2-hardening.md)。

| 测试项 | 判定 |
|---|---|
| WPS IE / RSN 关联组合 | ✅ 合格 |
| zero-PMK WPS | ✅ 合格（前置已阻断） |
| stale SAE | ✅ 合格 |
| pre-auth 明文 | ✅ 合格 |
| OWE 异常帧 | ✅ 合格 |
| Msg4 异常帧 | ⚠️ 待补测 |
| 伪造 Authentication | ⚠️ PMF 合格；非 PMF 为协议限制 |
| 4-address 移除 | ✅ 合格 |
| PMF Action category | ✅ 合格（背景帧已排除） |

## Flood / CPU 压测（2026-12-15）

对 4 台 MT7981 AP 的 2.4G 目标做有界注入压测，使用 5 张 monitor 网卡：

| 项目 | 结果 |
|---|---|
| 单网卡基线 | 100/500/1000 fps × 4 模式 × 12 次，均完成约 28,672 帧，无重启/crash |
| 3/5 网卡并发 | 单台最高完整计数 114,688 帧；无 AP 掉线/重启；超时多由慢卡/竞争导致 |
| CPU | 2 核可被打到 100%，load1 峰值约 4.5–7.0，余量小 |
| 内核日志 | Action 并发出现 PMF `NOT_ROBUST_UNICAST_FRAME` 丢弃日志；无 panic/OOM/soft lockup/watchdog/call trace |

结论：有界并发未导致 AP 崩溃/重启，但不能据此证明持续 flood 下的 CPU 安全。下一轮应使用固定 pacing、逐秒发送计数和业务客户端延迟，做更长稳态验证；Action 帧丢弃日志量也需要在长时压测中观察。

## 长稳与回归

- `.148` 级别的主 AP 曾连续运行 4 小时以上，多客户端多轮 GTK rekey 正常。
- RC2 四台设备测试窗口内 uptime 连续，无 Oops/BUG/soft lockup/RCU。
- 每轮发布前保留上一版 sysupgrade 作为回滚镜像。

## 未覆盖/待补

- Msg4 异常帧：需先触发真实 Msg1 后再注入异常帧。
- 非 PMF WPA2 客户端的伪造 Authentication 移除：属于 802.11 固有限制，
  需要 PMF required 才能防护。
- PMF Action category：单次空口命中不足以判定，需 AP 侧日志/抓包排除背景帧。
- STA 跨 radio 配置切换后的首次连接：曾出现一次配置生效问题，重启后恢复，
  仍作为低优先级观察项。

## 记录位置

- `changelogs/`：每次构建的上游、变更、构建 ID、sha256 和刷机验收。
- `docs/issues-public/`：可公开的专项测试与补丁说明。
- Release 资产：sysupgrade、manifest、version.buildinfo、sha256sums。
