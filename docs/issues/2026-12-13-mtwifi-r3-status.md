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
| 9009 | A4 Addr4 路径不删除 PMF 客户端 | 已合入 |
| 9014 | SAE 消费要求非零 `auth_gen` 且精确匹配 | 已合入 |

## 暂缓

### 9008 跨 BSS Authentication 删除

草案：`patches/2026-12-13-mtwifi-saenguine/9008-mtwifi-cross-bss-auth-no-delete.patch`

暂缓原因：

- 直接把跨 band / BSSID 不匹配分支改成 `goto auth_failure`，会阻止正常双频切换、跨 BSSID roaming、FT/MBO 认证；
- 该路径同时承担“客户端已移动到另一个 BSS”的正常清理；
- 正确修复需要区分“已授权的 PMF 客户端收到异常 auth”和“正常漫游的新认证”，并对前者使用 SA Query，而不是简单不删除；
- 本轮没有独立验证 FT/MBO/Band Steering，不纳入生产候选。

下一轮设计要点：

1. 对 PMF + PortSecured 的既有条目，跨 BSS/band auth 先触发 SA Query，不立即删除；
2. SA Query 失败或超时后才清理；
3. 非 PMF 客户端保留现有漫游清理语义；
4. 覆盖 2.4G↔5G、跨 BSSID、FT、MBO/Band Steering 回归。

### 9006 SAE 定时器生命周期

`delete_sae_instance_nolock()` 当前在 `sae_cfg_lock` 内调用 `RTMPReleaseTimer()`。
底层 `__RTMP_OS_Del_Timer()` 只检查 `timer_pending()`，不能证明回调已经结束。

本轮保留现状并记录，不直接调整锁顺序。下一轮建议：

1. 锁内标记实例为 destroying，阻止新引用和复用；
2. 锁外同步等待定时器/异步任务退出；
3. 锁内确认对象归属后完成回收；
4. 覆盖“定时器回调自身发起删除”的重入路径。

### A4 / MWDS 完整状态

9009 只阻止 PMF 客户端被 Addr4 路径删除，未完整处理：

- `a4_proxy_update()` 后的代理表一致性；
- 非 PMF 客户端的 A4 迁移语义；
- MWDS=on 构建的角色/端口状态。

当前 fleet `MWDS=n`、普通 AP 不进入 A4，风险受限；MWDS/Mesh 构建需单独回归。

## 回归边界

R3 不改变 WPA2/WPA3 4-way 主路径，但 9014 会改变 SAE 实例消费条件，必须验证：

- WPA3-SAE 首次连接；
- WPA3-SAE 断开重连；
- WPA2/WPA3 mixed；
- 双频切换；
- GTK rekey；
- Wi-Fi reload。

`.148` 保持 R2 观察；R3 镜像先在单台验证，不推广到其他三台。
