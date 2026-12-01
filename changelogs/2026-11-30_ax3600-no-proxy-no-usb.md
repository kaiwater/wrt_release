# 2026-11-30 — AX3600：PassWall 双核心（xray + sing-box）

## 结论

AX3600 是 512M RAM、256M flash 的独立 profile，硬件没有 USB。空间足够同时
放 xray 和 sing-box，因此不再拆两个 profile，改为单 profile 双核心。

## 配置

```text
xiaomi_ax3600_libwrt
fragments: nss,nss_mem_512m,proxy,light_apps,ax3600_no_usb,xray_core
```

- `proxy`：PassWall
- `xray_core`：xray-core（保留 sing-box）
- `ax3600_no_usb`：去掉 USB / 外置存储包

## 说明

- 之前临时加的 `xiaomi_ax3600_xray` 单独 profile 已删除
- AX6600 / AP8220 / RAX3000M-256M 也都是 xray + sing-box 双核心，保持一致
- BE12 Pro 仍保留 immwrt（sing-box）与 xray 两个独立 profile

## 生效方式

下次重编 AX3600 时生效。
