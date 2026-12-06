# 2026-12-07 AX3600 补编与发布

## 背景

2026-12-06 的批量重建只覆盖了 AP8220 1G/2G 和 AX6600，漏掉了 Xiaomi AX3600。
AX3600 仍停在 `20261202`（`7c3dc56aa4`），需要补到同一上游节点。

## 变更

- 上游：`LiBwrt/LibWrt` 25.12-nss @ `4923bfe4d1a6`
- 内核：6.12.118
- 保持 AX3600 专用 profile：NSS 512M 内存档、无 USB（`ax3600_no_usb`）、
  PassWall + xray/sing-box
- dnsmasq 2.93-r4，与 2026-12-06 三个 profile 相同的 15 个安全补丁
  （CVE-2026-93006/93007/93008/93009/93011、CNVD-C-2026-590208 等）

## 验证

- build id：`26.12.07_00.14.45_xiaomi_ax3600_libwrt`
- 启动正常，三个 radio 均 up，配置保留
- PassWall 选中的节点可启动；服务起来后 DNS 返回正常公网地址
- 刷机前配置已备份到 iCloud

## 产物

- `artifacts/xiaomi_ax3600_libwrt/...-xiaomi_ax3600-squashfs-sysupgrade.bin`
  （sha256 `6af0d626cdce58ccdbc18a8bb73b2fe63db01434daabeca7f4b0b1dd109ab308`）
- GitHub Release 资产：sysupgrade、manifest、version.buildinfo、sha256sums

## 后续

- 暂无；AX3600 与其余设备已处于同一上游 commit
