# 2026-12-02 — 重建后全量重编与发布（含 CN ch14 修复）

## 上游

```text
LibWrt 25.12-nss           7c3dc56aa4
chasey 25.12-dev-wifi7     dca94685cd73
```

## 构建

```text
26.12.02_15.02.26_jdcloud_ipq60xx_libwrt   AX6600   6.12.118
26.12.02_16.04.57_aliyun_ap8220_libwrt     AP8220   6.12.118
26.12.02_16.24.27_xiaomi_ax3600_libwrt     AX3600   6.12.118
26.12.02_16.41.34_tenda_be12_pro_immwrt    BE12     6.12.116
```

本次带上 `991-ath11k-regd-sanitize.patch`：

- 源码、`reg.o`、`ath11k.ko` 均已确认包含 `ath11k_reg_sanitize_regd`
- CN 的 2.4G regd 不再包含 2474–2494 MHz（ch14）规则
- `iw phy phy1 info` 里 2484 MHz 仍会列出，但状态是 `disabled`；验收标准是
  “regd 无 2474 且 ACS 不选 14”，不是“列表里没有 2484”

构建前清理了 `mac80211` / `backports` 的 build_dir、staging 包和 stamp，
否则 prepared 状态不会重新打补丁。

## 刷机验收

```text
AX6600 P1/P2   build id、内核、配置数、ksmbd、无线正常；P1 2.4G ACS 选 6
AP8220 P1/P3   build id、内核、配置数、ksmbd、12 个无线接口；P2 留到 00:30
AX3600         build id、内核、配置数、7 个无线接口；无 USB 包
BE12 Pro       build id、内核、2.4G 多 SSID、5G 80 MHz、client/AP 接口正常
```

## 发布

```text
26.12.02_15.02.26_jdcloud_ipq60xx_libwrt
26.12.02_16.04.57_aliyun_ap8220_libwrt
26.12.02_16.24.27_xiaomi_ax3600_libwrt
26.12.02_16.41.34_tenda_be12_pro_immwrt
```

资产：squashfs sysupgrade、manifest、SHA256SUMS。
`tools/release-baseline.tsv` 已补对应上游 commit。

iCloud 归档（同名 + 日期）：

```text
ax6600/firmware-AX6600-20261202-ch14-fixed.bin
ap8220/libwrt-...-aliyun_ap8220-squashfs-sysupgrade-20261202.bin
ax3600/libwrt-...-xiaomi_ax3600-squashfs-sysupgrade-20261202.bin
be12pro/immortalwrt-...-tenda_be12-pro-squashfs-sysupgrade-20261202-immwrt.bin
```

## 备注

- AP8220-P2 由 00:30 的独立任务处理，使用同一镜像
- 后续发布仍然需要先刷机验收；本次是重建仓库后的首次全量发布
