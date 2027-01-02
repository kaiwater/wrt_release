# 2027-01-02 BE12 Pro OpenWrt mainline（内核 6.18.71 / mt76 2026.12.17）发布

## 上游与构建标识

- 仓库：`openwrt/openwrt`，分支 `main`
- 源码提交：`80e89d38d9a04f61e1414889b3e79473a652ece2`（`r0-80e89d38`）
- 内核：6.18.71
- mt76：`2026.12.17~8ff5a5a1`
  （`kmod-mt7996e` / `kmod-mt76-core` / `kmod-mt7992-firmware` 均为
  `6.18.71.2026.12.17~8ff5a5a1-r1`）
- hostapd / wpad：`2026.12.03~96e58eab-r6`
- 构建 ID / tag：`27.01.02_12.40.07_tenda_be12_pro_openwrt`
- profile：`tenda_be12_pro_openwrt`（OpenWrt mainline mt76 + OpenClash）

## 背景与改动

相对上一版 mainline 发布 `bc72d8f7`，本版跟进 OpenWrt main 更新：

- 内核由 6.18.68 升至 6.18.71
- `hostapd` / `wpad` 更新为 `2026.12.03~96e58eab-r6`
- `dnsmasq-full` 更新为 2.93-r29
- `luci-base` 更新为 27.001.59796~edad81f
- `luci-app-adguardhome` 更新为 1.1-r4
- `dropbear` 保持 2026.95-r2，`mt76` 保持 `2026.12.17~8ff5a5a1`
- `base-files` 版本更新为 `3~80e89d38`

本地构建与兼容修复：

- 继续自动安装 `mt76-mt7996-advertise-beacon-protection.patch`，
  保持 `NL80211_EXT_FEATURE_BEACON_PROTECTION` 能力宣告
- 保留补丁备份清理逻辑，避免 `.orig` / `.rej` 被打进镜像
- 本版为 BE12 Pro OpenWrt mainline + OpenClash profile，保留既有
  OpenClash 配置与数据目录
- 新生成完整编译配置资产
  `release-27.01.02_12.40.07_tenda_be12_pro_openwrt-openwrt.config`
  （构建机专用路径已剔除）

## 关键软件包

- `luci-app-openclash 0.48.002`
- `dnsmasq-full 2.93-r29`
- `dropbear 2026.95-r2`
- `luci-base 27.001.59796~edad81f`
- `hostapd-common` / `wpad-basic-mbedtls 2026.12.03~96e58eab-r6`
- `kmod-mt7996e` / `kmod-mt76-core` / `kmod-mt7992-firmware`
  `6.18.71.2026.12.17~8ff5a5a1-r1`
- `pbr 1.2.4-r4`、`zerotier 1.16.2-r2`、`luci-app-adguardhome 1.1-r4`
- `wireless-regdb 2026.09.03-r1`
- manifest 包总数：331

## 构建产物

| 文件 | sha256 |
| --- | --- |
| `openwrt-mediatek-filogic-tenda_be12-pro-squashfs-sysupgrade.bin` | `cbff81730f4a0fca8331247224916f4460a291bcd99be17a7814397a90ef5d04` |
| `openwrt-mediatek-filogic-tenda_be12-pro-initramfs-kernel.bin` | `6560c10f8586f9760c09c009c7a0eff75b9837e864235a371e3dce603996bc56` |
| `openwrt-mediatek-filogic.manifest` | `127a40b4ae980ba49334d7375582b5fdeb93f5f7d9ad289697ef916907a59c43` |

其余 `config.buildinfo`、`feeds.buildinfo`、`profiles.json`、
`version.buildinfo`、`sha256sums` 与完整编译配置已同步到发布资产。

## 刷机验收

- 刷前配置备份已保存到 iCloud，并与设备端 SHA256 比对一致；新固件副本
  同步归档
- `sysupgrade` 保留配置，设备正常重启并恢复 SSH（基础验收通过）
- 内核 `6.18.71`，构建 ID 与版本号正确；`mt76` 包为
  `6.18.71.2026.12.17~8ff5a5a1-r1`
- `iw phy` 的 `Supported extended features` 出现
  `[ BEACON_PROTECTION ]: beacon protection support`
- hostapd 运行配置包含 `beacon_prot=1`
- 2 个 radio 均启动，启用的 11 个无线接口正常（2.4G EHT40 + 5G EHT160，
  DFS CAC 完成后恢复）；配置中另 3 个接口按原配置保持 disabled
- 原有 LAN / IoT / WAN 网络配置与 58 个 `/etc/config` 配置保留
- 设备侧 `macaddr='random'` 配置、`remac` 自定义命令、`getDbm.sh` 与旧版
  `getDbm_mtwifi.sh` / `rmac_mtwifi.sh` 脚本均保留
- OpenClash、zerotier、oafd、sta-zombie、socat 等服务运行正常
- 镜像内无 `.orig` / `.rej` 残留，无 mt7996 / hostapd / OpenClash 相关错误

## 发布

- GitHub Release：`27.01.02_12.40.07_tenda_be12_pro_openwrt`
- 更新 `tools/release-baseline.tsv`
