# 项目交接 · 里程碑 v1

> 日期：2026-12-02
> 状态：项目整理阶段的**冻结快照**。之后的变化进 changelog；结构性变化再出 v2。
> 读法：新 agent 先看 §1（5 分钟），接具体工作看 §3/§4，再看附录。
> 细节参考：`docs/handoff-2026-12-01-build-and-tracking.md`（构建/跟踪的完整细节）。

---

## 1. 五分钟版

```text
这是什么    两套 OpenWrt 构建：wrt_release（LibWrt/ipq60xx+ipq807x 与 BE12）
            和 immortalwrt-mt798x-build（MT798x 子项目）
在哪构建    本地 lima（iSCSI 构建盘 + ccache），不用 GitHub Actions（子项目 CI 除外）
现在能做什么 复现现有发布；跟上游；按 case 调查无线问题
最近做完    脱敏、上游脚本修正、RAX3000Me 256MiB 适配、BSS coloring 恢复自动
下一步      BE12 OpenClash 验证；Me 256M 是否发布；BSS/DFS 后续
谁做什么    构建 + 跟踪一个角色；调查按 case 独立（附录 A）
```

## 2. 项目地图

### 2.1 仓库

| 仓库 | 性质 | 内容 | 规则 |
|---|---|---|---|
| `kaiwater/wrt_release` | 本项目 | 构建脚本、配置片段、补丁、文档、changelog | 只在本地 lima 构建，不走 Actions |
| `kaiwater/immortalwrt-mt798x-build` | 子项目（无 git 关联） | defconfig、inject 脚本、workflow、子项目文档 | CI 是正常分发渠道 |

源码树（VM 内）：`libwrt`、`libwrt-807x`（AP8220/AX3600 共用）、
`mt798x-wifi7`、`rax-src`（chasey 25.12）。

### 2.2 上游线

| 上游 | 分支 | 服务设备 |
|---|---|---|
| `LiBwrt/LibWrt` | `25.12-nss` | AX6600/CS-02、AP8220、AX3600 |
| `chasey-dev/immortalwrt-mt798x-rebase` | `25.12-dev-wifi7` | BE12 Pro（immwrt / xray / openclash） |
| `chasey-dev/immortalwrt-mt798x-rebase` | `25.12` | RAX3000M / Me 256M、WR30U、360T7、AX6000 |
| `VIKINGYFY/immortalwrt` | `main` | AP8220 的历史线（2026-11-28 前） |

### 2.3 设备

```text
hostapd / ath11k 或 mt76
  AX6600-P1 / P2        LibWrt，三 radio
  AP8220-P1 / P2 / P3   LibWrt
  AX3600                LibWrt，无 USB
  XR1710G               chasey wifi7，mt7996e

mtwifi（驱动层没有 BSS coloring）
  RAX3000Me / RAX3000M-128 / RAX3000M-256 / WR30U / BE12 Pro
```

真实地址、eMMC UUID、SSID 只在 `sensitive/site.env`；巡检目标在
`tools/ap-patrol/targets.conf`（本地文件，不入库）。

### 2.4 构建环境

```text
lima         8 vCPU / 8 GiB / 20 GiB 系统盘
构建盘       /mnt/build（iSCSI，multipath 保持 failover，不要改策略）
ccache       约 10 GB
代理         宿主机 127.0.0.1:10808；VM 内 192.168.5.2:10808
辅助机       跳板 + TFTP；SSH key 不一定是设备授权 key，必要时 ssh -A
```

## 3. 当前状态（2026-12-02）

### 3.1 发布

> 2026-12-02 按「不要历史」方案重建了公开仓库，tag 和 GitHub Release 已清空；
> 固件仍在本地 / iCloud，旧仓库的资产保留在私有归档
> `kaiwater/wrt_release-prehist-20261202`。

```text
AX6600        26.11.30_22.15.26_jdcloud_ipq60xx_libwrt
AP8220        26.11.30_20.05.51_aliyun_ap8220_libwrt
BE12 Pro      26.11.30_10.38.29_tenda_be12_pro_immwrt
              26.11.30_17.57.47_tenda_be12_pro_xray
              26.11.30_11.37.01_tenda_be12_pro_openclash
RAX3000M       rax3000m-20261130（mt798x-build）
```

### 3.2 已构建/已验证，未发布

