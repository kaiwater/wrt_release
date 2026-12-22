# 2026-12-22 BE12 Pro OpenWrt mainline（mt76 2026.12.17 / 内核 6.18.68）发布

## 上游与构建标识

- 仓库：`openwrt/openwrt`，分支 `main`
- 源码提交：`bc72d8f74be9a242ae4f2e286805480958c2b863`（`r0-bc72d8f7`）
- 内核：6.18.68
- mt76：`2026.12.17~8ff5a5a1`
  （`kmod-mt7996e` / `kmod-mt76-core` / `kmod-mt7992-firmware` 均为
  `6.18.68.2026.12.17~8ff5a5a1-r1`）
- hostapd / wpad：`2026.12.03~96e58eab-r5`
- 构建 ID / tag：`26.12.22_16.56.14_tenda_be12_pro_openwrt`
- profile：`tenda_be12_pro_openwrt`（OpenWrt mainline mt76 + OpenClash）

## 背景与改动

相对上一版 mainline 发布 `8540723`，本版跟进 OpenWrt main 更新：

- 内核由 6.18.67 升至 6.18.68
- mt76 由 `2026.12.09~d51a5f8f` 升至 `2026.12.17~8ff5a5a1`
- `hostapd` / `wpad` 更新为 `2026.12.03~96e58eab-r5`
- `dropbear` 更新为 `2026.95-r2`
- `dnsmasq-full` 更新为 `2.93-r23`
- LuCI 更新为 `26.355.81967~363c31d`

本地构建与兼容修复：

- 继续自动安装 `mt76-mt7996-advertise-beacon-protection.patch`，
  保持 `NL80211_EXT_FEATURE_BEACON_PROTECTION` 能力宣告
- `wrt_core/modules/target_fixes.sh` 新增 `cleanup_patch_backups()` 并在
  `wrt_core/update.sh` 中调用：打包前清理 feed / base-files / emortal /
  custom_feed 中的 `.orig` / `.rej`，避免补丁备份被打进镜像
- 保留 mainline 适配所需的 GMAC 命名迁移保护与 RAX3000M/RAX3000Me
  256M 布局兼容处理
- 镜像同时包含 OpenClash meta core 与 lite geo 数据注入

## 关键软件包

- `luci-app-openclash 0.48.002`
- `dnsmasq-full 2.93-r23`
- `dropbear 2026.95-r2`
- `luci-base 26.355.81967~363c31d`、`luci-i18n-base-zh-cn 26.355.81967~363c31d`
- `hostapd-common` / `wpad-basic-mbedtls 2026.12.03~96e58eab-r5`
- `kmod-mt7996e` / `kmod-mt76-core` / `kmod-mt7992-firmware`
  `6.18.68.2026.12.17~8ff5a5a1-r1`
- `pbr 1.2.4-r4`、`zerotier 1.16.2-r2`、`luci-app-adguardhome 1.0-r9`
- `wireless-regdb 2026.09.03-r1`
- manifest 包总数 331

## 构建产物

| 文件 | sha256 |
| --- | --- |
| `openwrt-mediatek-filogic-tenda_be12-pro-squashfs-sysupgrade.bin` | `03c9797d270490727174c06e32f340c983cdb9910a723b9c0914ebc8f2c693ee` |
| `openwrt-mediatek-filogic-tenda_be12-pro-initramfs-kernel.bin` | `0336676d75d40ceca584f5e80acfb48d984a64c31877cf8297238ce6185d1ec1` |
| `openwrt-mediatek-filogic.manifest` | `cdf2f53ed7aefb235a2616b1358143a78daea06d55c0d05d0a14169a693645b1` |

其余 `config.buildinfo`、`feeds.buildinfo`、`profiles.json`、
`version.buildinfo` 与 `sha256sums` 已同步到发布资产（配置资产中的构建机
路径已脱敏为 `/build`）。

## 刷机验收

- 刷前配置备份已保存到 iCloud，并与设备端 SHA256 比对一致；新固件副本
  同步归档
- `sysupgrade` 保留配置，设备正常重启并恢复 SSH（基础验收通过）
- 内核 `6.18.68`，构建 ID 与版本号正确；`mt76` 包为
  `6.18.68.2026.12.17~8ff5a5a1-r1`
- `iw phy` 的 `Supported extended features` 出现
  `[ BEACON_PROTECTION ]: beacon protection support`
- hostapd 运行配置包含 `beacon_prot=1`
- 2 个 radio 均启动，启用的 12 个无线接口正常（另有 2 个配置接口保持 disabled）
- 原有 LAN / IoT / WAN 网络配置与 34 个 `/etc/config` 配置保留
- OpenClash、zerotier、sta-zombie-watch 运行正常，基础联网正常
- 镜像内无 `.orig`/`.rej` 残留，无 mt7996 / hostapd / OpenClash 相关错误

## 发布

- GitHub Release：`26.12.22_16.56.14_tenda_be12_pro_openwrt`
- 更新 `tools/release-baseline.tsv`
