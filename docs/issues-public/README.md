# 公开 issue / 故障说明

这里只放**明确要公开**、且已经脱敏的内容。`docs/issues/` 是本地内部记录，
已被 `.gitignore` 排除，不会同步到 GitHub。

发布前必须：

- 删除真实 SSID、PSK、BSSID/MAC、内网 IP、设备 UUID、本机路径；
- 用 `<SSID>`、`<BSSID>`、`<PSK>`、`<AP-IP>`、`192.0.2.x` 等占位符；
- 运行 `./tools/check-sensitive.sh` 且无命中；
- 只保留与公开构建仓库相关、可复现的结论，不写现场拓扑和内部计划。

公开文档命名：`YYYY-MM-DD-<topic>.md`。
