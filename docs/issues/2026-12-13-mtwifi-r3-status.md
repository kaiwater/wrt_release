# mt_wifi R3 状态（2026-12-13）

分支：`25.12-R2`（R3 增量叠加在 R2 上），当前 HEAD `45c7fe0`。
R2 已在 `.148` 单机验证；R3 只做低风险收尾，不改变 R2 认证主路径。

## 已合入

| 补丁 | 内容 | 状态 |
|---|---|---|
| 9001v2 | WPS 禁用策略覆盖所有 WSC 编译分支 | 已合入 R2 |
| 9002v2 | ACTION 分发前丢弃 category MSB=1 的 return frame | 已合入 |
| 9007 | EAPOL KeyAck 角色一致性检查 + 5s 日志限速 | 已合入 R2 |
| 9010 | `crypt_biginteger.c` / `bn_lib.c` 的本地 LFSR 改为 `get_random_u8()` | 已合入 |
| 9009v2 | A4 Addr4 迁移要求发送方已授权；已关联/已授权的接收方跳过删除和代理更新 | 已合入 |
| 9008v2 | PMF + 已授权客户端的跨 BSS/band auth 拒绝，不删除；非 PMF 保留原漫游语义 | 已合入 |
| 9014 | SAE 消费要求非零 `auth_gen` 且精确匹配 | 已合入 |

## 9008v2 的取舍

用户确认双频切换不是刚需，PMF 漫游允许 deauth 后重新 4-way，安全优先。

- PMF + `PortSecured`：跨 band / BSSID 不匹配的 Authentication 直接拒绝，不删除条目；
- 非 PMF：保留原来的 `MacTableDeleteEntry` 漫游语义；
- 失败分支设置 `status_code = MLME_UNSPECIFY_FAIL`。

因此 9008v2 关闭的是“PMF 客户端被跨 BSS auth 删除”的问题；代价是 PMF 客户端跨 BSS/band 需要重新认证。完整的 SA Query / FT / MBO 语义仍留到后续版本。

## 暂缓

### 9006 SAE 定时器生命周期

`delete_sae_instance_nolock()` 当前在 `sae_cfg_lock` 内调用 `RTMPReleaseTimer()`。
底层 `__RTMP_OS_Del_Timer()` 只检查 `timer_pending()`，不能证明回调已经结束。

本轮保留现状并记录，不直接调整锁顺序。下一轮建议：

1. 锁内标记实例为 destroying，阻止新引用和复用；
2. 锁外同步等待定时器/异步任务退出；
3. 锁内确认对象归属后完成回收；
4. 覆盖“定时器回调自身发起删除”的重入路径。

### A4 / MWDS 完整状态

9009v2 已做保守保护：

- A4 Addr4 迁移要求发送方 `SST_ASSOC + PortSecured`；
- 接收方 `pMovedEntry` 已关联且端口已授权时，跳过删除、离线通知和 `a4_proxy_update()`；
- PMF 条件保留，但不再作为唯一判断。

仍未完整处理：

- 已失效旧条目的 A4 迁移判定；
- `a4_proxy_update()` 与 MAC 表的完整一致性；
- MWDS=on 构建的角色/端口状态。

当前 fleet `MWDS=n`、普通 AP 不进入 A4，风险受限；MWDS/Mesh 构建需单独回归。

### 9015 SAE timer（设计已审，未实施）

GPT 结论：不能只把 `RTMPReleaseTimer()` 移到锁外。

需要：

- `SAE_INSTANCE` 增加独立 `destroying` 状态，不能复用 `consumed`；
- Begin（锁内取得唯一销毁权）→ Quiesce（锁外停定时器/确认异步退出）→ Finalize（锁内复核 valid/destroying/身份/代次）三阶段；
- `sae_auth_retransmit()`、`sae_check_big_sync()`、`sae_set_retransmit_timer()` 必须一起处理，禁止回调同步等待自身；
- 表满回收、`sae_cfg_deinit()` 也要遵守同一销毁协议；
- 底层 `RTMPReleaseTimer()`/timer queue 的同步保证需要单独确认。

本轮不实施，留作独立生命周期补丁。


## 实机验证（.148）

R3 镜像（含 9009v2）：

```text
sha256  b57dd5f60223ab45153998dc31faff803c6492843a7d6281502776377abd6f06
mt_wifi.ko 8c9ca13a4f22cb3657607af3f8203f1fd7b2864321f5d7110b2a8b57df3b5246
版本 r0-e773c38 20261213 142020（r0+10-5636de09df）
```

结果：

| 项目 | 结果 |
|---|---|
| WPA3-SAE 客户端接入 | 通过 |
| WPA3-SAE 断线重连 | 通过，deauth 后重新 4-way |
| 客户端数据面 | 通过，`apclix0` DHCP + ping AP |
| 双频 4 SSID | 通过 |
| DNS / OpenClash | 通过 |
| DAT 配置 | 与 R2 前一致 |
| 内核异常 | 无 Oops/BUG/panic |
| R2/R3 错误日志 | 无 `PMK is not valid` / `OWE DH` 丢弃 |
| GTK Rekey | 4 小时运行，多客户端经历 3+ 轮 rekey，KeyId 1/2 交替，客户端未掉线 |

未覆盖：9008v2 的 PMF 跨 BSS/band 异常 auth 实网用例、9009v2 的 A4/MWDS 用例（当前无对应配置）。

9009v2 合入后的最终镜像再次做了 WPA3-SAE 接入与数据面验证，正常；A4 路径本身在当前 fleet 不可达，按源码/编译验证。

## 回归边界


R3 不改变 WPA2/WPA3 4-way 主路径，但 9014 会改变 SAE 实例消费条件，必须验证：

- WPA3-SAE 首次连接；
- WPA3-SAE 断开重连；
- WPA2/WPA3 mixed；
- 双频切换；
- GTK rekey；
- Wi-Fi reload。

`.148` 保持 R2 观察；R3 镜像先在单台验证，不推广到其他三台。
