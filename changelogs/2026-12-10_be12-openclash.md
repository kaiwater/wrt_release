# 2026-12-10 BE12 Pro OpenClash 版（不含 PassWall）

## 内容

BE12 Pro 的 OpenClash-only profile，复用 `tenda_be12_pro_openclash`：

- 带：`luci-app-openclash 0.48.002`、`dnsmasq-full 2.93-r4`
- 不带：PassWall、haproxy、chinadns-ng、dns2socks、ipt2socks、microsocks、
  xray-core、sing-box
- rootfs 内含 `/etc/openclash/core/clash_meta`、`Country.mmdb`、
  `GeoSite.dat` 和中文翻译 `openclash.zh-cn.lmo`
- 包数：431

## 构建

- 源码：`r38781-c26fdc11bc`（chasey `c26fdc11bce86eb510b4e82014f152e47eaf83ff`）
- Kernel：6.12.118
- 镜像 sha256：
  `bb13d2765794bf0e85ae210643856b2e3152cf19c631d983ed613d659eb0514f`

第一次构建在 `mwctl` 因旧内核头路径（6.12.116 vs 6.12.118）失败；清理
`build_dir/.../mwctl` 后用 `make -j6` 在原树续编完成。因此 rootfs 的
`/etc/openwrt_release` 只带 revision，没有 `DISTRIB_BUILD_ID`；release tag
按 build.sh 启动时间 `26.12.09_23.14.56` 命名。

## 验证

- manifest 逐项核对：OpenClash / dnsmasq-full 在，PassWall / haproxy /
  chinadns / xray / sing-box 均不在
- squashfs 内确认 meta core、Country.mmdb、GeoSite、中文翻译存在
- **未实机刷入**；本次只做镜像内容验收

## 说明

- OpenClash 不使用 chinadns-ng / dns2socks，DNS 走 dnsmasq-full + meta core
- 与 PassWall 版共用同一上游 c26fdc11，但 profile 的包集合完全不同
