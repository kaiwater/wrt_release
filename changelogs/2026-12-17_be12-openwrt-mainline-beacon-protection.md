# 2026-12-17 BE12 Pro OpenWrt mainline（mt7996 beacon protection）发布

## 上游与构建标识

- 仓库：`openwrt/openwrt`，分支 `main`
- 源码提交：`854072395ffccf5b110984539bb52b05c9e822a9`（`r0-8540723`）
- 内核：6.18.67
- mt76：`2026.12.09~d51a5f8f`（`kmod-mt7996e 6.18.67.2026.12.09~d51a5f8f-r1`）
- hostapd / wpad：`2026.12.03~96e58eab-r4`
- 构建 ID / tag：`26.12.16_23.16.19_tenda_be12_pro_openwrt`
- profile：`tenda_be12_pro_openwrt`（OpenWrt mainline mt76 + OpenClash）

## 背景与改动

BE12 Pro 使用的 mainline `mt7996` 驱动已经具备 AP 侧 802.11 beacon
protection 所需实现：

- BIGTK（key index 6/7）写入第二个硬件 key slot，并带
  `IEEE80211_KEY_FLAG_GENERATE_MMIE`
- BIP cipher 映射与固件 key TLV 下发
- 安装 BIGTK 后执行 beacon remove/re-add，触发固件重新下发 beacon

但驱动没有向 cfg80211 宣告 `NL80211_EXT_FEATURE_BEACON_PROTECTION`。
缺少该扩展特性时，hostapd 会把驱动视为不支持并静默清除 `beacon_prot`，
nl80211 也会拒绝 BIGTK，实际不会协商 beacon protection。

本次改动：

- 新增 `wrt_core/patches/mt76-mt7996-advertise-beacon-protection.patch`，
  在 `mt7996/init.c` 中设置
  `wiphy_ext_feature_set(wiphy, NL80211_EXT_FEATURE_BEACON_PROTECTION)`。
- `wrt_core/modules/target_fixes.sh` 新增
  `fix_mt76_beacon_protection()`，仅对使用 OpenWrt `mt76` 包的构建树把
  补丁安装为 `package/kernel/mt76/patches/9995-wifi-mt76-mt7996-advertise-beacon-protection.patch`。
- `wrt_core/update.sh` 在 pre-install 阶段调用该函数，重新构建 mainline
  时即使源码树被 clean/reset 也会自动重新安装补丁。
- 镜像同时包含 mainline 适配所需的 `82_config_generate` 兼容处理，并已
  清除构建树/根文件系统中的历史 `.orig`/`.rej` 残留，避免 preinit 语法
  错误影响启动。

## 关键软件包

- `luci-app-openclash 0.48.002`（OpenClash 配置与数据目录保留）
- `dnsmasq-full 2.93-r21`
- `dropbear 2026.95-r1`
- `luci-base 26.349.65194~98ab475`
- `hostapd-common` / `wpad-basic-mbedtls 2026.12.03~96e58eab-r4`
- `kmod-mt7996e 6.18.67.2026.12.09~d51a5f8f-r1`
- `pbr 1.2.4-r2`、`zerotier 1.16.2-r2`、`luci-app-adguardhome 1.0-r9`
- `wireless-regdb 2026.09.03-r1`
- manifest 包总数 329

## 构建产物

| 文件 | sha256 |
| --- | --- |
| `openwrt-mediatek-filogic-tenda_be12-pro-squashfs-sysupgrade.bin` | `675e761ac53481d992979428e3fd127e76eea2eb89745640787852334dc6a2d9` |
| `openwrt-mediatek-filogic-tenda_be12-pro-initramfs-kernel.bin` | `1ead7df82f54a0d5b730063feb2e4c66dda3ba0516a5500e9439594653fce189` |
| `openwrt-mediatek-filogic.manifest` | `cbf80183baafba7374f67509f874be03fd2021a0324f8e903c0ee38a7a3010fd` |

其余 `config.buildinfo`、`feeds.buildinfo`、`profiles.json`、
`version.buildinfo` 与 `sha256sums` 已同步到 artifacts 目录。

## 刷机验收

- 刷前配置备份已保存到 iCloud 并校验 SHA256 一致；新固件副本同步归档
- `sysupgrade` 保留配置，设备正常重启并恢复 SSH（基础验收通过）
- 内核 `6.18.67`，Dropbear 运行正常
- `iw phy` 的 `Supported extended features` 出现
  `[ BEACON_PROTECTION ]: beacon protection support`
- hostapd 运行配置均包含 `beacon_prot=1` 与 group management cipher
- 13 个无线接口全部启动：2.4G 6 个 EHT40，5G 7 个 EHT160（DFS CAC 完成后）
- 原有 LAN / IoT / WAN 网络配置、防火墙与策略路由保留
- OpenClash 正常启动并加载保留的配置，zerotier、oafd、sta-zombie、socat
  等服务运行正常
- 启动日志未见 hostapd、mt7996 或 OpenClash 相关错误

## 发布

- GitHub Release：`26.12.16_23.16.19_tenda_be12_pro_openwrt`
- 资产：squashfs sysupgrade、initramfs kernel、manifest、version.buildinfo、
  config.buildinfo、feeds.buildinfo、profiles.json、sha256sums
- `tools/release-baseline.tsv` 已追加本版基线
