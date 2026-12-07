# [PassWall/dnsmasq] 残留全局上游绕过 ChinaDNS-NG，Threads/Instagram/Tumblr 解析到投毒 IP

> 状态：已定位，已临时修复；修复方案待上游确认
> 设备：Tenda BE12 Pro（MT798x，immortalwrt 25.12-dev-wifi7）
> 版本：固件 `26.12.02_16.41.34_tenda_be12_pro_immwrt`；`luci-app-passwall 26.12.1-r1`；OpenWrt 自带 dnsmasq（procd/ujail 托管）
> 关联：`2026-12-03-dnsmasq-serversfile-ujail.md`（同属 dnsmasq 历史残留配置）

## Summary / TL;DR

PassWall 使用 `dns_shunt=chinadns-ng` + `dns_mode=sing-box`，正常情况下链路是：

```text
dnsmasq (:53)
  └─ conf-dir: 127.0.0.1#15355 (ChinaDNS-NG, all-servers)
       ├─ china-dns  192.168.x.1#53        （直连，供 china 结果）
       └─ trust-dns  127.0.0.1#15353       （sing-box DoH → https://1.1.1.1/dns-query，经代理）
```

但 `/etc/config/dhcp` 里残留了全局上游：

```text
list server '127.0.0.1#15354'   # 上一套 DNS 方案（SmartDNS）的直连入口，现已无人监听
list server '223.5.5.5'
list server '<ISP_DNS>'
```

PassWall 生成的 conf-dir 带 `all-servers`，dnsmasq 会把查询**并发发给所有上游、先回者胜**。国内 DNS 5–20 ms 就返回 GFW 投毒结果，ChinaDNS-NG 的 DoH 需要 100 ms+，正确结果被丢弃并缓存。表现就是：

- `threads.net` / `instagram.com` / `tumblr.com` 等被墙域名拿到 Dropbox/Facebook 段假 IP，App 打不开；
- `x.com` 在国内 DNS 上本来就能解析出真实 Fastly IP，所以 X 正常；
- Telegram 基本不用 DNS（硬编码 DC IP），所以也正常。

PassWall 的 `logic_restart()` **已经考虑过**这个问题：它会在自己重启 dnsmasq 前把普通 `server` 从 uci 摘掉（实测运行配置确实干净）。但它在重启之后又调用 `restore_servers()` 把这些上游写回 uci（为了停用插件后恢复用户 DNS）。于是**下一次任意 dnsmasq reload/restart** 又会按 uci 重新加载它们，ChinaDNS-NG 再次被旁路。

**English summary:** A stale global `server` list in `/etc/config/dhcp` (one dead SmartDNS-era loopback plus two domestic resolvers) coexists with PassWall's `all-servers` conf-dir. dnsmasq then races the domestic resolvers against ChinaDNS-NG's proxied DoH, keeps the first (poisoned) answer and caches it, so blocked domains resolve to bogus IPs. PassWall strips these servers only around its own dnsmasq restart and then restores them into uci, so the next reload/restart reintroduces the bypass. Deleting the plain upstreams fixes it; the open question is whether PassWall should keep them out of uci at runtime and restore them only on stop.

## 现象

- 手机连 Wi-Fi：X、Telegram 正常；Threads 打不开，Tumblr 也打不开。
- 在路由器本机上也能复现：`dig @127.0.0.1 www.threads.net` 返回投毒地址；经 1089 代理用远端解析则正常。
- 重启 PassWall 后会短暂正常，过一段时间（发生过一次 dnsmasq reload 之后）又坏。

## 环境

| 项 | 值 |
|---|---|
| 设备 | Tenda BE12 Pro（MT798x） |
| 固件 | immortalwrt 25.12-dev-wifi7，release `26.12.02_16.41.34_tenda_be12_pro_immwrt` |
| PassWall | `luci-app-passwall 26.12.1-r1` |
| DNS 分流 | `dns_shunt=chinadns-ng`，`dns_mode=sing-box`，`dns_redirect=0` |
| 代理方式 | `tcp_proxy_mode=proxy`（TPROXY 1041），`udp_proxy_mode=disable`，`filter_proxy_ipv6=1` |
| 后端 | 节点类型 Socks，`127.0.0.1:1089`（本地 haproxy → sing-box LB），非本次问题 |
| LAN / IoT | `192.168.50.0/24`、`192.168.60.0/24`（占位） |
| WAN | DHCP（`config dhcp 'wan'` 为 `ignore='1'`），上游 DNS 记为 `<ISP_DNS>` |
| dnsmasq | OpenWrt 自带，procd/ujail 托管 |

