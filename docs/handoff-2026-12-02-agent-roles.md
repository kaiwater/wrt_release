# 附录 A · 多 Agent 职责分工

> 归属：`docs/handoff-2026-12-02-milestone-v1.md`
> 日期：2026-12-02（v2）
> 变化：v1 的 A/B/C/D 四个角色合并为「构建 + 跟踪」与「调查」两个角色；
> baseline、归档、脱敏改为每个角色都要执行的共享技能。
> 来源：2026-11–12-01 旧会话的交接摘要、仓库文档与近期提交。

## 0. 结论

```text
构建 + 跟踪   合成一个角色：上游检查的结果直接决定要不要重编，拆开只会多一次交接
调查          独立，按 case 开会话：开放式排查和收敛式的构建发布节奏不同，混在一起互相打断
baseline      不是岗位，是动作：每次发布/交接都要留
归档          不是岗位，是动作：同 sha 只归档一次
脱敏          不是岗位，是动作：提交前跑检查，现场信息只进 sensitive/
```

一个提醒：构建角色跨两个仓库、三棵源码树。如果以后变成瓶颈，**按“线”拆**
（LibWrt 线 / MT798x 子项目 / BE12 wifi7），不要按“阶段”拆（构建、发布、跟踪分开）。

## 1. 角色总表

| 角色 | 范围 | 产物 | 不碰 |
|---|---|---|---|
| **构建 + 跟踪** | `wrt_release`（LibWrt 线 + BE12 三 profile）、`immortalwrt-mt798x-build`（RAX/WR30U/AX6000/360T7）；通用软件包基准、上游拉取、lima 构建、验收、发布、每日上游检查 | 固件、release、`release-baseline.tsv` 行、上游日报、changelog | 调查结论、设备长期配置 |
| **调查（按 case）** | BSS color CCA、XR1710G DFS 160MHz、上行塌陷、本地 issue 里的单点问题 | 结论、最小复现、建议改动、调查文档 | 发布、构建、长期改设备配置 |

## 2. 共享技能（每个角色都自觉执行）

```text
baseline     发布/交接时记录上游 commit：tools/release-baseline.tsv 或 release 正文
归档         同型号同 sha 只归档/上传一次；本地与 iCloud 各留一份
脱敏         提交前 ./tools/check-sensitive.sh；真实地址/UUID/SSID 只进 sensitive/
备份         刷机前备份配置；恢复备份会改回 LAN 地址和 SSH 密钥，先想好怎么再连
changelog    每个变更一篇 changelogs/YYYY-MM-DD_*.md，release notes 从它生成
```

`tools/check-sensitive.sh` 已挂到 `.githooks/pre-commit`，任何角色提交都会经过它。

## 3. 构建 + 跟踪

**入口**：`docs/handoff-2026-12-01-build-and-tracking.md`、
`docs/firmware-update-workflow.md`、子项目仓库的 `docs/lima-local-build.md`。

### 3.1 范围

```text
wrt_release
  LibWrt 25.12-nss   jdcloud_ipq60xx_libwrt（AX6600/CS-02）
                     aliyun_ap8220_libwrt（AP8220）
                     xiaomi_ax3600_libwrt（AX3600，无 USB）
  chasey wifi7       tenda_be12_pro_immwrt / _xray / _openclash

immortalwrt-mt798x-build（独立仓库，无 git 关联）
  RAX3000M / RAX3000M 256M / RAX3000Me 256M
  WR30U / 360T7 / Redmi AX6000
```

### 3.2 日常循环

```text
1. 09:00 上游四线检查（自动）
2. 有 review 的提交 → 判断是否需要重编；只改通用软件包基准（fragments/defconfig）
3. 拉取上游 → lima 本地构建 → 实机验收
4. 验收通过 → 发布 → 补 release-baseline.tsv → 写 changelog
5. 没变化 → 不动构建树
```

通用基准改动优先落在：

```text
wrt_core/deconfig/fragments/*.config        nss / proxy / xray_core / openclash / samba_ksmbd ...
wrt_core/deconfig/<device>.config           设备配置
子项目 defconfig/*.config + scripts/*.py    RAX/WR30U/AX6000
```

### 3.3 当前状态（2026-12-02）

```text
已发布
  AX6600 / AP8220          26.11.30_*
  BE12 Pro                  26.11.30_10.38.29（sing-box）、_xray、_openclash
  RAX3000M 系列             rax3000m-20261130

已构建/已验证，未发布
  AX3600                    26.12.01_00.00.45（差异只有 xray_core、no_usb、上游版本号）
  RAX3000Me 256M            本地镜像，overlay 191.6 MiB，未发布

未实机验证
  BE12 Pro OpenClash        已发布，baseline 标注 no flash

上游
  LibWrt 只多一个被 patches/ath11k_fw.mk 覆盖的固件提交，无需重编
  脚本第 2 条线已改为跟随 AP8220 实际 release 的上游
  09:00 检查已改绑本会话，旧的 08:00 重复任务和旧 09:00 任务已删除
```

