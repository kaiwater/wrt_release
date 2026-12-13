# mt_wifi R2 认证状态设计（GPT 协作稿）

状态：设计已对齐，按此实现；实现后需回传 diff 给 GPT review。
基线：R1 `58d1943`，tag `r1-driver-baseline`。
原则：只谈防御性状态与代码，不复述利用步骤。

## 1. 9005：PMK 生命周期

### 字段（`SECURITY_CONFIG`，`sec_cmm.h:400` 附近）

```c
BOOLEAN pmk_valid;
UINT8   pmk_len;
UINT8   pmk_source;
UINT32  pmk_gen;
```

来源枚举：`NONE / PSK / SAE / PMKSA / DOT1X / OWE / FT / DPP`。

注意：`SECURITY_CONFIG` 同时用于 BSS 和客户端条目，BSS 配置密钥存在不等于客户端已认证；不能把 BSS 有效性直接继承为客户端有效性。

### Helper（`security/cmm_sec.c`，声明在内部安全头）

```c
BOOLEAN sec_pmk_set(struct _SECURITY_CONFIG *cfg, const UCHAR *pmk,
                    UINT8 len, UINT8 source);
VOID    sec_pmk_commit(struct _SECURITY_CONFIG *cfg, UINT8 len, UINT8 source);
VOID    sec_pmk_clear(struct _SECURITY_CONFIG *cfg);
BOOLEAN sec_pmk_is_valid(struct _SECURITY_CONFIG *cfg, UINT32 akm);
BOOLEAN sec_pmk_matches_session(struct _SECURITY_CONFIG *cfg, UINT32 akm,
                                UINT32 gen);
```

约束：

- 失败关闭；长度校验（SHA384 48，其余 32）；`pmk_len <= LEN_MAX_PMK`。
- `sec_pmk_clear()` 幂等，安全清零 PMK 与元数据，递增 `pmk_gen`。
- 不在日志输出密钥材料。
- 检查 `SECURITY_CONFIG` 是否存在整体 memcpy / 固定长度清零 / 用户态 ioctl 布局依赖。

### 写入点（统一走 helper）

| 位置 | 来源 |
|---|---|
| `ap_sec.c:420` BSS PSK | PSK |
| `ap_mgmt_assoc.c:3432` 条目 PSK | PSK |
| `ap_mgmt_auth.c:1176/1292` SAE | SAE |
| `ap_sec.c:1133` EAP success | DOT1X |
| `cmm_sec.c:1436` 802.1X key material | DOT1X |
| `cmm_wpa.c:5196/5254/6158/6164` PMKID cache | PMKSA |
| `owe.c:287/296` OWE | OWE |
| `ap_cfg.c:26564` DPP（若编译） | DPP |

### Gate 顺序（关键）

不能在所有入口第一行统一检查，否则会误伤合法缓存重连：

1. `WPABuildPairMsg1()` 内部先执行 PMKSA 缓存恢复（现有 `pmkid/pmk_cache` 逻辑），恢复后 `sec_pmk_commit(PMKSA)`；
2. 在真正构造/发送 msg1 前检查 `sec_pmk_is_valid()`；
3. `PeerPairMsg1Action()` 在派生 PTK 前检查；
4. `WPABuildPairMsg2()` / `WPABuildPairMsg4()` 在构造响应前检查；
5. `WpaEAPOLStartAction()` 不预先拒绝缓存路径，交给 `WPABuildPairMsg1()` 的恢复+gate；
6. 密钥安装和端口授权必须有独立状态约束，不能只靠入口检查。

### 失败清理

- `WPAValidateRSNIE()` 失败后清理本次写入的 AKM/PMK；
- 4-way 超时/失败清理 `pmk_valid`；
- 条目 reset 自动清零（已有）；
- 失败关闭但不无条件删除现有合法连接（INV-11）。

## 2. 9006：SAE 会话绑定

### 核心决策：SAE 实例 ≠ PMKSA 缓存

| 属性 | SAE_INSTANCE | PMKSA Cache |
|---|---|---|
| 用途 | 当前 SAE 认证上下文 | 合法快速重连 |
| 生命周期 | 当前认证过程 | 可跨关联周期 |
| 正常离开 | 释放/失效 | 按策略保留 |
| 认证失败 | 撤销本次状态 | 按缓存协议处理 |
| 新认证开始 | 建立新上下文 | 不无条件清空 |
| 超时 | 认证过程超时 | PMKSA 自身有效期 |
| 独立授权依据 | 不可以 | 仍需协议校验 |

不要复用 `removable` 表示 `consumed`；资源可回收与认证结果有效是两件事。

### 字段（`SAE_INSTANCE`，`sae_cmm.h:342`）

```c
UINT32 auth_gen;
UINT32 accepted_at;
UINT8  consumed;
UINT8  removable;   /* 保留原语义 */
```

- 新增 `SAE_CFG` 的全局 `auth_gen` 计数；创建实例时分配。
- `SAE_ACCEPTED` 时记录 `accepted_at`、`consumed=FALSE`。
- 新 SAE Commit 开始时，旧 ACCEPTED 实例标记 `consumed=TRUE`（superseded），新 SAE 失败也不恢复旧授权。
- `search_sae_instance()` 的 `same_mac_ins` 语义要保留，但新增精确查找（bssid + peer + auth_gen），避免 4-way 成功时标记错实例。
- `sae_get_pmk_cache()` 增加 BSSID 校验、`consumed` 校验、ACCEPTED 超时校验；BSSID 与 `own_mac` 的身份语义要统一（AP / STA / 多 BSS / APCLI）。
- `set_sae_instance_removable()` 使用精确查找；4-way 成功同时置 `consumed=TRUE`。
- `delete_saeinstance_entry()` 改为 `(bssid, peer_mac)` 精确匹配。
- `MacTableDeleteEntry()` 正常删除路径清理对应 SAE 实例；注意锁顺序，不在 MacTabLock 内做复杂跨锁操作。
- SAE 实例引用生命周期、定时器并发、条目复用、认证回调交错要单独 review。