## 证据

### 1. 路由器本地 DNS 被污染

```text
$ dig +short www.threads.net @127.0.0.1
108.160.166.62            # Dropbox 段
$ dig +short www.threads.com @127.0.0.1
69.63.190.26              # Facebook 段
$ dig +short www.instagram.com @127.0.0.1
108.160.170.43            # Dropbox 段
$ dig +short www.tumblr.com @127.0.0.1
69.171.234.48             # Facebook 段

$ dig +short www.threads.net @1.1.1.1     # 直连 UDP 也被投毒
199.59.148.247
$ dig +short www.tumblr.com @1.1.1.1
202.160.130.66
```

### 2. 代理链路与远端解析正常

```text
$ dig +short www.threads.net @127.0.0.1 -p 15353    # sing-box DNS（DoH 经代理）
57.144.44.192 / 31.13.82.52

$ curl -s --socks5-hostname 127.0.0.1:1089 https://www.threads.net/ -o /dev/null -w '%{http_code}'
301（跟随跳转后 200）
$ curl ... https://www.instagram.com/     → 200
$ curl ... https://www.tumblr.com/        → 200（GET；HEAD 返回 403，属其边缘行为）
$ curl ... https://x.com/                 → 200
$ curl ... https://api.telegram.org/      → 302
```

### 3. 配置快照（出问题时）

```text
# /etc/config/dhcp
list server '127.0.0.1#15354'
list server '223.5.5.5'
list server '<ISP_DNS>'

# /tmp/dnsmasq.<cfg>.d/dnsmasq-passwall.conf（PassWall 生成）
server=127.0.0.1#15355
server=::1#15355
all-servers
no-poll
no-resolv

# 监听
udp 127.0.0.1:15353   sing-box      # dns-in
udp :::15355          chinadns-ng
udp 127.0.0.1:53      dnsmasq
# 15354 无人监听
```

### 4. 历史时间线（`/etc/config/dhcp` 备份）

| 时间 | 内容 | 说明 |
|---|---|---|
| 固件默认 `/rom/etc/config/dhcp` | 无 `list server`（只有注释示例） | 不是固件默认值 |
| 2026-11-23 备份 | 干净，无 `server`、无 `noresolv` | — |
| 2026-11-26 备份 | `noresolv=1` + `list server '127.0.0.1#15354'` + PassWall `addnmount` | 与 SmartDNS `set_forward_dnsmasq` 写法一致；15354 是当时的 DNS 入口 |
| 2026-12-07 备份 | 上述 15354 + `223.5.5.5` + `<ISP_DNS>` | 后两个为后来追加 |

当前 ChinaDNS-NG 端口是 15355（`NEXT_DNS_LISTEN_PORT + 1`），所以 15354 已经是死上游。

### 5. 代码路径

```text
/usr/share/passwall/helper_dnsmasq.lua
  backup_servers()   把当前 uci server 存到 passwall.@global[0].dnsmasq_servers
  restore_servers()  把保存的值合并回 uci

  logic_restart():
    1) backup_servers()
    2) 从 uci 删掉所有非 server=/domain/ 的普通上游
    3) /etc/init.d/dnsmasq restart        ← 此刻运行配置是干净的
    4) restore_servers()                  ← 又把普通上游写回 uci
```

```text
/etc/init.d/dnsmasq
  service_triggers():
    procd_add_reload_trigger "dhcp" "system"
    procd_add_interface_trigger "interface.*" <lan/iotlan> /etc/init.d/dnsmasq reload
  # wan 段 ignore=1，因此没有 WAN 触发器
```

### 6. 实验：PassWall 的摘除只对它自己那一次生效

```text
# 加一个无害测试上游
uci add_list dhcp.@dnsmasq[0].server='203.0.113.7'
uci commit dhcp

# PassWall 重启后
$ grep -c 203.0.113.7 /var/etc/dnsmasq.conf.*      → 0   （运行配置干净）
$ uci show dhcp.@dnsmasq[0].server                 → 仍包含 203.0.113.7（已写回 uci）

# 模拟一次 dnsmasq reload（接口/配置事件都会走到这里）
$ /etc/init.d/dnsmasq reload
$ grep -c 203.0.113.7 /var/etc/dnsmasq.conf.*      → 1   （又回来了）

# 再用“域名指向死地址”验证 reload 是否真的生效：
uci add_list dhcp.@dnsmasq[0].server='/threads.net/192.0.2.53'
uci commit dhcp; /etc/init.d/dnsmasq reload
$ dig +short www.threads.net @127.0.0.1            → 超时（新上游已生效，dnsmasq PID 未变）
# 清理后恢复：
$ dig +short www.threads.net @127.0.0.1            → 57.144.44.192
```

