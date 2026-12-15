# 2026-12-16 LibWrt 25.12-nss 安全更新与四机型发布

## 上游

- 仓库：`LiBwrt/LibWrt`，分支 `25.12-nss`
- 提交：`0baf5dbda595`（相对上一版 `66866639e6e5` 共 35 个提交）
- 内核：6.12.121（不变）
- mac80211：6.18.67（不变）
- Dropbear：2025.89 → **2026.95-r1**
  - 修复 CVE-2026-146431：ECDSA 签名时序侧信道可能导致私钥泄露；
    使用 bundled libtomcrypt，补丁随 2026.95 源码包更新
  - 同时包含 2026.91–2026.95 的 P-384 默认、认证/root 校验、
    scp 与 authorized_keys 等安全修复
- 其他上游变更：dnsmasq CVE 回填（2.93-r5）、OpenSSL 3.5.10、
  uhttpd ECC 密钥生成加固、busybox 修复等

## 固件侧变更

- `fix_dropbear_security_backports` 在 2026.95 上自动跳过旧的 2025.89
  回移补丁，不重复应用
- LuCI 无线页补回 STA“Uptime / 已运行时长”列，并给 `luci.js?v=`
  引用增加 `-uptime1` 缓存版本后缀；Argon 主题兼容旧 `header.ut` 与
  新 `head.ut` 两种布局
- 关键包版本：`dnsmasq-full 2.93-r5`、`luci-base 26.349.10384~f3a8385`、
  `luci-app-passwall 26.12.13-r1`、`xray-core 26.11.9-r1`、
  `sing-box 1.15.0_beta1-r1`；OpenClash 机型为 `luci-app-openclash 0.48.002`
- OpenClash geo 仅保留 `geoip.metadb`（lite）与 `geosite.dat`（full），
  `GeoSite.dat` 为同级 symlink，四个 auto_update 均为 0，不打包
  Country.mmdb / country*.mmdb / geoip.dat / geosite-lite.dat

## 构建产物

| profile | build id | sysupgrade sha256 |
| --- | --- | --- |
| aliyun_ap8220_libwrt | `26.12.16_03.00.51_aliyun_ap8220_libwrt` | `e6746c891bfbd63ebdf419eb99400b1796b1e15367764278b4a8c7530fd56917` |
| aliyun_ap8220_1g_oc_libwrt | `26.12.16_03.23.58_aliyun_ap8220_1g_oc_libwrt` | `9ef109a632f703cdc5604a42214e391f988f50b653f94716ee49d38d98958b21` |
| jdcloud_ipq60xx_libwrt | `26.12.16_03.44.07_jdcloud_ipq60xx_libwrt` | `03bdd059133c4c588095b62af9a743b304ce41dbd48237a6fb044afb74c84204` |
| xiaomi_ax3600_libwrt | `26.12.16_04.09.18_xiaomi_ax3600_libwrt` | `f0b1c4b31aa4901b6b6961e26ac3f9e61af398836b200619d7d3c299edee0f68` |

## 刷机验收

按新的基础验收约定：刷机后能正常启动即通过基础验收并发布。

- AP8220 1G（2 台）：启动正常，Dropbear 2026.95-r1、内核 6.12.121、
  LuCI 在线时长列在位，配置与无线接口保留
- AP8220 1G OpenClash（1 台）：启动正常，Dropbear 2026.95-r1、
  OpenClash 保留，配置与无线接口保留
- AX6600（2 台）：启动正常，Dropbear 2026.95-r1、OpenClash 保留，
  DFS CAC 完成后无线接口数量恢复；升级前落盘门禁均通过
- AX3600（1 台）：启动正常，Dropbear 2026.95-r1，DFS CAC 完成后
  无线接口数量恢复
- 各设备刷前配置备份已保存并校验；固件副本同步归档

## 发布

四个 build id 对应四个 GitHub Release，资产为 sysupgrade + manifest +
version.buildinfo + sha256sums；`tools/release-baseline.tsv` 已追加四行。
