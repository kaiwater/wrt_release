# 2026-12-15 LuCI 无线页补回 STA 在线时长

## 现象

AP8220 / AX6600 / AX3600（LibWrt 线）的
`cgi-bin/luci/admin/network/wireless` 关联站点列表缺少“已运行时长”列；
BE12 Pro（ImmortalWrt）同一页面有 `Uptime` 列，中文为“已运行时长”。

## 原因

- `ubus call iwinfo assoclist` 在 AP8220 上**已经返回** `connected_time`
  （实测 `374769` 秒），ath11k/iwinfo 后端并不缺字段；
- 缺少的是 LibWrt 当前 `luci-mod-network` 的 `wireless.js`：
  - 行数组没有拼 `bss.connected_time`
  - 表头没有 `Uptime` 列
  - Disconnect 表头判断仍是 `< 6`（加列后应为 `< 7`）

BE12 的同一页面已包含这三处改动，可直接移植。

## 改动

新增 `wrt_core/patches/luci-mod-network-wireless-uptime.patch`：

- 生成 `timestr = '-'`，`bss.connected_time > 0` 时用 `'%t'.format(...)`
- 行数组追加 `timestr`
- 表头追加 `_('Uptime')`
- Disconnect 表头判断 `< 6` → `< 7`

`wrt_core/modules/target_fixes.sh`

- 新增 `fix_luci_wireless_uptime()`，按 `feeds/luci` 路径应用补丁，
  已含 `bss.connected_time` 时跳过

`wrt_core/update.sh`

- 在 `fix_config_generate_board_json` 之后调用

## 设备侧

六台 LibWrt 设备（P1/P2/P3、AX3600、AX6600 ×2）已即时替换
`/www/luci-static/resources/view/network/wireless.js`（109955 字节，
含 Uptime 列），原文件备份在 `/root/backup/wireless.js.pre-uptime`。
HTTP 静态访问均为 200，内容含 `connected_time`。

浏览器可能需要强刷（Ctrl/Cmd+Shift+R）加载新 JS。下次构建起镜像自带该补丁。
