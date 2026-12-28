# 文档索引

## 流程

- [项目交接 · 里程碑 v1](handoff-2026-12-02-milestone-v1.md) — 入口：项目地图、当前状态、
  决策约束、盘点清单与附录
- [附录 A · 多 Agent 职责分工](handoff-2026-12-02-agent-roles.md) — 「构建 + 跟踪」与
  「调查（按 case）」的范围、共享技能与交接方式
- 附录 B · 调查 case 索引 — 内部 `docs/issues/` 只在本机；公开内容见 [issues-public](issues-public/README.md)
- 附录 C · 发布历史与基线 — `tools/release-baseline.tsv` + `changelogs/`（数据，不是文档）
- [附录 D · 会话交接：构建与跟踪](handoff-2026-12-01-build-and-tracking.md) — 构建体系、
  当前发布进度、上游跟踪与常用命令
- [Git 历史脱敏](git-history-rewrite.md) — 已 push 的敏感信息需要重写历史时的流程与代价
- [固件升级与发布流程](firmware-update-workflow.md) — 上游检查、Lima 构建、iCloud 备份、
  pre-upgrade 门禁、刷机验收、归档、release 与 release-baseline
- [构建加速与缓存复用](build-acceleration.md) — dl/镜像预热、ccache、build_dir 保留、
  debug/config_preview、断点续编、并行度与代理注意事项


## 设备与功能

- [Xiaomi AX6000 NSS-EDMA 轻合并](../auto/xiaomi_ax6000_nss_edma/README.md) —
  上游 `kuncy7/openwrt-nss-edma` 的构建支持，不保存源码树
- [BE12 Pro 适配 OpenWrt mainline 的经验](be12-openwrt-mainline-adaptation.md) —
  切源 profile、debug `make defconfig`、mainline 兼容排查与回填清单
- [OpenClash 与 IoT LAN 隔离](openclash-iot-isolation.md) — 黑名单方式让 IoT 网段绕过
  OpenClash 代理与 DNS hijack，含新设备接入 checklist
- [ksmbd 快速设置](ksmbd-quickstart.md) — 内核模式 SMB 的 LuCI 路径、账号、共享与排错
- [SMB 发现依赖](smb-discovery-deps.md)
- [软件包清单](package-inventory.md)
- [mt_wifi 7.6.7.3 v1.2-rc1 候选与受控 PoC 回归](issues-public/2026-12-22-mtwifi-v1.2-rc1.md)
  — 9006–9009 预发布候选、两台设备升级与安全回归结果
- [mt_wifi 7.6.7.3 v1.2-rc2 固件与升级验证](issues-public/2026-12-25-mtwifi-v1.2-rc2.md)
  — 同步 chasey 25.12、内核 6.12.122、MT7981 firmware 20261117、六镜像发布
- [mt_wifi 7.6.7.3 v1.2-rc3 固件与升级验证](issues-public/2026-12-26-mtwifi-v1.2-rc3.md)
  — 加入 9003 v3（`9010` SAE 回收快路径）、保持 9009 严格绑定、六镜像发布
- [mt_wifi 7.6.7.3 v1.2-rc3 正式发布前验收 TODO（归档）](issues-public/2026-12-27-mtwifi-v1.2-rc3-release-todo.md)
  — 提取时的 P0/P1 待办、已完成冻结项与长期安全跟踪项
- [mt_wifi 7.6.7.3 v1.3-test 固件与升级验证](issues-public/2026-12-29-mtwifi-v1.3-test.md)
  — 9011 OWE Transition 边界加固、9012 构建固件门禁、RAX3000M/Me 四机型测试

## 其它

- `api/`：接口与脚本说明
- `issues/`：内部调查 case，只在本机；公开内容放 `issues-public/`
- `proposals/`：方案草案
