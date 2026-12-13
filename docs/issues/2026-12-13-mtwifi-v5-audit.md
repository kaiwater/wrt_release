# mt_wifi v5 全量代码审计与 .148 测试

日期：2026-12-13
附件：`patches/2026-12-13-mtwifi-saenguine/r2-r3-overall-v5.patch`（R1 基线 `3cdbcd9` → 当前）
归档：fork `25.12-R2` @ `0ee21a34`，tag `r2-r3-v5-archive`；详见
`patches/2026-12-13-mtwifi-saenguine/ARCHIVE.md`
GPT 结论：**v5 重排门禁修正通过，可以进入 `.148` 单机测试；暂不扩大三台。**

## 审计结论

| 项目 | 结论 |
|---|---|
| 9016 `del_timer_sync` + destroying | 🟢 通过（当前直接 timer callback 构建） |
| 9017 锁内 PMKID getter / auth 成功出口 | 🟢 通过 |
| 9008v3 PMF 检查前移 | 🟢 通过，TWT/idle 副作用已消除 |
| 9005 EAP success 源校验 / MAP_R3 / STA | 🟢 通过，特殊路径继续跟踪 |
| 9009v2 A4 门禁 | 🟢 通过 |
| 9014 非零代次 | 🟢 可保留 |

## 9016 的关键约束

`timer_shutdown_sync()` 是 GPL-only，`mt_wifi` 专有模块不能链接，因此改用非 GPL 的 `del_timer_sync()`：

- Begin：锁内置 `destroying=2`，取得唯一销毁权；
- Quiesce：锁外 `del_timer_sync()`，等待回调退出；
- Finalize：锁内复核 valid/destroying/身份/auth_gen；
- `sae_set_retransmit_timer()` 在 `sae_cfg_lock` 内检查 `valid`、`destroying` 和 parent 后再 `RTMPSetTimer`，阻止等待期间重排；
- `sae_check_big_sync()` 只标记 `destroying=1`，不在回调内同步删除。

仍保留的边界：

- `RTMP_TIMER_TASK_SUPPORT` 异步 timer task 构建需单独确认已出队任务完成；
- `sae_cfg_deinit()` 对正在销毁实例的排空仍需后续确认；
- 槽位复用后的旧引用安全性尚未完整证明。

## 本轮补丁

```text
9016-9021-mtwifi-sae-a4-pmf-pmk.patch
```

包含 9016（timer）、9017（PMKID/getter/auth exit）、9008v3（PMF 前移）、9005（EAP/MAP_R3/STA）。

本地构建树提交：

```text
3304ab5 mt_wifi: 9016-9021 SAE lifecycle, A4, PMF and PMK fixes
```

fork：

```text
25.12-R2 HEAD 0ee21a3
```

## 部署状态

- `.146/.144/.149`：保持 R3 v3 镜像，不含 9016/9017。
- `.148`：即将刷入 v5 测试镜像；成功后再决定是否推广。
- 回滚：`.148` R3 前配置在 `OpenWrt-Backups/2026-12-13-mtwifi-test-r2-148/`；R3 镜像 `r3b-256m.itb` 可回滚。

## `.148` 重点观察

- WPA3-SAE 首次连接、反复正常重连；
- PMKSA 缓存重连；
- Wi-Fi reload、正常重启；
- 长时间运行后的内存、RCU stall、soft lockup、内核异常；
- GTK rekey 和客户端休眠后重认证。
