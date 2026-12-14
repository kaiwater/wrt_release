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
- GPT 复审后有条件允许 `.148` 普通 AP 单机测试。
- `.148` 已刷入 `r0+24-7930dd128d`（镜像 `9a356578…`），`mt_wifi.ko` 含
  `SAE deinit waiting: total=%u` 新代码。
- 首轮测试：
  - WPA3-SAE 首次关联成功；
  - `.149` 作 STA 连续 15 轮快速重连 15/15 成功，4-way 16 次；
  - `wifi reload` 3/3 成功，STA 自动回连；
  - 正常重启后 STA 自动回连；
  - 2.4G WPA2/WPA3 mixed 关联 3/3 成功；
  - 无 Oops/BUG/soft lockup/RCU，`SAE deinit waiting` 0 次；
  - 一次 `status 53` 仍来自 Apple 客户端 `58:b6:23:77:eb:d3` 的旧 PMKID。
- 回滚基线：上游 `b011f5a826` 镜像 `bbada88e…`（已实测可回滚）。
- 观察：`.148` 运行 `/root/accept-soak.sh`，每 5 分钟记录内存/load/Oops/
  RCU/deinit/status53。

## 最终冻结（RC1）

2026-12-14 GPT 最终审计：**9001 + 9002 通过，可冻结**，当前验收范围内
必须修改项为 0。

本轮收尾：

- `sae_cfg_deinit()` 增加 `pSaeCfg/pAd` 早退，覆盖 err2/err3 初始化失败。
- 删除公开的 `sae_request_reclaim_instance()`；APCLI/repeater 的 PMKID
  重连失败只清缓存，不再跨两次加锁回收 SAE 实例。
- `REPEATER_CLIENT_ENTRY` 增加 `sae_auth_gen`；新 SAE 认证开始时清零，
  成功时保存；关联恢复 `rept_PMK` 时同步恢复代次。
- PMKSA 缓存实际被采用时统一把 `sae_auth_gen` 清零（Msg1 两个函数、四个分支）。
- 删除 repeater 路径的 PMK 明文 hex_dump。

源码记录：

```text
fork branch: 25.12-accept-delta -> 242deca1
tag:         mtwifi-sae-accept-rc1 -> 6a6bdb3d
patch:       15 files, +740/-222
```

### RC2 四台部署与测试版 #2

2026-12-15 00:00–00:30 四台全部刷入 RC2：

| 设备 | 镜像 SHA-256 |
|---|---|
| `.148` 256M | `3490c41a…`（test 构建） |
| `.146` 128M | `84c9698b…` |
| `.144` Me 256M | `9e088fef…` |
| `.149` WR30U stock | `5675ab7e…` |

四台版本 `r0+35-3fd6146165`，ko 均含 `SAE deinit waiting: total=`。
`.149` 已恢复为 AP 配置。刷后 SSID/DNS 正常，无 Oops/soft lockup。

`.148` 追加验收：累计 15 轮 WPA3 重连 15/15；300 秒间隔重连 3/3，
DHCP/ping 正常；`SAE deinit waiting` 0。

测试版 #2：

```text
https://github.com/kaiwater/immortalwrt-mt798x-build/releases/tag/test-20261214-sae-accept-2
```

prerelease，附四台 sysupgrade 和 `sha256sums`。

### RC2 跟进上游 419ca3e

chasey 25.12 新增 11 个提交、057–064 共 8 个补丁（GAS/WNM/RRM/
channel-switch、SAE 失败通知、comeback token 索引）。9001/9002 仅刷新
补丁上下文，代码行不变。

- 本地：`25.12-accept-rc2` @ `3fd6146165`
- fork：`25.12-accept-rc2` @ `fb8638b8`
- tag：`mtwifi-sae-accept-rc2`
- `.148`：`r0+35-3fd6146165`，镜像 `3490c41a…`
- 验收：WPA3-SAE 5/5、2.4G mixed 3/3、reload 2/2、重启 1/1，
  无 Oops/soft lockup，`SAE deinit waiting` 0。
- 发布：`mtwifi-sae-accept-rc2`（prerelease，仅 `.148` 镜像）。
- `.146/.144/.149` 继续运行 `7930dd1`。

### RC1 `.148` 验收

- 镜像 `3aa87878…`，版本 `r0+25-16d55e52bc`。
- WPA3-SAE 15 轮重连 15/15；2.4G mixed 5/5；`wifi reload` 3/3；
  正常重启 2/2；无 Oops/BUG/soft lockup/RCU；`SAE deinit waiting` 0。
- 发布：`mtwifi-sae-accept-rc1`（prerelease，仅 `.148` 镜像）。
- `.146/.144/.149` 继续运行 `7930dd1`，作为对照；`.148` 进入 24–48h soak。

## 四台扩大验证

2026-12-14 05:05–05:30 用同一 `25.12-accept-delta` 基线构建并刷入四台：

| 设备 | 镜像 SHA-256 | 版本 |
|---|---|---|
| `.148` 256M | `c490ea46…` | `r0+24-7930dd128d` |
| `.146` 128M | `4c8ef9d0…` | 同上 |
| `.144` Me 256M | `cefe6dde…` | 同上 |
| `.149` WR30U stock | `31be17bc…` | 同上 |

四台 `mt_wifi.ko` 均含 `SAE deinit waiting: total=%u`。`.146/.144/.149`
刷后 SSID/DNS 正常；`.149` 作 STA 对 `.148` 再测 5 轮快速重连 5/5。
`.148` 已切到 set 构建镜像并重新开始 soak。

测试发布：

```text
Build release: https://github.com/kaiwater/immortalwrt-mt798x-build/releases/tag/test-20261214-sae-accept
Source tag:    test-accept-9001-20261214 -> 93ea9a98
```

release 标记为 prerelease，附四台 sysupgrade 和 `sha256sums`。

## 构建注意（已踩坑）

mt_wifi patch 改变后，仅 `make package/.../compile` 不足以保证镜像使用新 ko：
一次 03:36 的镜像虽然日志显示新 commit，rootfs 仍打进了旧的
`kmod-mt_wifi` apk / 旧 `target-dir`。正确流程：

```sh
make package/mtk/drivers/mt_wifi/clean
rm -rf build_dir/target-*/linux-mediatek_filogic/target-dir-* \
       build_dir/target-*/root-mediatek
rm -f bin/targets/mediatek/filogic/packages/kmod-mt_wifi-*.apk
rm -f bin/targets/mediatek/filogic/*rax3000m-256m*squashfs*
make package/mtk/drivers/mt_wifi/compile
make -j6
```

刷机后必须用 `strings mt_wifi.ko | grep "SAE deinit"` 或
`DISTRIB_REVISION` 确认真实代码版本。
- 生命周期测试计划：SAE 新认证 10 次、快速重连 15–30 次、AP/STA 重启、
  关联未完成离开、ACCEPTED 超时、双频/多 BSS、reload、48–72 小时挂机；
  另记录实例创建/释放计数、destroying 数量、重复销毁。

## 已知边界

- PMKIDCache 未引入新全局锁；PMKSA 缓存并发作为独立验收项。
- Repeater 分支的 `auth_gen` 传递尚未补齐（当前验收范围限定普通 AP）。
- `sae_handle_auth()` 与 deinit 的并发仍依赖驱动退出时先停止 MLME 任务；
  若上层顺序无法保证，需要额外加固。
