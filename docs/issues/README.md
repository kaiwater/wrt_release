# 附录 B · 调查 case 索引

> 归属：`docs/handoff-2026-12-02-milestone-v1.md`

一个 case 一个文件、一个会话。这里只放**单点问题**的排查记录；
形成长期结论后再抽到 `docs/<topic>.md`，case 文件保留过程并链接过去。

命名：`YYYY-MM-DD-<slug>.md`

## Case 生命周期

```text
1. 登记   现象、影响设备、固件/内核/hostapd/mt76 版本、已知条件
2. 证据   日志、抓包、配置快照；事实和推测分开写
3. 假设   H1…Hn，每条写清怎么证伪
4. 实验   一次只改一个变量；记录改前配置
5. 结论   先写结论；没有结论也要写“排除了什么”
6. 恢复   设备配置恢复到实验前，并验证运行态
7. 交接   需要改配置/包/补丁的，把最小改动交给构建角色
```

脱敏：MAC/SSID/私网地址用占位符，真实值只放 `sensitive/`。

## 模板

```markdown
# [组件] 一句话现象

> 状态：调查中 / 已定位 / 已修复 / 待上游
> 设备：型号（SoC / 无线芯片）
> 版本：固件 / 内核 / hostapd / 驱动

## 现象
（可复现的最小描述）

## 环境
| 项 | 值 |

## 证据
（日志片段、命令输出；标注时间）

## 假设
- H1 …（怎么证伪）
- H2 …

## 实验与结果
| 变量 | 改前 | 改后 | 结果 |

## 结论
（确认的事实、排除的可能、剩余未知）

## 恢复
（实验后设备状态，如何确认已恢复）

## 交接
（需要构建角色做的最小改动，或上游 issue/commit）
```

## 当前 case

| Case | 状态 | 长期文档 |
|---|---|---|
| `2026-11-19-mt7996e-2g-auto-add-iface.md` | 待提交讨论 | — |
| `2026-12-03-dnsmasq-serversfile-ujail.md` | 已修复（3 台） | — |
| `2026-12-03-ap8220-intermittent-offline.md` | 观察中（已更换电源适配器） | — |
| `2026-12-06-ap8220-pstore-watchdog-capture.md` | 已放弃（ramoops 不跨 DDR 重训） | — |
| `2026-12-06-ap8220-p3-selfheal.md` | 已上线（cron 自愈） | — |
| `2026-12-07-rax3000m-bssid-clone-storm.md` | 已定位/已恢复；Graylog 报告待补 | — |
| `2026-12-07-mtwifi-wireless-page-cache.md` | 已定位/已修复 | — |
| BSS color CCA 卡死 | 已缓解，跟踪上游 | `../bss-color-cca-stuck.md` |
| XR1710G DFS 160MHz + 后台雷达 | 已缩小到 160MHz 宽度 | `../xr1710g-dfs-160mhz-investigation.md` |
| WiFi 上行塌陷 | 已记录 | `../../changelogs/2026-11-18_0155_wifi-uplink-collapse.md` |
