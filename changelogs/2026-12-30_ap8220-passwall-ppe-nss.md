# 2026-12-30 AP8220 PassWall-only openwrt-ppe-nss 更新

## 上游与构建标识

- 仓库：`JuliusBairaktaris/openwrt-ppe-nss`，分支 `ppe-nss`
- 源码提交：`964f56debc275ea993fd7b14f0f0824c5364915a`（`r0+40074-964f56debc`）
- 内核：7.3.11，GCC 15.3.0
- 构建 ID：`26.12.30_03.53.31_aliyun_ap8220_ppe_nss`
- profile：`aliyun_ap8220_ppe_nss`（PassWall-only 基线）

## 变更内容与原因

- 将 AP8220 PassWall-only 构建从旧提交 `7344ffaeef56`（Linux 7.3.10）
  更新到上游 `964f56debc25`（Linux 7.3.11，mac80211 7.2-r25），同步
  `qca_ppe`/`qca_edma`、`nss-wifi-drv` 桥接 offload 等修复。
- 启用动态 ath11k regd（`CONFIG_PACKAGE_kmod-ath=y`、
  `CONFIG_ATH_USER_REGD=y`），并应用 backports 7.2 的
  `ath11k-regd-cn-ch14-7.2.patch`（安装为
  `994-ath11k-regd-sanitize.patch`）：CN 下 2.4G ch12/13 可用、ch14 disabled；
  非 JP 国家剔除 ch14 规则并清理固件非法规则。
- 加入 `luci-app-qca-ppe-qos`（custom_feed 单包同步），并保留 PassWall
  的 xray-core/sing-box/haproxy 及 OAF/appfilter 排除。
- 补齐 AP8220 三种组合中的 PassWall-only 发布（此前 12-29 已发布
  OpenClash-only 与 PassWall+OpenClash）。

## 构建产物

目录：`artifacts/aliyun_ap8220_ppe_nss/`

| 文件 | sha256 |
| --- | --- |
| `openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-sysupgrade.bin` | `89114bb6719dbf3f97976569f89deedd7b79aefb83d4a255c69facc39115fada` |
| `openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-factory.ubi` | `942f093a5e6dcd6e96fe0fec0fdf78debf11d6eacf8369d9cbf676d51e7dcdd8` |
| `openwrt-qualcommax-ipq807x.manifest` | `9a9b6739d1cd7e5620f0ab06c2f01545cb1c82d1fb2611cb096a0ab164537756` |
| `release-26.12.30_03.53.31_aliyun_ap8220_ppe_nss-openwrt.config` | `12b8ed52f881114c49f484b47bf1ce90919db3b1c7a9453b1744373c66dc0d83` |

## 真机验证

- AP8220（128 MB NAND）通过 sysupgrade 保留配置升级；内核 7.3.11、
  版本 `r0+40074-964f56debc`
- `ath11k` 两个 radio 均为 `country CN: DFS-FCC`；2.4G ch1-13 可用，
  ch14 disabled；5G ch100-144/169-177 均 disabled
- radio0/radio1 均 `up: true`，AP `AP-ENABLED`；UBIFS overlay（约 61 MB）
  正常；无线配置保留
- `luci-app-qca-ppe-qos` 已安装，PassWall 组件存在；dmesg 无 regulatory
  regd 报错

## 风险与回滚

- 上游 rebase 带入基线更新；回归以本机启动/无线/regd 验收为准。
- 回滚：使用此前 `26.12.27_16.31.29_aliyun_ap8220_ppe_nss` 或更早归档
  镜像；刷前配置备份存于 iCloud。

## 涉及文件

- `wrt_core/compilecfg/aliyun_ap8220_ppe_nss.ini`
- `wrt_core/deconfig/fragments/ppe_nss.config`
- `wrt_core/modules/custom_feed.sh`
- `wrt_core/modules/target_fixes.sh`
- `wrt_core/patches/ath11k-regd-cn-ch14-7.2.patch`
