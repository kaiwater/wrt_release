# mt_wifi 上游 042–056 之上的正式验收增量（9001/9002）

日期：2026-12-14
基线：chasey `25.12` `b011f5a826`（042–056）
本地分支：`25.12-accept-delta`（基于 `25.12-upstream-security`）
范围：SAE 实例/timer 所有权、PMKID 快照、认证代次；WPS EAPOL-Start 门禁

## 背景

四台设备已在 `b011f5a826` 上稳定运行。GPT 对照 v5 后确认上游仍缺
生命周期/所有权类加固，因此只补 9016/9017/9014 三项，不再恢复 9005
的 PMK 元数据。P4（通用 MacTableDeleteEntry 清理）暂缓。

## 补丁

| 文件 | 内容 |
|---|---|
| `9001-mtwifi-sae-lifecycle-hardening.patch` | 14 文件，+756/−213 |
| `9002-mtwifi-wps-eapolstart-gate.patch` | `WscEAPOLStartAction()` 在 `WSC_DISABLE` 时不再置 `bWscCapable` |

9001 覆盖：

- `RTMPShutdownTimer()`（`del_timer_sync`，非 GPL `timer_shutdown_sync`）
- `destroying` 三态：0 正常 / 1 已请求回收 / 2 回收中
- 回调与 periodic timer 只 mark；进程上下文 `sae_handle_auth()` 入口
  reap（budget 2）、表满兜底、deinit 排空
- APCLI/Repeater 周期监控改为 `sae_request_reclaim_instance()`；sta.c
  批量清理循环持锁原地 mark
- PMKID 在 ACCEPTED 前预计算，state/timestamp/pmkid 锁内发布
- `sae_handle_auth()` 返回 PMK/PMKID/gen/connect_type 完整快照
- 047 关联校验改用锁内 `sae_get_pmk_for_assoc()` + 代次一致 + PMK 相等
- 044 关联回滚保存/恢复 `sae_auth_gen`；PMKSA 分支清零
- Msg4/deauth 按代次消费；`delete_saeinstance_entry()` 要求 wdev+非零代次
- `sae_cfg_deinit()` 先置 `shutting_down`，等待 `total_ins==0` 后再释放
  big integer pool

## 审计过程

1. GPT 设计评审：有条件通过，要求区分“请求回收/执行销毁”，并指出
   `MacTableMaintenance()` 位于 MLME periodic timer。
2. 第一版代码审计：4 个阻断项 + 6 个需改项。
   - B1 APCLI/repeater periodic timer 仍直接同步删除
   - B2 `same_mac_ins`/表满回收的候选选择不在同一锁内；`create_sae_instance()`
     可能回收调用方保存的旧指针
   - B3 成功出口快照不一致；AP 二次 getter 取 PMKID；PMKID 失败仍发布 ACCEPTED
   - B4 deinit 未真正等待销毁完成
3. 复审结论：**有条件通过，允许进入 `.148` 普通 AP 单机测试**。
   - 已关闭：B1、B3、M1、M2、M3、M5、M6、9002。
   - 本轮继续修正：B2 候选选择与销毁所有权放入同一临界区、反向链接校验、
     `sae_sm_step()` same_mac 清理；B4 create 入口锁内复核 `shutting_down`、
     deinit 锁内读取排空状态；R3 取消普通 create 的无条件全量 reap。
   - 仍待正式冻结前处理：init 失败路径的通用 timer release 顺序验证（err3）、
     APCLI/repeater 的精确代次回收（R1）、repeater gen 传递（M4）。

## 验证状态

- `clean` + `prepare` + 编译通过（AP/STA/APCLI 同一构建）。
- GPT 复审后有条件允许 `.148` 普通 AP 单机测试；镜像构建中/待刷机。
- 回滚基线：当前 `.148` 的上游 `b011f5a826` 镜像。
- 生命周期测试计划：SAE 新认证 10 次、快速重连 15–30 次、AP/STA 重启、
  关联未完成离开、ACCEPTED 超时、双频/多 BSS、reload、48–72 小时挂机；
  另记录实例创建/释放计数、destroying 数量、重复销毁。

## 已知边界

- PMKIDCache 未引入新全局锁；PMKSA 缓存并发作为独立验收项。
- Repeater 分支的 `auth_gen` 传递尚未补齐（当前验收范围限定普通 AP）。
- `sae_handle_auth()` 与 deinit 的并发仍依赖驱动退出时先停止 MLME 任务；
  若上层顺序无法保证，需要额外加固。
