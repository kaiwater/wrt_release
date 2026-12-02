# 会话交接：BSS/DFS 调查 + wrt_release 构建与跟踪

> 交接时间：2026-12-01
> 覆盖：本次会话里用到的编号约定、`kaiwater/wrt_release` 的构建方式、当前发布与跟踪进度。
> 读者：接手的 agent 或人，目标是能独立继续构建、发布、跟踪上游。
> 定位：里程碑 v1 的**附录 D**（构建/跟踪细节）。入口与盘点看
> `docs/handoff-2026-12-02-milestone-v1.md`。

---

## 0. 关于「1」的定义

本会话里「1」出现在几个不同语境，先对齐，避免下一手误解：

### 0.1 四条上游线的编号

```text
1) LibWrt         LiBwrt/LibWrt 25.12-nss                    （AX6600 / JD CS-02，含 AX3600、AP8220）
2) VIKINGYFY      VIKINGYFY/immortalwrt main                 （AP8220 的历史线）
3) chasey wifi7   chasey-dev/immortalwrt-mt798x-rebase
                  25.12-dev-wifi7                            （BE12 Pro / XR1710G）
4) chasey 25.12   chasey-dev/immortalwrt-mt798x-rebase 25.12 （RAX3000M / RAX3000Me）
```

`tools/upstream-check.sh` 的输出就是按这个顺序编号的。

> 2026-11-28 起 AP8220 已改走 LibWrt 25.12-nss（release 正文
> `Upstream: LiBwrt/LibWrt 25.12-nss`）。脚本第 2 条线从 2026-12-01 起改为
> 「跟随最近一次 AP8220 release 实际声明的上游」，不再固定比
> VIKINGYFY main；编号仍是 2，摘要仍为四行。

### 0.2 定时任务的规则编号

每天 09:00 的「上游四线检查」任务里：

```text
规则 1 = 四条线新增全部为 0 时，只回一行「四条线无新提交」，不附加任何文字
规则 2 = 有新增时逐条列出 日期 / sha / 分类 / 标题
规则 3 = 每条线给 review 或 optional，并说明是否需要重编
规则 4 = 脚本报错时如实说明哪条线失败，不猜内容
规则 5 = 不构建、不改仓库
```

### 0.3 其他编号

```text
修复方案 A/B/C  ：见各专题文档（DFS 里 A=149/80+bg、B=auto/160、C=36/80）
调查 Agent 1–4  ：见 docs/bss-color-cca-stuck.md §15 与
                  docs/xr1710g-dfs-160mhz-investigation.md §5
```

> 如果这里的「1」你指的是别的含义，告诉我，我补一节。

---

## 1. 仓库与构建体系

### 1.1 仓库职责

```text
kaiwater/wrt_release
  LibWrt（AX6600）、VIKINGYFY（AP8220）、chasey wifi7（BE12 Pro/XR1710G）
  以及构建脚本、配置片段、工具、文档

kaiwater/immortalwrt-mt798x-build
  chasey 25.12 线：RAX3000M / RAX3000Me 等（含 256MiB 改造）
```

### 1.2 目录结构

```text
build.sh                 入口：按设备名选择 profile 并调用 wrt_core/update.sh
wrt_core/
  update.sh              构建流水线（7 个 stage，顺序不可调）
  compilecfg/*.ini       每个设备一份：REPO_URL / REPO_BRANCH / BUILD_DIR / CONFIG_FRAGMENTS
  deconfig/<device>.config  与该设备同名的完整 .config
  deconfig/fragments/    可复用的配置片段（nss / proxy / xray_core / openclash 等）
  modules/*.sh           各阶段的具体修补（network / repo / feeds / target_fixes ...）
  patches/               仓库内置补丁（如 ath11k_fw.mk）
docs/                    专题文档与流程说明
tools/                   upstream-check.sh、check-sensitive.sh、release-baseline.tsv、巡检工具
changelogs/              每次变更/发布的记录
sensitive/               只留本机的现场信息（仅 README 入库）
```

**设备可构建的条件**：`compilecfg/<dev>.ini` 与 `deconfig/<dev>.config` 同名成对存在。

