# 上游 chasey 042–056 覆盖评估与切换决定

日期：2026-12-13
上游：`chasey-dev/immortalwrt-mt798x-rebase` `25.12` HEAD `b011f5a826`
本地旧基线：`974dbf4404` + 我们的 9001–9021

## 结论

GPT 对照两份全量 patch（上游 042–056、我们的 v5）后结论：

- **以上游 042–056 为新基线，停止维护整套 900x。**
- `.148` 先测上游原版 042–056，暂缓刷 v5。
- v5 保留为独立对照，不进入发布路径。

原因：上游覆盖更完整，并且多了 048–050、052、056 等我们未覆盖的问题；043/044/047/051/054/055 的状态机处理普遍比我们的对应实现更贴合原厂代码。

## 覆盖关系

| 我们的补丁 | 上游对应 | 结论 |
|---|---|---|
| 9001 / 9001v2 WPS | 044 | 上游覆盖并扩展（状态保存/回滚） |
| 9002 / 9002v2 PMF category | 053 | 上游覆盖，含边界检查 |
| 9003 / 9003v2 OWE | 046 AP + STA | 上游明显更完整 |
| 9004 / 9004c / 9010 RNG | 042 | 上游完整覆盖四个文件 |
| 9005a/b PMK 元数据 | 043/044/047 | 上游部分覆盖；我们的 pmk_valid 更严格但未采用 |
| 9005c PMK 写入 | 043/044 | 上游以关联状态回滚处理 |
| 9005d PMKSA | 043/047 | 上游 is_sae/PMK 匹配更完整 |
| 9005e 4-way gate | 043/045 | 上游以 PMK 非零 + 角色/MIC 处理 |
| 9006a/b SAE 关联 | 047 | 上游 `sae_authenticated` + PMKSA 类型更完整 |
| 9006c SAE 删除 | 055 | 上游删除/过期策略不同，但覆盖目标 |
| 9007 EAPOL role | 045 | 上游更完整（MIC、长度、请求计数） |
| 9008 / 9008v2/v3 PMF teardown | 054 | 上游使用 SA Query，优于我们的直接拒绝 |
| 9009 / 9009v2 A4 | 051 | 上游拒绝冲突帧并延迟 proxy learning |
| 9014 auth_gen | 047/055 | 上游用认证标志/PMKSA 绑定，替代我们的代次方案 |
| 9016/9017 timer/PMKID | 055 | 上游用 SAE 过期/延迟清理，避免新增 destroying 状态 |

上游额外覆盖：

- 048 RX fragment buffer lifetime
- 049 FT events / RSN lengths
- 050 WNM notification validation
- 052 AP broadcast isolation
- 056 IAPP after port authorization

## 本地 rebase

fork 分支 `25.12-upstream-security`（与 Lima 构建树完全一致）：

```text
6f52f74ec1  local: 256M board support, uboot, dropbear and 8001 temperature proc
b011f5a826  mtk: mt_wifi: defer IAPP updates until port authorization
```

tag：

- `upstream-security-20261213` → `6f52f74ec1`
- `r2-r3-v5-archive` → `0ee21a34`（v5 封存）

本地树 SHA `479ec8906b95acf5893eb9941e759669d6522d59`，与 fork 分支一致。

保留的本地非安全改动：

- RAX3000M 256M / RAX3000Me 256M 的 filogic/uboot/DTS
- dropbear 0009–0012
- `8001-add-temperature-proc.patch`（原本地 042，先改 057，最终用 8001 与上游编号分开）
- 构建脚本/defconfig 不变

## v5 的状态

- 本地 v5 镜像已编译（21:44），但**未刷入**。
- fork `25.12-R2` 保留 v3/v5 记录，tag `r2-r3-v5-archive`；v5 作为对照分支，不再推进。
- 四台设备当前 R3 镜像不含 v5/9016/9017。

## 当前使用范围

- 安全补丁：**100% chasey 上游 042–056**。
- 本地 9001–9021 / v5：**0%**，仅归档在 fork `25.12-R2` 和 tag `r2-r3-v5-archive`。
- 仍在使用的本地改动：256M 板级 DTS/uboot、dropbear 0009–0012、
  `8001-add-temperature-proc.patch`、构建脚本。

## .148 上游镜像实测（2026-12-13 22:10–22:30）

镜像 `3c90f1dd…`，版本 `r22+1-b011f5a826`，`mt_wifi.ko` `c692c8a2…`。

| 项目 | 结果 |
|---|---|
| 16 个上游 patch 应用 + 编译 | 通过 |
| 双频 4 SSID / DNS / OpenClash / DAT | 正常 |
| `wifi reload` | 4 SSID 全部恢复，无 Oops |
| 重启 | 正常回连，5G HE160 恢复 |
| WPA3-SAE 冷启动首连（.149 STA） | 一次成功，DHCP + ping 正常 |
| 连续 3 轮 STA down/up | 全部一次成功，4-way 正常 |
| Oops / BUG / panic / soft lockup | 无 |

关于首次观察到的 `invalid status code(53)`：复查日志确认来源是 Apple 客户端
`58:b6:23:77:eb:d3`，不是测试 STA。AP 重启后客户端携带旧 PMKID 关联被以
status 53（Invalid PMKID）拒绝，随后客户端回退完整 SAE 并重新连上。属于
AP 重启后的正常 PMKSA 失效回退，不作为上游 047/055 缺陷。

## 下一步

1. 四台已统一到同一基线镜像，见 `2026-12-13-mtwifi-upstream-r4-rollout.md`。
2. `.148` 继续挂机观察（`/root/up-soak.log` 每 5 分钟记录内存/load/Oops/RCU）。
3. 上游 055 的 SAE 回调删除路径继续结合实机观察；只有出现卡死/timer 异常时才补 v5 的 destroying 方案。