### 关联绑定

`ap_mgmt_assoc.c:662/696` 改为调用 `sae_bind_pmk_to_entry()`：

- 条目 PMK 已有效且来源 SAE → 允许；
- 否则查找 `(bssid, peer)` 未消费、未过期实例，复制 PMK 到条目并记录 `auth_gen`；
- 找不到 → 拒绝；
- 不在关联时置 `consumed`（允许重传）；在 4-way 成功时置。

## 3. 9003 v2：OWE 失败关闭

调用点：

| 文件 | 行 | 角色 |
|---|---|---|
| `fsm/ap_mgmt_assoc.c` | 2925 | AP |
| `fsm/ap_mgmt_assoc.c` | 2981 | AP（另一编译分支） |
| `fsm/sta_mgmt_assoc.c` | 1698 | STA |

AP：`build_owe_dh_ie()` 失败时必须在关联状态提交前失败；仅改局部 StatusCode 不够，响应状态字段可能已写入。优先把 OWE 参数/资源校验前移，并保留统一异常退出。

STA：释放输出缓冲、清理 OWE 临时资源、恢复 FSM、通知上层、不要为失败关联启动等待定时器。

必须保留：PMKSA 缓存命中时，AP 响应可以省略 DH 参数（RFC 8110 §4.5）；不能把所有缺少 DH IE 都判失败。

## 4. 状态机不变量

| ID | 不变量 |
|---|---|
| INV-01 | 未完成有效认证的客户端不得获得数据端口授权 |
| INV-02 | PMK 必须有明确来源、合法长度、有效归属 |
| INV-03 | BSS 配置密钥存在不代表客户端已认证 |
| INV-04 | 认证失败不提交部分协商结果 |
| INV-05 | 条目重建不继承旧会话授权 |
| INV-06 | SAE 实例与 PMKSA 缓存独立管理 |
| INV-07 | 同一认证过程的正常重传幂等 |
| INV-08 | 旧定时器/旧回调不能修改新一代会话 |
| INV-09 | 一个 BSS 的状态变化不影响其他 BSS |
| INV-10 | 密钥安装和端口授权满足当前会话状态 |
| INV-11 | 异常请求不无条件清除现有合法连接 |
| INV-12 | 所有失败路径释放自己拥有的临时资源 |

## 5. 回归边界

P0：WPA2-PSK、WPA3-SAE、Mixed、WPS Disabled、PMKSA、多 BSS、GTK Rekey、Wi-Fi reload。
P1：WPS Enabled、802.11r FT、802.1X、OWE、APCLI/STA。

特别边界：WPS 凭据配置完成 ≠ 当前客户端已获得可用 PMK；不能把所有 EAP Success 直接等价为客户端授权。

## 6. 提交拆分

| 顺序 | Commit | 文件 | 内容 |
|---|---|---|---|
| 1 | 9005a | `sec_cmm.h` | PMK 元数据与来源枚举 |
| 2 | 9005b | `cmm_sec.c` | 生命周期 helper |
| 3 | 9005c | `ap_sec.c`、`ap_mgmt_auth.c`、`owe.c`、`cmm_sec.c` | 合法密钥生产路径 |
| 4 | 9005d | `cmm_sec.c`、`cmm_wpa.c` | 缓存恢复与元数据 |
| 5 | 9006a | `sae_cmm.h`、`sae.c` | SAE 生命周期/代际 |
| 6 | 9006b | `ap_mgmt_assoc.c` | 关联绑定 |
| 7 | 9006c | `mgmt_entrytb.c`、`sae.c` | 删除/超时/回收 |
| 8 | 9005e | `cmm_wpa.c` | 启用强制状态约束 |
| 9 | 9003v2 | `owe.c`、关联文件 | OWE 失败关闭 |
| 10 | 9007 | `cmm_wpa.c` | EAPOL 角色/状态一致性 |

`9005e` 放在 9006 之后：先确保合法路径都能建立/恢复密钥，再统一启用强制约束，便于定位回归。

## 7. R2 范围建议

进入 R2：9005、9006、9003 v2、9007、9001 v2、9011 的日志限速。
留 R3：9002 v2、9008、9009、9010（9010 若确认生产 SAE 仍走弱随机数后端则提前）。

部署顺序：先一台 RAX3000M 256M，其他三台保留 R1；WR30U 最后。

## 8. 错误码约定

- 内部查询：BOOLEAN。
- 密钥设置失败：统一内部失败返回值。
- RSN IE 无效：`MLME_INVALID_INFORMATION_ELEMENT`。
- PMKID 无效且协议要求拒绝：`MLME_INVALID_PMKID`。
- AKM 不兼容：`MLME_INVALID_AKMP`。
- OWE 群组不支持：`MLME_FINITE_CYCLIC_GROUP_NOT_SUPPORTED`。
- 内部失败：`MLME_UNSPECIFY_FAIL`。
- STA 本地资源不足：`MLME_FAIL_NO_RESOURCE`（本地状态机通知）。

不要把内部错误码直接当无线关联响应状态码发送；原 VOID 函数不必全部改 ABI，统一内部“是否允许继续状态迁移”的契约即可。
