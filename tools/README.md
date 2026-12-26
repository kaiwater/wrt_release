# tools 索引

这个目录放的是运维/巡检/发布辅助工具。几个项目名字相近，但运行位置和
职责不同；先看这张表，避免把巡检、采集、发布检查混在一起。

| 路径 | 运行位置 | 作用 | 数据/调度 | 不属于 |
|---|---|---|---|---|
| `ap-patrol/` | OpenWrt AP `.150`（`.151` 也有冗余） | 轮询全部 AP 的公开 `getDbm`，校验字段/5G | 5min 写 tmpfs，6h 追加 eMMC 日文件 `*_YYYYMMDD.tsv` | 不采集 mt_wifi 驱动、不做 dashboard UI |
| `patrol-report/` | `.150` eMMC | 读取 ap-patrol / sta-patrol / lease-audit 原始 TSV，生成 Markdown 日报 | 每天 07:10 生成昨天；输出 `/mnt/emmc/patrol-reports/` | 只读聚合，不采集、不落原始数据 |
| `/root/restart-flush`（外部共享） | `.150/.151` | 正常重启/关机前 flush 各项目 tmpfs（含 ap-patrol） | K02 hook | 不归 ap-patrol 维护，只依赖 |
| `/root/sta-patrol`（外部项目） | `.150` + `.151` | SSH 只读巡检部署/服务/DHCP/DNS/seen/kick；脚本与数据在 `/root/sta-patrol`、`/mnt/emmc/sta-patrol` | 10min tmpfs，6h eMMC；P2 错开 5/10 分钟 | 与 ap-patrol 独立，不共享脚本/锁/数据 |
| `mtwifi-airquality/` | mt_wifi AP `.144/.146/.148/.149` | 5s 采样 `iwpriv stat` → `/tmp/mtwifi_airquality.dat`；提供 `getDbm_mtwifi.sh`、恢复包、升级后检查 | 5s 采样；S99 自启 | 不是长期巡检，不轮询其他 AP |
| `getDbm-qca.sh` | QCA/mt76 AP | 部署为 `/root/getDbm.sh`，输出 `frequency/noise/noise_scope/noise_bg/sta_count`；由 `luci-app-commands` 的公开 `command` 节点（如 `cfg0a9944`）触发 | 由 HTTP 请求触发 | 不调度、不落盘 |
| `upstream-check.sh` | 开发机 | 严格按 `runtime-commits.txt` 中实际生效的 repo/branch/commit 分组对比上游新增提交 | 手动 / 每日巡检 | 不在 AP 上运行；不修改仓库 |
| `runtime-commits.sh` | 开发机 | SSH 只读采集设备 runtime，增量更新 `runtime-commits.txt`（保留旧记录与 ignore） | 手动 / 刷机后 | 不构建、不刷机 |
| `update-branch.sh` | 开发机 | 将 mod fork 分支无冲突追平 chasey 上游；冲突/失败即停止 | 每日同步 / 手动 | 不 force、不改本地工作树 |
| `watch-nss-edma.sh` | 开发机 / GHA | 对比 `kuncy7/openwrt-nss-edma` pin 与 HEAD；`OPEN_ISSUE=1` 时创建/更新 issue | 每日 GHA；也可手动 | 不构建固件 |
| `smb-discovery-check.sh` | OpenWrt AP（只读） | 检查 ksmbd 的 WSD/LLMNR 名字发现 | 手动运行 | 与 WiFi 巡检无关 |
| `check-sensitive.sh` | 开发机 | 提交前扫描私网地址 / MAC / UUID / 本机路径 / 私钥，以及 `sensitive/deny-models.txt` 里的型号 | `git commit` 前（pre-commit） | 不扫描 `sensitive/` |
| `release-baseline.tsv` | 仓库 | 记录 release 使用的 chasey commit | 数据文件 | 不是运行脚本 |
| `qingping-cgs1/` | 容器/主机 | Qingping CGS1 相关运行文件 | 手动/容器 | 与 AP 巡检无关 |

## 容易交叉的地方

- **ap-patrol vs dashboard**：  
  `ap-patrol` 是 AP 本地 eMMC 日志；`OpenWrt Radio Noise Dashboard` 是
  dashboard 主机上的 1 分钟采集 + SQLite + UI。两者都读 `getDbm`，
  但一个偏“设备本地留存”，一个偏“中心化历史/展示”。

- **ap-patrol vs mtwifi-airquality**：  
  `mtwifi-airquality` 是 mt_wifi 的**数据源**（dat + getDbm 脚本）；
  `ap-patrol` 是**消费者/巡检器**，只通过 HTTP 读取，不跑 `iwpriv`。

- **巡检 vs 升级检查**：  
  `mtwifi-airquality/post_upgrade_check.sh` 是升级后手动跑的一次性
  28 项检查；`ap-patrol` 是每 5 分钟/6 小时的长期巡检。两者不要互相替代，
  也不要把升级检查挂到高频 cron。

- **重启 flush vs 周期 flush**：  
  `restart-flush` K02 负责正常重启/关机前把 tmpfs 落盘；ap-patrol 自己的
  `5 */6` 是周期落盘。两者互补：前者防重启丢数据，后者保证长时间运行
  也有历史。不要重复实现关机钩子。

- **P1 / P2 双巡检**：  
  `.150` 和 `.151` 目前都跑 ap-patrol，时间错开（P1 整 5 分，P2 偏移
  3 分），数据各自写本机 eMMC。冗余但会给 AP 双份请求；不需要时只保留
  一台的 cron。

## 常用入口

```sh
# AP 本地巡检
tools/ap-patrol/README.md
#   真实 targets.conf / config.env 已被 .gitignore 排除，仓库只有 *.example

# mt_wifi 数据源、恢复包、升级后检查
tools/mtwifi-airquality/README.md

# QCA/mt76 的 getDbm 模板
tools/getDbm-qca.sh

# 采集设备 runtime 快照（先复制 tools/ap-list.txt-example 为 tools/ap-list.txt）
tools/runtime-commits.sh

# 上游固件提交检查（按 runtime 快照中的实际 repo/branch 分组）
tools/upstream-check.sh

# chasey mod fork 无冲突同步上游
tools/update-branch.sh

# AX6000 NSS-EDMA 单线上游检查（GHA 每日跑的那支）
tools/watch-nss-edma.sh

# 提交前现场信息检查（已挂到 .githooks/pre-commit）
tools/check-sensitive.sh
```