### 1.3 构建入口

```bash
cd $HOME/Other/wrt_release
./build.sh <device> [debug|container|container_debug|config_preview]
```

- `debug`：本地直接构建
- `container*`：容器内构建
- `config_preview`：只生成配置预览

实际构建在 lima VM 里执行（见 §1.6），产物落在 `artifacts/<device>/`。

### 1.4 流水线阶段（wrt_core/update.sh）

```text
stage_repo_checkout            克隆/清理上游源码树，重置 feeds.conf
stage_upstream_feeds_update    生成 feeds/* 工作树
stage_feed_source_cleanup      移除与 custom_feed 冲突的上游包
stage_custom_feed_prepare      custom_feed 以 src-link 加入
stage_pre_install_source_fixes 大量源码级修补（版本号、ath11k 固件、PassWall 列表、
                               NSS 调优、release identity 等）
stage_feeds_install            feeds install（之后才有 package/feeds/*）
stage_post_install_package_fixes 已安装包的修补与一致性检查
```

顺序不能随意调整：`feeds install` 之前只能改源码树与 `feeds/*`，
之后才能改 `package/feeds/*`。

### 1.5 版本与发布标识

```text
BUILD_DATE = TZ=Asia/Shanghai date +%y.%m.%d_%H.%M.%S
BUILD_ID   = ${BUILD_DATE}_${BUILD_MODEL}
固件版本串必须以 <YYYYMMDD HHMMSS> - <branch> <short-commit> 结尾
release tag 等于镜像里的 build id
```

### 1.6 构建环境

```text
lima VM: lima-build
  源码与产物: /mnt/build/projects/wrt/...
  构建日志:   /mnt/build/logs/
  ccache:     /mnt/build/ccache

远端辅助机:
  .138  作为跳板与 TFTP 服务器（USB 网卡 enx*，另有 192.0.2.254/198.51.100.2 别名）
  .138 的 SSH key 不一定是各设备的授权 key，必要时用 `ssh -A` 转发本机密钥

网络/存储:
  宿主机代理 127.0.0.1:10808；VM 里走 192.168.5.2:10808
  VM 的 ~/.profile 只在代理可达时导出 http/https/all_proxy
  iSCSI 双桥：bridge100（vmenet0+en8）、bridge101（vmenet1+en23），
  4 个会话 2/2 分摊；multipath 保持 failover，不要改策略
```

### 1.7 发布流程要点（详见 docs/firmware-update-workflow.md）

```text
1. 先备份（设备配置 → iCloud）
2. 先验收，再发布（实机刷写 + 关键功能检查）
3. release tag = build id
4. 同型号同 sha 只上传/归档一次
5. release notes / changelog 不写私网地址、主机名、SSID、MAC、真实密钥
6. 只在本地 lima 构建，不走 GitHub Actions
```

---

## 2. 当前发布与跟踪进度

### 2.1 已发布（最近）

```text
26.11.30_22.15.26_jdcloud_ipq60xx_libwrt   （AX6600）
26.11.30_20.05.51_aliyun_ap8220_libwrt     （AP8220）
26.11.30_10.38.29_tenda_be12_pro_immwrt    （XR1710G，sing-box）
26.11.30_17.57.47_tenda_be12_pro_xray
26.11.30_11.37.01_tenda_be12_pro_openclash
rax3000m-20261130                          （RAX3000M 256M，mt798x-build 仓库）
```

### 2.2 已构建/已验证但未发布

```text
26.12.01_00.00.45_xiaomi_ax3600_libwrt
  镜像在 VM: libwrt-807x/bin/targets/qualcommax/ipq807x/
    sysupgrade 57,385,234 / factory.ubi 59,506,688
  设备已刷并验证（双核心）
  差异仅为：+xray_core、+ax3600_no_usb、上游版本号
  决定：本次跳过，不发布；changelog 待办仍写着“构建中”，需要改成“已构建/已验证，按决定暂不发布”
```

### 2.3 未实机验证

```text
26.11.30_11.37.01_tenda_be12_pro_openclash
  已发布，但从未刷机验证（baseline 标注 no flash）
  处理：找时间验一次，或在 release 里明确标注“未实机验证”
```

