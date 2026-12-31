# 公开 issue / 故障说明

这里只放**明确要公开**、且已经脱敏的内容。`docs/issues/` 是本地内部记录，
已被 `.gitignore` 排除，不会同步到 GitHub。

发布前必须：

- 删除真实 SSID、PSK、BSSID/MAC、内网 IP、设备 UUID、本机路径；
- 用 `<SSID>`、`<BSSID>`、`<PSK>`、`<AP-IP>`、`192.0.2.x` 等占位符；
- 运行 `./tools/check-sensitive.sh` 且无命中；
- 只保留与公开构建仓库相关、可复现的结论，不写现场拓扑和内部计划。

公开文档命名：`YYYY-MM-DD-<topic>.md`。

## 已公开文档

- [mt_wifi 7.6.7.3 安全加固补丁与 RC2 测试结果](2026-12-15-mtwifi-rc2-hardening.md)
  - 附 [9001](patches/9001-mtwifi-sae-lifecycle-hardening.patch) /
    [9002](patches/9002-mtwifi-wps-eapolstart-gate.patch) 补丁
- [mt_wifi 7.6.7.3 v1.1：日志限速与 console 性能验收](2026-12-15-mtwifi-v1.1-log-ratelimit.md)
  - 附 [9004](patches/9004-mtwifi-pmf-notrobust-log-ratelimit.patch) /
    [9005](patches/9005-mtwifi-rate-limit-highfreq-mgmt-logs.patch) 补丁
- [mt_wifi 7.6.7.3 v1.2-rc1 候选与受控 PoC 回归](2026-12-22-mtwifi-v1.2-rc1.md)
  - 附 [9006](patches/9006-mtwifi-ap-single-akm.patch) /
    [9007](patches/9007-mtwifi-ap-no-native-owe.patch) /
    [9008](patches/9008-mtwifi-ap-preserve-foreign-bss.patch) /
    [9009](patches/9009-mtwifi-sae-bound-assoc.patch) 补丁（预发布候选）
- [mt_wifi 7.6.7.3 v1.2-rc2 固件与升级验证](2026-12-25-mtwifi-v1.2-rc2.md)
  - 同步 chasey 25.12、内核 6.12.122、MT7981 firmware 20261117，
    RAX3000M/Me 与 WR30U 六镜像发布（预发布候选）
- [mt_wifi 7.6.7.3 v1.2-rc3 固件与升级验证](2026-12-26-mtwifi-v1.2-rc3.md)
  - 加入 9003 v3（`9010` SAE 回收快路径），保持 9009 严格绑定，
    RAX3000M/Me 与 WR30U 六镜像发布（预发布候选）
- [v1.2-rc3 正式发布前验收 TODO（归档）](2026-12-27-mtwifi-v1.2-rc3-release-todo.md)
  - 提取时的 P0/P1 待办、已完成冻结项与长期安全跟踪项（2026-12-27 快照）
- [mt_wifi 7.6.7.3 v1.3-test 固件与升级验证](2026-12-29-mtwifi-v1.3-test.md)
  - 9011 OWE Transition 边界加固 + 9012 构建固件门禁，
    RAX3000M/Me 四机型测试发布（pre-release）
- [Kismet DEAUTHFLOODSUMMARY 假阳性：QoS Null 被 duplicate fast-path 当作 Deauth 聚合](2026-12-31-kismet-qos-null-false-deauth-summary.md)
  - 802.11 management/data 子类型号码碰撞 + duplicate path 缺少 `packet_management` 判断；定位与回归建议
- [mt_wifi 7.6.7.3 v1.3 final-rc1 灰度发布](2026-12-31-mtwifi-v1.3.md)
  - 9013 ADDBA 拒绝路径 + 9014 BA 日志限速，RAX3000M/Me 4 + WR30U 2 镜像，
    pre-release `mtwifi-sae-accept-v1.3`，四台测试 AP 保留配置升级并进入灰度 soak
