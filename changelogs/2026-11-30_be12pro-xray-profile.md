# 2026-11-30 — BE12 Pro 增加 Xray-only profile

## 新增

```text
wrt_core/compilecfg/tenda_be12_pro_xray.ini
wrt_core/deconfig/tenda_be12_pro_xray.config
wrt_core/deconfig/fragments/xray_only.config
```

fragment 顺序：

```text
proxy,light_apps,tenda_be12_pro_minimal,haproxy,xray_only
```

`xray_only.config` 放在最后，覆盖 `light_apps` 对 xray 的关闭：

```text
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Xray=y
CONFIG_PACKAGE_xray-core=y
# CONFIG_PACKAGE_sing-box is not set
# CONFIG_PACKAGE_luci-app-passwall_INCLUDE_SingBox is not set
```

## 与现有 profile 的关系

```text
tenda_be12_pro_immwrt     PassWall + sing-box
tenda_be12_pro_openclash  OpenClash + meta core
tenda_be12_pro_xray       PassWall + xray-core（本 profile）
```

BE12 Pro 的 sing-box 二进制约 55 MB，xray 约 31 MB，换成 xray 后镜像反而更小。

## 构建与验证

```text
26.11.30_17.57.47_tenda_be12_pro_xray   41M
```

manifest：

```text
luci-app-passwall 26.11.23-r1
xray-core 26.11.9-r1
无 sing-box
```

镜像内确认 `/usr/bin/xray` 存在且可执行（30,052,552 字节），sing-box 不存在。
比 immwrt 版（48M）小 7 MB。

随后刷入 BE12 Pro 实机验收：

```text
build      26.11.30_17.57.47_tenda_be12_pro_xray
版本       ImmortalWrt 25.12-SNAPSHOT r0-dca9468 20261130 180100 - chasey dca94685cd73
内核       6.12.116
配置       保留（58 个）
xray       Xray 26.11.9，可执行
sing-box   不存在
overlay    42.3 MB，剩余 30.4 MB
```

备份：`iCloud/be12pro/backup-BE12Pro-2026-11-30.tar.gz`
固件：`iCloud/be12pro/...-20261130-xray.bin`

## 后续

同日晚些时候按用户要求，BE12 Pro 已恢复为 `tenda_be12_pro_immwrt`
（PassWall + sing-box 1.15.0_alpha15）版本；xray 版仍保留在 release 里备用。