### 2.4 已完成的大项

```text
RAX3000Me 256MiB 改造（本次会话完成）
  - 新 FIP + ubiformat + 手写 fit 卷
  - overlay 从约 52M 提升到 191.6M
  - 配置备份已恢复
  - 文档：immortalwrt-mt798x-build: docs/rax3000me-256m-deployment.md
          immortalwrt-mt798x-build: docs/rax3000me-256m-runtime-nand-handoff.md
  - 产物与回滚材料已归档 iCloud
```

### 2.5 上游跟踪（2026-12-01 18:55 复查结果）

```text
1) LibWrt        +1  [WIFI] Update ath11k firmware version and source details
                     7c3dc56a，只改 ath11k-firmware Makefile 的 PKG_SOURCE_*
                     我们用 patches/ath11k_fw.mk 覆盖，AX6600/AX3600/AP8220 均不受影响
2) AP8220        +3  其 release 基线 54a6920b 比 LibWrt 线多落后 2 个提交：
                     92a61653 ipq-wifi: add BDFs for Philips LY1800 and SY Y6010
                     82007b7e qualcommax: ipq60xx: add support for LY1800 / SY Y6010
                     7c3dc56a ath11k 固件（同上）
                     这两条 ipq60xx/ipq-wifi 改动都是新增板子，不动现有设备
3) chasey wifi7   0
4) chasey 25.12   0
```

线内设备基线（相对 LibWrt HEAD `7c3dc56a`）：

```text
jdcloud_ipq60xx_libwrt  82007b7e  +1
xiaomi_ax3600_libwrt    54a6920b  +3
aliyun_ap8220_libwrt    54a6920b  +3
```

结论：三条上游线都没有必须重编的改动，下次计划重编时顺带带上即可。
记录见 `changelogs/2026-12-01_1855_upstream-check.md`。

> 09:00 那次只报了 LibWrt +1，是因为第 2 条线还在比已经废用的
> VIKINGYFY main（基线 11-12）。脚本已修正，见 §0.1 的注。

### 2.6 进行中的调查（均有专题文档）

```text
BSS color CCA 卡死
  docs/bss-color-cca-stuck.md
  现状：2.4G 关闭 coloring（he_bss_color_enabled=0）已生效；
        安全面与不停用 coloring 的缓解写在 §10–§16

XR1710G DFS 160MHz + 后台雷达
  docs/xr1710g-dfs-160mhz-investigation.md
  现状：160 + bg radar 确定性失败；80/非 DFS 正常；
        bg radar 开关会粘在驱动里，需重启
```

### 2.7 仓库待整理

```text
已完成（2026-12-01 19:00）：
  - 工作树脱敏：私网地址 → 192.0.2.x / 198.51.100.x，MAC/BSSID →
    02:00:00:00:00:xx，eMMC UUID / SSID / 本机路径改占位符
  - 敏感信息集中到 sensitive/（只入库 README）：
      site.env                   真实地址/UUID/SSID
      tapchk-*.txt               原仓库根目录的 TAP 检查输出
  - tools/ap-patrol/{targets.conf,config.env} 改为忽略，只入库 *.example
  - .DS_Store、relbase/ 加入忽略
  - 新增 tools/check-sensitive.sh + .githooks/pre-commit（已启用）
  记录：changelogs/2026-12-01_1900_commit-redaction.md

仍待处理：
  - 2026-12-02 已按「不要历史」方案重建公开仓库（单提交），
    旧历史保留在私有归档 `kaiwater/wrt_release-prehist-20261202`
  - docs/api/、docs/issues/ 为本地分析文档，未提交（按约定不贸然入库）
```

### 2.8 设备清单（只写角色，不写地址）

```text
hostapd / ath11k 或 mt76:
  AX6600-P1 / P2        LibWrt，三种 radio
  AP8220-P1 / P2 / P3   LibWrt
  AX3600                LibWrt（无 USB；12-01 盘点时未参与，需单独确认）
  XR1710G               chasey wifi7，mt7996e

mtwifi（驱动层没有 BSS coloring）:
  RAX3000Me / RAX3000M-128 / RAX3000M-256 / WR30U / BE12 Pro
```