```text
AX3600          26.12.01_00.00.45，双核心；差异只有 xray_core、no_usb、上游版本号
RAX3000Me 256M  本地镜像，overlay 191.6 MiB，full-DTS，未发布
```

### 3.3 未实机验证

```text
BE12 Pro OpenClash   已发布，baseline 标注 no flash
```

### 3.4 进行中的调查

```text
BSS color CCA              已恢复自动颜色；跟踪上游
XR1710G DFS 160MHz         已缩小到 160MHz 宽度；后台雷达开关粘驱动
WiFi 上行塌陷              已记录，未复现
mt7996e 2.4G add_iface     待提交讨论
```

### 3.5 上游跟踪

```text
每天 09:00 自动跑 tools/upstream-check.sh，结果回到「构建 + 跟踪」会话
LibWrt 当前只多一个被 patches/ath11k_fw.mk 覆盖的固件提交
AP8220 已跟随实际 release 的上游（LibWrt），不再固定比 VIKINGYFY main
```

## 4. 决策与约束（为什么这么做）

```text
构建位置     只在本地 lima；wrt_release 不走 Actions（避免额度/不可复现）
NSS          默认 12.5；mesh/WDS/RMNET 才用 11.4 片段
包管理       apk 为默认；旧 padavanonly 目标保持 opkg
SMB          用 ksmbd，不用 samba4（内存/CPU 更低）
USB          只有 CS-02 / AP8220 带；AX3600 明确排除
geo          AX6600 内嵌完整 geodata；其他只带 chnlist/chnroute/chnroute6
BE12         immwrt / xray / openclash 三个独立 profile，不混装
haproxy      PassWall 负载均衡在支持设备上启用
版本串       以 <YYYYMMDD HHMMSS> - <branch> <short-commit> 结尾；tag = build id
构建目录     BUILD_DIR=libwrt-807x 固化进仓库，避免 stash 冲突
发布门禁     先备份 → 刷机 → 验收 → 才发布；同 sha 只归档一次
脱敏         release/changelog/文档不写私网地址、主机名、SSID、MAC、真实密钥
iSCSI        multipath 保持 failover，不要动策略
```

## 5. 流程

```text
构建 + 跟踪
  09:00 上游检查 → 判断重编 → 只改通用基准 → lima build → 验收 → 发布
  → release-baseline.tsv → changelog

调查（按 case）
  登记 issue → 证据 → 假设 → 单变量实验 → 结论 → 恢复 → 交给构建角色

交接
  changelog + 附录 A 的状态表；跨角色改动先在状态表约定
```

## 6. 盘点清单

| 项 | 状态 | 证据/位置 | 下一件事 |
|---|---|---|---|
| 两套构建 | 可用 | `build.sh`、子项目 `BUILDING.md` | 保持 |
| 最近发布 | 已归档 | §3.1、`tools/release-baseline.tsv` | 补 BE12 验证 |
| AX3600 | 已验证未发布 | §3.2 | 决定是否发布 |
| Me 256M | 已验证未发布 | 子项目 `f994bd2` | 决定是否发布 |
| 上游检查 | 自动 09:00 | `tools/upstream-check.sh` | 跟进 review |
| 脱敏 | 已落地 | `sensitive/`、pre-commit | 每次提交 |
| 文档 | 有入口 | 本文件、12-01 交接、附录 | 结构性变化出 v2 |
| 调查 | 4 个 case | 附录 B、专题文档 | 按优先级 |
| 构建环境 | 正常 | §2.4 | 环境收尾时清理 |

## 7. 待办与风险

```text
1. BE12 Pro OpenClash 验证或标注
2. AX3600、RAX3000Me 256M 的发布决定
3. BSS 缓解方向：watchdog / 固定颜色 / 只跟踪上游
4. DFS 160MHz 等上游或换配置
5. 历史已按「不要历史」方案清零：公开仓库重建为单提交，旧历史在私有归档
```

## 8. 附录

```text
附录 A  角色分工与状态表      docs/handoff-2026-12-02-agent-roles.md
附录 B  调查 case 模板与索引  docs/issues/README.md
附录 C  发布历史与基线        tools/release-baseline.tsv + changelogs/
附录 D  构建/跟踪细节         docs/handoff-2026-12-01-build-and-tracking.md
```

文档冲突时：结构和盘点以本文件为准；构建细节以附录 D 为准；
状态以**最新的 changelog + 设备实际运行态**为准。
