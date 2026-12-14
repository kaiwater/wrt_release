# mt_wifi RC2 攻击面复测分析（.144 / .148 / .149）

日期：2026-12-15
固件：RC2 `r0+35-3fd6146165`（chasey `419ca3e` + 9001/9002）
测试：`https://git.sr.ht/~paravoid/mtpoc`，Kismet 停止期间完成；未运行 05/06 之外的破坏性操作。

## 跨设备结果

| 用例 | .149 | .144 | .148 | 判定 | 说明 |
|---|---|---|---|---|---|
| 01 WPS IE assoc | 未复现 | 未复现 | 未复现 | ✅ 合格 | no-RSN+WPS 被 status 10 拒绝；带合法 RSN+WPS 正常接受 |
| 02 zero-PMK WPS | 未进入候选 | 未进入候选 | 未进入候选 | ✅ 合格（前置阻断） | primer 被 31/53 拒绝；01 的 WPS/RSN 绕过已关闭，02 失去前置条件 |
| 03 stale SAE | 未复现 | 未复现 | 未复现 | ✅ 合格 | 关联 status 53/1，未进入 zero-PMK |
| 04 preauth plaintext | 未复现 | 未复现 | 未复现 | ✅ 合格 | 无 AP ARP 应答，AP `/proc/net/arp` 无测试条目 |
| 05 OWE null deref | 未崩溃 | 未崩溃 | 未崩溃 | ✅ 合格 | AP 持续 beacon，未重启 |
| 06 msg4 null deref | 未崩溃 | 未崩溃 | 未崩溃 | ⚠️ 待补 | 但未看到 Msg1，未真正进入该路径（测试盲区），不能判合格 |
| 07 auth client removal | 非 PMF 成功；PMF 未复现 | 同左 | 同左 | ⚠️ PMF 合格 / 非 PMF 不合格 | PMF 客户端由 054 的 SA Query 保护；非 PMF 无加密保护，需 PMF required |
| 08 4-address removal | 未复现 | 未复现 | 未复现 | ✅ 合格 | 051 生效 |
| 09 PMF category bit | 未复现（AP 日志 NOT_ROBUST） | 判为背景帧 | 判为背景帧 | ✅ 合格 | 无 AP 侧处理证据；脚本易被 RRM 背景帧误报 |

### 判定口径

- ✅ 合格：攻击预期效果未出现，且有空中/AP 侧证据支持。
- ⚠️ 待补：测试未真正进入目标代码路径，不能判定安全。
- ❌ 不合格：攻击效果复现。
- 07 必须按 PMF/非 PMF 分开判定；非 PMF 的移除是协议固有限制，不是 RC2 回归。

## 与补丁的对应

- 01/044：WPS IE 不再绕过 RSN；C/D 拒绝符合预期。B 被接受是因为同时携带合法 RSN，不是绕过。
- 02/043+044：zero-PMK 路径依赖 WPS 绕过；前置被拒后无法进入候选，属于“无法利用”的正向结果。
- 03/047+055+9001：无 stale SAE record，关联被 53/1 拒绝；无 zero-PMK 握手。
- 04/041+045：未写入 ARP 表。
- 05/046：OWE 构造失败路径未崩溃。
- 06/045：未触发，需补测（见下）。
- 07/054：PMF 已授权客户端收到 Protected Action / SA Query，不立刻 Deauth；非 PMF 属 802.11 固有限制。
- 08/051：4-address 对端学习检查生效。
- 09/053：AP 日志（.149）明确 `NOT_ROBUST_UNICAST_FRAME` 丢弃；.144/.148 的 Protected Action 为周期性背景帧（baseline 非零），不能判定为绕过。

## 仍需补测

1. **06 msg4**：脚本关联成功但 AP 未发 Msg1，未进入 `WPABuildPairMsg4` 路径。**判定为“待补测”，不是“需继续修补”**：
   - 当前 `WpaEAPOLKeyAction()` 在 `peerKeyInfo.KeyAck == 1` 时先判断 `ap_role`，AP 角色直接 return，发生在 `PeerPairMsg3Action` 之前（045 的门禁）。
   - `WPABuildPairMsg4()` 只有一个调用点，位于 `PeerPairMsg3Action` 内；AP 角色无法到达。
   - 06 没有发出 0x01ff 帧，因此没有证据表明该路径仍可触发。
   - 补测方式：关联后补发 EAPOL-Start 触发真实 Msg1，或让真实客户端先完成 M1，再用捕获的 ANonce 注入 0x01ff；预期 AP 丢弃、不崩溃。只有复现崩溃才需要继续修补。
2. **02**：不要为了测试去重新打开 WPS/RSN 绕过；可记录为“前置条件已被 044 阻断”。
3. **09**：若要彻底排除，需要在 AP 侧抓包并关联请求/响应，或关闭 RRM/邻居报告后重测。
4. **07 非 PMF**：若要防护，应评估将 SSID 改为 PMF required；这不是驱动补丁能完全解决的协议限制。

## 压测/CPU 观察计划

用户已另行 brief 压测；收到结果后按以下口径分析：

- 目标：`.149` 先测，`.144` 次之；`.148` 主 AP 仅在批准窗口。
- 压测面：01/04 的 Auth+Assoc（RSN/WPS）、07 的伪造 Auth、09 的 Action、02 的 EAPOL/CCMP（当前无法进入）。
- 指标：AP `/proc/loadavg`、ping、SSID、内存、`dmesg` 的 soft lockup/RCU/OOM、业务客户端延迟、`SAE deinit waiting`。
- 停止条件：ping 失败、SSID 消失、load 超阈值、soft lockup/watchdog、真实客户端受影响。
- 对照：空载基线 vs 每档 5–10 秒；记录峰值和恢复时间。

## 运行状态

- `.144/.148/.149` 均 RC2，测试窗口内 uptime 连续（未重启），无 Oops/panic/soft lockup。
- Kismet 已恢复（6 source，HTTP 200）。
- 后续 TODO：基于 Kismet 采集做 mt_wifi 攻击指纹识别。