真实地址、eMMC UUID、SSID 在 `sensitive/site.env`；巡检目标在
`tools/ap-patrol/targets.conf`（本地文件，不入库）。

### 2.9 无线运行态（2026-12-01 收尾）

```text
BSS coloring   全部自动（he_bss_color=128）；排查期的 2 处降级已恢复
AX6600-P2      2.4G ch10 / HE20，6 个 BSS，颜色自动
XR1710G        5G auto / EHT160（ch48），background radar=0
               CCA 恢复后 radio 已重建，运行态生效
```

> XR1710G 的 DFS 160MHz 问题仍未修复，只是当前配置稳定；见 §2.6。

---

## 3. 常用命令

### 3.1 上游检查

```bash
cd $HOME/Other/wrt_release
MAX_COMMITS=25 ./tools/upstream-check.sh
```

### 3.2 构建

```bash
cd $HOME/Other/wrt_release
./build.sh jdcloud_ipq60xx_libwrt debug        # AX6600
./build.sh aliyun_ap8220_libwrt debug
./build.sh tenda_be12_pro_immwrt debug
./build.sh xiaomi_ax3600_libwrt debug
```

### 3.3 访问设备

```bash
# 直连（Mac 在 192.0.2.0/23 时）
ssh root@192.0.2.151

# 经 lima 跳板 + 本机密钥转发
PX="ssh -F $HOME/.lima/lima-build/ssh.config -o ControlMaster=no \
    -o ControlPath=none lima-build nc %h %p"
ssh -A -o ProxyCommand="$PX" ops@192.0.2.138 \
  'ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o BindAddress=198.51.100.2 root@198.51.100.1 "命令"'
```

### 3.4 发布

```bash
gh release create <tag> <文件...> -R kaiwater/wrt_release \
  --title "<tag>" --notes-file <notes.md>
# 同时在 tools/release-baseline.tsv 追加一行
```

---

## 4. 接手建议（按优先级）

```text
1. 按 docs/handoff-2026-12-02-agent-roles.md 分派角色：
   「构建 + 跟踪」和「调查（按 case）」，从 §6 的状态快照接

2. 把 09:00 上游检查从旧会话改绑到跟踪角色（D），删掉 08:00 的重复任务

3. BE12 Pro OpenClash 验证或标注

4. 跟进两个专题调查（BSS color、XR1710G DFS），文档里已列 agent 分工

5. 确定 RAX3000Me 256M 是否发布（子项目 B）

6. 环境收尾：lima 的 iSCSI/multipath 清理、138 上的临时网段别名
```

---

## 5. 约束（务必遵守）

```text
- 刷机前必须备份；恢复备份会改回 LAN 地址和 SSH 密钥，提前想好怎么再连
- 只在本地 lima 构建，不走 GitHub Actions
- release notes / changelog 不写私网地址、主机名、SSID、MAC、真实密钥
- 提交前跑 `./tools/check-sensitive.sh`（pre-commit 已自动执行）；
  真实现场信息只放 `sensitive/`，不入库
- 同型号同 sha 只归档一次
- 不要动 iSCSI multipath 策略（用户选择保持 failover）
- 关闭 WiFi 调试时先确认是有线连接，避免把自己踢下线
```

---

## 6. 相关文档索引

```text
docs/firmware-update-workflow.md              发布/升级流程
docs/handoff-2026-12-02-agent-roles.md        「构建 + 跟踪」/「调查」角色分工与状态快照
immortalwrt-mt798x-build: docs/rax3000me-256m-deployment.md             Me 256M 部署手册
immortalwrt-mt798x-build: docs/rax3000me-256m-runtime-nand-handoff.md   Me 256M 排查记录
docs/bss-color-cca-stuck.md                   BSS color CCA（含安全与范围）
docs/xr1710g-dfs-160mhz-investigation.md      XR1710G DFS 160MHz 调查
tools/README.md                               工具职责表
tools/check-sensitive.sh                      提交前现场信息检查
sensitive/README.md                           占位符约定与敏感信息目录说明
changelogs/                                   变更记录
```