补充：单独 `uci commit dhcp` 不会重新生成 `/var/etc/dnsmasq.conf.*`（实测 mtime 不变）；`/etc/init.d/dnsmasq reload` 会重新生成并让 SIGHUP 生效。

## 假设与排除

- **H1（确认）**：dnsmasq 全局上游里同时存在国内 DNS 与 ChinaDNS-NG，`all-servers` 让投毒结果先到。
- **H2（排除）**：ChinaDNS-NG / sing-box DNS 本身坏了。直接 `dig -p 15355` 在故障期间也返回正确结果。
- **H3（排除）**：节点/出口 IP 被 Meta 封。经 1089 用远端解析访问 threads/instagram 均 200。
- **H4（排除）**：WAN DHCP 下发的 DNS 有问题。它只作为 ChinaDNS-NG 的 `china-dns` 使用，结果会被 chnroute 校验；问题在于它同时作为 dnsmasq 的全局上游存在。
- **H5（排除）**：IPv6 / QUIC 是主因。`udp_proxy_mode=disable` 确实不代理 QUIC，但 App 会回落 TCP；本次阻断点在 DNS。
- **H6（部分确认）**：SmartDNS 是主因。SmartDNS 已 `enabled=0`；它只是历史上把 `127.0.0.1#15354` 写进 uci 的组件。真正的投毒来自后来加入的国内上游。

## 结论

1. 直接根因：`/etc/config/dhcp` 里的普通上游与 PassWall conf-dir 的 `all-servers` 组合，使 dnsmasq 在 ChinaDNS-NG 之前就接受了投毒答案并缓存。
2. 机制缺口：PassWall 只在自身重启的瞬间摘除普通上游，随后又写回 uci；任何后续 dnsmasq reload/restart 都会让旁路复活。
3. WAN 续约本身不是必要条件（WAN 段 `ignore=1`，DHCP 只写 `resolv.conf.auto`，且 conf-dir 有 `no-resolv`）；真正的触发是 dnsmasq reload/restart。
4. 15354 是上一套 SmartDNS 方案的端口残留；当前 ChinaDNS-NG 在 15355，因此该条是死上游（死上游不投毒，但会干扰判断）。

## 恢复

已执行的临时修复：

```sh
cp /etc/config/dhcp /root/dhcp.bak.$(date +%Y%m%d%H%M%S)
uci -q delete dhcp.@dnsmasq[0].server
uci commit dhcp
/etc/init.d/dnsmasq restart
/etc/init.d/passwall restart
```

验证：

```text
uci show dhcp.@dnsmasq[0].server        → Entry not found
dig @<LAN> www.threads.net             → 57.144.44.192
dig @127.0.0.1 www.tumblr.com          → 192.0.77.40
curl --socks5-hostname 127.0.0.1:1089 https://www.threads.net/ → 200（跟随跳转）
PassWall 重启后 uci 仍为空，行为稳定
```

注意：不要重新加回 `223.5.5.5` / `<ISP_DNS>` 这类普通上游；AdGuardHome / SmartDNS 的 `auto_set_dnsmasq` 也会写同类条目，启用前必须确认 DNS 所有权。

### 2026-12-07 18:06 清理 SmartDNS 痕迹

```sh
cp /etc/config/dhcp /root/dhcp.bak.20261207180631
uci set dhcp.@dnsmasq[0].rebind_protection='1'   # SmartDNS 遗留为 0
uci commit dhcp
/etc/init.d/smartdns stop
/etc/init.d/smartdns disable
apk del luci-i18n-smartdns-zh-cn luci-app-smartdns smartdns
rm -rf /etc/config/smartdns /etc/smartdns
/etc/init.d/dnsmasq restart
```

验证：

```text
apk list --installed | grep -i smartdns          → 0
ls /etc/rc.d | grep -i smartdns                  → 0
/etc/config/smartdns, /etc/smartdns              → 已删除
uci show dhcp.@dnsmasq[0].server                 → Entry not found
rebind_protection=1, noresolv(unset), port=53
dig +short www.threads.net @127.0.0.1            → 57.144.x
curl --socks5-hostname 127.0.0.1:1089 https://www.threads.net/ → 301
```

