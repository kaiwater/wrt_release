# mt_wifi v3 整体 patch 代码审计（GPT）

日期：2026-12-13
附件：`patches/2026-12-13-mtwifi-saenguine/r2-r3-overall-v3.patch`（R1 基线 `3cdbcd9` → 当前）
归档：tag `r3-v3-audited-20261213` @ `eafa14ee`
范围：21 文件，604 insertions / 100 deletions，约 1289 行。

## 结论

- **v3 可作为当前阶段的回归测试基线冻结**。
- 9009v2 本轮修正通过：`bA4SenderOK` 四处生效，A4 删除/离线通知/PPE 删除/`a4_proxy_update()` 使用同一门禁；控制面未被整体拒绝。
- 9015 已从构建树移除；上一版 destroying 状态、延迟回收、PMK 返回等问题不再适用。
- **不建议标记为“安全修复全部完成”**。9006c 的 SAE timer 生命周期仍是正式安全验收阻断项；9005 EAP success 来源确认是条件性 TODO。

## 审计结论表

| 项目 | 结论 | 说明 |
|---|---|---|
| 9015 timer / 实例回收 | 已移除 | 不再进入当前基线 |
| 9009v2 A4 门禁 | 🟢 通过 | 发送方四类副作用统一受 `bA4SenderOK` 保护 |
| 9008v2 PMF 跨 BSS | 🟠 需改 | 策略正确；拒绝前 TWT/NoDataIdleCount 副作用应前移 |
| 9005 PMK 生命周期 | 🟠 需改 | EAP success 分支未确认 BSS PMK 已有效提交；WPS/802.1X 场景条件性 |
| 9006c SAE timer | 🔴 阻断正式验收 | 原厂 `RTMPReleaseTimer()` 仍以 `timer_pending()` 决定是否同步；删除路径扩大后不能直接归为遗留风险 |
| 9014 非零代次 | 🟢 可保留 | 两个 4-way 调用点正确；STA 生产者代次仍需补齐 |

## 9006c 遗留风险

- `MacTableDeleteEntry()` 新增正常客户端删除时的 SAE 清理入口；
- `delete_saeinstance_entry()` / `delete_sae_instance()` 仍可能在持有 `sae_cfg_lock` 时进入 timer 释放路径；
- `RTMPReleaseTimer()` 底层只在 `timer_pending()` 为真时 `del_timer_sync()`，不能证明回调已退出；
- 需要独立 9016/9017 级补丁：真正同步停止 timer、deinit 排空、回收所有权与 getter 生命周期。

## 9005 条件性 TODO

- `ap/ap_sec.c` EAP success 分支从 BSS PMK 复制后直接 `sec_pmk_commit()`，缺少源 PMK 有效性检查；
- 如果正式启用 WPS/802.1X，应在对应功能验收前关闭；
- 当前 fleet 若只运行 WPA2-PSK / WPA3-SAE 且 WPS/802.1X 关闭，可作为条件性记录。

## 当前部署状态

四台设备（`.148/.146/.144/.149`）运行的是 20:30 的 R3 镜像：

- 含 9008v2、旧版 9009v2（无 `bA4SenderOK`）、9014、9001v2/9002v2/9007/9010；
- **不含 9015**；
- A4/MWDS 路径在当前 fleet（MWDS=n、普通 AP）不可达，因此 9009v2 的发送方门禁差异不构成现场功能差异；
- v3 的 9009v2 修正已进入 fork，但尚未重新出镜像/重刷四台。

## 分支

```text
25.12-R2 HEAD eafa14e
tag r3-v3-audited-20261213
```

## 建议下一步

1. 不要把 9015 重新塞回 R3；单独立项做 9016/9017（timer 同步 + 回收/getter 生命周期）。
2. 9008v2 的 PMF 检查前移作为小修，可在下一轮和 9006 一起做。
3. 9005 EAP success 源校验按 WPS/802.1X 是否启用决定优先级。
4. 当前四台保持 R3 观察；是否重刷 v3 由 A4 是否启用决定。