### 3.4 待办

```text
1. BE12 Pro OpenClash 验证或标注
2. 决定 RAX3000Me 256M 是否发布
3. AX3600 剩余 kmod-fs-exfat / kmod-fs-vfat 是否清掉
4. 下次重编时顺带带上 LibWrt 的 ipq60xx 新板支持（只影响新增机型）
```

### 3.5 边界

```text
- wrt_release 只在本地 lima 构建，不走 GitHub Actions
- 子项目 CI 是它自己的分发渠道，不受这条限制
- libwrt / libwrt-807x / mt798x-wifi7 / rax-src 同一棵树同时只有一个 builder
- 调查角色提出的改动，由本角色验证并写 changelog 后才进发布
```

## 4. 调查（按 case）

**入口**：`docs/issues/YYYY-MM-DD-<slug>.md`（单点问题）+ 对应专题文档（长期结论）。

**现有 case**：

```text
BSS color CCA          docs/bss-color-cca-stuck.md
XR1710G DFS 160MHz     docs/xr1710g-dfs-160mhz-investigation.md
上行塌陷/客户端异常     changelogs/2026-11-18_0155_wifi-uplink-collapse.md
mt7996e 2.4G 自动加接口 docs/issues/2026-11-19-mt7996e-2g-auto-add-iface.md
```

**一个 case 的生命周期**：

```text
1. 登记   docs/issues/<date>-<slug>.md：现象、影响设备、已知条件
2. 证据   日志/抓包/配置快照；区分“观察到的事实”和“推测”
3. 假设   列 H1…Hn，写清怎么证伪
4. 实验   一次只改一个变量；记录改前配置
5. 结论   先写结论再关 case；没有结论也要写“排除了什么”
6. 恢复   把设备配置恢复到实验前，并验证运行态
7. 交接   需要改配置/包/补丁的，把最小改动交给构建角色
```

**边界**：不发布、不构建、不长期改设备配置；实验用已授权的测试设备；
结束前必须恢复并确认，避免把排查状态留在现场。

## 5. 交接协议

```text
调查 → 构建   只交「结论 + 最小改动 + 验证方法」，不交整段排查过程
构建 → 调查   提供镜像/配置作为实验输入；调查不改构建树
状态           两个角色都在 §6 留一行；跨角色改动先在这里约定
设备           构建角色负责刷机；调查角色只操作已授权设备
```

## 6. 状态快照（2026-12-02）

| 角色 | 最近动作 | 下一件事 |
|---|---|---|
| 构建 + 跟踪 | LibWrt/AP8220/AX3600 发布与验证、上游脚本修正、09:00 检查改绑 | BE12 OpenClash 验证；Me 256M 发布决定 |
| 调查 | BSS coloring 恢复自动；DFS 缩小到 160MHz 宽度 | 选 watchdog / 固定颜色 / 等上游；新 case 按 issue 登记 |

## 7. 知识地图

| 主题 | 权威位置 |
|---|---|
| 构建流水线、七个 stage、发布规则 | `docs/handoff-2026-12-01-build-and-tracking.md` §1 |
| 发布/刷机流程、pre-upgrade | `docs/firmware-update-workflow.md` |
| 设备清单与无线运行态 | 交接文档 §2.8 / §2.9；真实地址在 `sensitive/site.env` |
| RAX3000Me 256MiB 部署/排查 | `immortalwrt-mt798x-build: docs/rax3000me-256m-deployment.md`、`immortalwrt-mt798x-build: docs/rax3000me-256m-runtime-nand-handoff.md` |
| 子项目构建 | 子项目仓库 `docs/lima-local-build.md`、`docs/release-process.md` |
| BSS color CCA | `docs/bss-color-cca-stuck.md` |
| XR1710G DFS | `docs/xr1710g-dfs-160mhz-investigation.md` |
| 上游基线与发布对应 | `tools/release-baseline.tsv` |
| 脱敏规则 | `sensitive/README.md`、`changelogs/2026-12-01_1900_commit-redaction.md` |

## 8. 待决定

```text
1. 构建角色是否再按线拆分（当前不拆，出现瓶颈再拆）
2. 调查 case 的优先级：BSS 缓解方式 vs DFS 上游跟踪
3. AX3600 剩余包、BE12 OpenClash、Me 256M 发布
```
