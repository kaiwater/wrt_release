# 2026-12-07 从固件构建中移除 SmartDNS

## 背景

`/etc/init.d/smartdns` 的 `set_forward_dnsmasq()` / `set_main_dns()` 会改写
`/etc/config/dhcp` 的 dnsmasq 上游：删除普通 `server`、只保留
`127.0.0.1#<port>`，并写入 `noresolv=1`；port=53 时还会把
`dhcp.@dnsmasq[0].port` 设为 0 并改 `dhcp_option 6`。

设备上残留的 `noresolv=1 + server '127.0.0.1#15354'` 在 PassWall 切到
chinadns-ng(15355) 后成了死上游；PassWall 的 `restore_servers()` 又会一直
保留它，叠加 conf-dir 的 all-servers，导致 dnsmasq 用国内 DNS 的投毒结果
抢答（Threads/Instagram/Tumblr 被解析到错误网段）。

完整分析见 `docs/issues/2026-12-07-passwall-dnsmasq-stale-upstream.md`。
本次改动是从构建侧根治：基础镜像不再安装 SmartDNS，也不带任何接管
dnsmasq 的 SmartDNS 补丁。

## 根因补充

只删 `CONFIG_PACKAGE_luci-app-smartdns` 不够。PassWall 的
`luci-app-passwall/Makefile` 里有：

```text
config PACKAGE_$(PKG_NAME)_INCLUDE_SmartDNS
	bool "Include SmartDNS"
	select PACKAGE_smartdns
	default y if aarch64||arm||i386||x86_64
```

aarch64 上该选项默认 `y` 并 `select` smartdns，所以第一次重编后 manifest
里仍然出现 `smartdns - 48.4-r1`。最终在 `compile_base.config` 中显式关闭
该选项后才彻底移除。

## 改动

- `wrt_core/deconfig/compile_base.config`
  - 删除 `CONFIG_PACKAGE_luci-app-smartdns=y`
  - 显式关闭：
    - `CONFIG_PACKAGE_luci-app-passwall_INCLUDE_SmartDNS`
    - `CONFIG_PACKAGE_smartdns`
    - `CONFIG_PACKAGE_luci-app-smartdns`
    - `CONFIG_PACKAGE_luci-i18n-smartdns-zh-cn`
- `wrt_core/modules/passwall_fixes.sh`
  - 移除 `apply_passwall_smartdns_patches()` 及其调用
- 删除 PassWall SmartDNS 补丁：
  - `wrt_core/patches/passwall-smartdns-custom-conf.patch`
  - `wrt_core/patches/passwall-smartdns-ui-cleanup.patch`
  - `wrt_core/patches/passwall-smartdns-runtime.patch`
  - `wrt_core/patches/passwall-smartdns-loop-guard.patch`
- 删除 SmartDNS 包补丁：`wrt_core/patches/100-smartdns-optimize.patch`
- `wrt_core/modules/package_source_updates.sh`
  - 删除 `update_smartdns()`（不再克隆 smartdns / luci-app-smartdns 源码）
- `wrt_core/update.sh`
  - 删除 `update_smartdns` 调用
- `wrt_core/modules/target_fixes.sh`
  - 删除 `apply_hash_fixes()`（内容仅为 smartdns Makefile 哈希，且调用已注释）

未改动 PassWall 的 chinadns-ng / sing-box / xray 主链路。

## 验证

五个 profile 重编，全部 `rc=0`：

| profile | build id | manifest 中 smartdns |
| --- | --- | --- |
| aliyun_ap8220_libwrt（1G） | `26.12.07_19.07.06_aliyun_ap8220_libwrt` | 0 |
| aliyun_ap8220_2g_libwrt（P3） | `26.12.07_19.17.57_aliyun_ap8220_2g_libwrt` | 0 |
| jdcloud_ipq60xx_libwrt（AX6600） | `26.12.07_19.28.01_jdcloud_ipq60xx_libwrt` | 0 |
| xiaomi_ax3600_libwrt | `26.12.07_19.45.46_xiaomi_ax3600_libwrt` | 0 |
| tenda_be12_pro_immwrt | `26.12.07_18.36.28_tenda_be12_pro_immwrt`（GHA run `47800313042`） | 0 |

BE12 是首个修复目标，用 GitHub Actions 冷编验证（约 2h06m）；manifest
共 435 个包，smartdns / luci-app-smartdns / luci-i18n-smartdns-zh-cn
均为 0，主链路 `luci-app-passwall 26.12.1-r1`、`chinadns-ng
2025.08.09-r1`、`dnsmasq-full 2.93-r2`、`sing-box 1.15.0_alpha17-r1`
仍在。

> 本地 VM 是 arm64 主机，编译 BE12 会在 `golang [host]` 处失败：
> `go-bootstrap cannot be installed on linux/arm64`。这是主机架构限制，
> 与本次删包无关；BE12 及需要 golang host 的 profile 用 GHA（x86_64）
> 构建。

- manifest 中无 `smartdns` / `luci-app-smartdns` / `luci-i18n-smartdns-zh-cn`
- 构建日志中 `feeds/packages/net/smartdns` 的 download / compile 次数均为 0
- 主链路包仍在：`luci-app-passwall`、`chinadns-ng`、`dns2socks`、
  `dnsmasq-full`、`sing-box`、`xray-core`

产物 sha256：

```text
aliyun_ap8220_libwrt    8ff36b6827a7d20ef2f6868ae4b188e10219930b5be66d7ef2acb4c6474d88eb
aliyun_ap8220_2g_libwrt dfe30736aaf2777955c5a2c538fd9f3958a74b53d2b72197de16df1b62fd00de
jdcloud_ipq60xx_libwrt  c3b8f73fcf9acc944fc4b18644f61b6a2152288a503d17cafc504bf339f70207
xiaomi_ax3600_libwrt    4416e7b0d26d2e561085bb637af6513a0d466942c967cf26c5af24d48754215b
```

## 风险与回滚

- 不再提供 SmartDNS 功能；PassWall 的 `dns_shunt` 继续使用
  chinadns-ng / sing-box / xray 组合，设备侧现有配置无需改动。
- 若以后需要可选 SmartDNS，应作为独立 profile/fragment 恢复，并确保
  默认镜像不安装、不接管 dnsmasq 上游。
- 回滚：恢复 `compile_base.config` 中的 `luci-app-smartdns=y`，并恢复本次
  删除的补丁与三个函数调用。