注意：`smartdns` 仍在固件基础配置里（`wrt_core/deconfig/compile_base.config` 的 `CONFIG_PACKAGE_luci-app-smartdns=y`），**sysupgrade 后会重新安装**；已通知固件构建会话从构建配置中移除。

## 交接 / 上游修复建议

1. **运行时保持 uci 干净**：把 `restore_servers()` 从 `logic_restart()`（start 流程）移到 `stop()`，只在停用插件时恢复用户上游。
2. **启动自检**：当 `dns_shunt != dnsmasq` 且 `dhcp.@dnsmasq[0].server` 存在非 `server=/domain/` 条目时，记录告警并（可选）自动摘除。
3. **来源区分**：PassWall 应记录自己写过的 loopback 端口，端口漂移（15354 → 15355）时不要把它当成“用户上游”恢复。
4. **`all-servers` 的影响面**：评估是否只对 ChinaDNS-NG 的 loopback 条目生效；如果保留 `all-servers`，则第 1 条是必须的。
5. 可作为 `wrt_core/patches/passwall-*.patch` 的候选；需评估 stop 恢复在崩溃/断电/升级场景下的行为。
6. **固件层**：从 `wrt_core/deconfig/compile_base.config` 删除 `CONFIG_PACKAGE_luci-app-smartdns=y`，并评估移除 `wrt_core/patches/passwall-smartdns-*.patch` 与 `wrt_core/modules/passwall_fixes.sh` 的 `apply_passwall_smartdns_patches`；否则每次 sysupgrade 都会把 SmartDNS 及其 dnsmasq 接管逻辑带回来。
7. 若保留 SmartDNS 作为可选功能：确保基础镜像不装、默认 `dns_shunt=chinadns-ng`，并让 `auto_set_dnsmasq` 默认关闭；同时把 SmartDNS 的 start/stop 清理逻辑改成“只删除自己写入的条目”，不要整表 `delete server`。

## 给上游 / 模型的问题

1. `logic_restart()` 在 start 阶段调用 `restore_servers()` 是刻意设计吗？若改为只在 stop 恢复，有哪些场景会丢配置（崩溃、断电、sysupgrade、`passwall` 被 kill）？
2. 更稳妥的做法是否是：运行时把普通上游从 uci 移到一个独立配置（如 `passwall.@global[0].dnsmasq_servers`）并在 conf-dir 中显式覆盖，而不是改 uci？
3. dnsmasq 能否让 `all-servers` 只作用于某一组 server（例如仅 `127.0.0.1#15355`/`::1#15355`），而不影响全局上游？如果不能，PassWall 是否应该避免 `all-servers`？
4. 如何可靠区分“用户自定义上游”和“PassWall 历史端口”？按 `127.0.0.1#<port>` 且端口不在当前分配表来识别是否安全？
5. 在 OpenWrt/procd 下，`/etc/init.d/dnsmasq reload` 重新生成配置后 SIGHUP，实测新上游立即生效且 PID 不变；这是 dnsmasq 的预期行为还是本版本的特性？是否意味着任何 reload trigger 都会让残留上游立即生效？
6. SmartDNS 作为 `dns_shunt` 时，`smartdns` init 的 `set_forward_dnsmasq`（删全部 server + 写自己的 loopback + `noresolv`）与 PassWall 的 backup/restore 如何配合才安全？端口应如何固定？
7. 推荐的补丁粒度：改 `helper_dnsmasq.lua`、加 init 自检、还是加 hotplug/服务 stop 钩子？

## 最小复现（脱敏后可直接执行）

```sh
# 1) 看现状
uci show dhcp.@dnsmasq[0].server
cat /tmp/dnsmasq.*.d/dnsmasq-passwall.conf
netstat -lnup | grep -E '1535[0-9]|:53 '

# 2) 污染 vs 正确
dig +short www.threads.net @127.0.0.1
dig +short www.threads.net @127.0.0.1 -p 15355
curl -sS -o /dev/null -w '%{http_code}\n' --socks5-hostname 127.0.0.1:1089 https://www.threads.net/

# 3) 证明“重启干净、下一次 reload 复活”
uci add_list dhcp.@dnsmasq[0].server='203.0.113.7'; uci commit dhcp
/etc/init.d/passwall restart; sleep 10
grep -c 203.0.113.7 /var/etc/dnsmasq.conf.*   # 0
/etc/init.d/dnsmasq reload
grep -c 203.0.113.7 /var/etc/dnsmasq.conf.*   # 1
uci del_list dhcp.@dnsmasq[0].server='203.0.113.7'; uci commit dhcp
/etc/init.d/dnsmasq reload
```
