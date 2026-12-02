# [procd/ujail] dnsmasq 的 `serversfile` 填成 `IP:port`，每次启动报 `jail: ... is not an absolute path`

> 状态：已定位、已修复（3 台全部完成）
> 设备：LibWrt 25.12 / ipq807x（AX3600 ×1、AP8220 ×2）
> 版本：LibWrt 25.12-SNAPSHOT（内核 6.12.x），dnsmasq 由 procd/ujail 托管

## Summary / TL;DR

dnsmasq 每次（重）启动，syslog 都会出现一条：

```text
user.err : jail: 127.0.0.1 is not an absolute path
```

根因是 `/etc/config/dhcp` 里把 dnsmasq 的 **`serversfile`（应该填文件路径）**
填成了 `127.0.0.1:5333`。dnsmasq 的 init 会把它当作额外挂载点传给
`procd_add_jail_mount`，ujail 把 `:5333` 当作挂载修饰后缀剥掉后，发现
`127.0.0.1` 不是绝对路径，于是打印这条错误并跳过该挂载。

这是**历史残留配置**：受影响设备以前装过/用过 homeproxy（5333 正是 homeproxy
的默认 DNS 端口），后来不再使用，但 `/etc/config/dhcp` 被 sysupgrade 保留了下来。
和 passwall、CI 构建脚本、以及设备的重启问题都无关。

修复只需删除该选项并重启 dnsmasq；删除后警告消失，DNS 行为不变。

**English summary:** A stale `dhcp.@dnsmasq[0].serversfile='127.0.0.1:5333'`
(a path option given an `IP:port`) makes procd pass a non-absolute mount to
ujail, which logs `jail: 127.0.0.1 is not an absolute path` on every dnsmasq
start. The value matches homeproxy's default DNS port and survived a
sysupgrade after homeproxy was removed. Deleting the option removes the
warning with no functional change.

## 现象

- 每次 dnsmasq 启动/重启都新增一条 `user.err : jail: 127.0.0.1 is not an absolute path`。
- 开机阶段 dnsmasq 会被启动多次（vlmcsd、passwall 等都会触发重启），
  因此一次启动周期内通常出现 5–8 条。
- 没有其它报错，dnsmasq 正常运行，DNS 正常，Wi-Fi/转发不受影响。

## 环境

| 项 | 值 |
|---|---|
| 设备 | AX3600 ×1、AP8220 ×2（均为 ipq807x） |
| 固件 | LibWrt 25.12-SNAPSHOT |
| 内核 | 6.12.x |
| dnsmasq | OpenWrt 自带 dnsmasq（procd + ujail 托管） |
| 代理 | passwall（在用）；homeproxy（已卸载，仅残留配置） |

## 证据

### 1. 配置与生成文件

```text
/etc/config/dhcp:
    option serversfile '127.0.0.1:5333'

/var/etc/dnsmasq.conf.<cfg>:
    servers-file=127.0.0.1:5333
```

`serversfile` 在 dnsmasq 里的语义是“从一个**文件**读取 upstream 列表”，
不是“上游地址”。这里既没有该文件，也没有服务监听 5333。

### 2. 调用链

```text
dnsmasq init:
  config_get serversfile "$cfg" serversfile
  append EXTRA_MOUNT "$serversfile"
  procd_add_jail_mount $EXTRA_MOUNT ...
        │
        ▼
procd 调用 ujail:
  -r '127.0.0.1:5333'
        │
        ▼
ujail 把 ':5333' 当作挂载修饰后缀剥离，检查前半段：
  "127.0.0.1" 不是绝对路径
        │
        ▼
user.err : jail: 127.0.0.1 is not an absolute path
```

### 3. 最小复现

在设备上直接调用 ujail 即可复现（只读，无副作用）：

```sh
/sbin/ujail -n jtest -r "127.0.0.1:5333" -- /bin/true
# jail: 127.0.0.1 is not an absolute path
```

### 4. 影响范围

```text
全部 12 台 AP 中，只有 3 台带这条配置：
  AX3600 ×1
  AP8220 ×2
其余 9 台 serversfile 未设置。
同为 ipq807x 的另一台设备也有 homeproxy 残留配置，但没有 serversfile，
说明不是“某 SoC 自动带”，而是具体某次 homeproxy 配置动作留下的。
```

## 假设与排除

| 假设 | 验证 | 结论 |
|---|---|---|
| H1：passwall 写入 | 在 passwall 安装文件、init、Lua、LuCI 资源中搜索 `serversfile`，均为 0 命中；passwall 的 DNS 端口是 15353–15355，且通过 dnsmasq conf-dir 注入 | 排除 |
| H2：homeproxy 遗留 | `5333` 正是 homeproxy `infra.dns_port` 的默认值；受影响设备都有 `/etc/config/homeproxy`（mtime 为 10 月），但 `/etc/init.d/homeproxy`、`/usr/share/homeproxy` 已不存在 | 成立 |
| H3：CI/构建脚本注入 | 工作流只调用源码 clone、config 组装与 feed 安装；`update_homeproxy()` 只把 `luci-app-homeproxy` 源码更新进 custom feed，所有机型都执行，不写任何 dnsmasq 配置；所有 deconfig/fragments 均无 homeproxy 包 | 排除 |
| H4：手工在 LuCI 填错字段 | 无法与“旧版 homeproxy 写入”区分（无审计记录）；两者产生的结果相同 | 无法区分，不影响修复 |

补充：当前版本的 homeproxy 也是把 DNS 转发写进 dnsmasq 的 conf-dir
（`server=127.0.0.1#$dns_port`），并不会使用 `serversfile`。因此这条更像是
早期实验或手工填写留下的错误值。

## 影响评估

```text
1. 仅警告：ujail 跳过非法挂载点，dnsmasq 仍然在 jail 中正常运行。
2. 配置本身无效：servers-file 指向不存在的相对文件，5333 也无人监听。
3. DNS 不受影响：实际上游由 passwall 的 conf-dir 提供。
4. 与设备重启/掉线无关：带同样配置的其它设备长期稳定。
```

## 修复

```sh
cp -a /etc/config/dhcp /root/dhcp.bak-serversfile-$(date +%Y%m%d-%H%M%S)
uci -q delete dhcp.@dnsmasq[0].serversfile
uci commit dhcp
/etc/init.d/dnsmasq restart
```

### 验证

```sh
# 1) 不再新增警告（重启后计数应保持不变）
logread | grep -c "jail: 127.0.0.1 is not an absolute path"

# 2) 生成配置里不再有 servers-file
grep -h '^servers-file=' /tmp/etc/dnsmasq.conf.*     # 期望无输出

# 3) DNS 正常
nslookup www.wikipedia.org 127.0.0.1

# 4) dnsmasq 仍在运行
ps w | grep '[d]nsmasq -C'
```

实测结果：

| 设备 | jail 计数（改前 → 改后） | 生成配置 | DNS | br-lan |
|---|---|---|---|---|
| AP8220（测试机） | 5 → 5 | 无 servers-file | 正常 | 未变 |
| AX3600 | 7 → 7 | 无 servers-file | 正常 | 未变 |
| AP8220（补做） | 5 → 5 | 无 servers-file | 正常 | 未变 |

### 回滚

```sh
cp -a /root/dhcp.bak-serversfile-<timestamp> /etc/config/dhcp
uci commit dhcp
/etc/init.d/dnsmasq restart
```

## 不要这样“修”

```text
× 在根目录创建名为 "127.0.0.1:5333" 的文件
  → 只是把警告藏起来，语义仍然是错的
× 改成 list server '127.0.0.1#5333'
  → 只有 5333 上确实有 DNS 服务时才成立；本案例没有
× 把 serversfile 指向带冒号的路径
  → ujail 会把冒号后的部分当挂载修饰符，仍然报错
```

如果确实需要一个 servers 文件，正确形式是**绝对路径**：

```sh
uci set dhcp.@dnsmasq[0].serversfile='/etc/dnsmasq.servers'
# 文件内容示例：
# server=1.1.1.1
# server=/example.org/192.0.2.1
```

## 批量巡检

对同型号/同批次设备可做只读检查：

```sh
for ap in <ap1> <ap2> ...; do
    v=$(ssh root@"$ap" 'uci -q get dhcp.@dnsmasq[0].serversfile' 2>/dev/null)
    [ -n "$v" ] && echo "$ap: $v"
done
```

命中后按“修复”一节处理；删除前保留 `/etc/config/dhcp` 备份。

## 恢复与遗留

```text
已修复并验证：AX3600 ×1、AP8220 ×2

其中一台 AP8220 在排查期间反复离线（多次失联、自动重启后又挂死），
于 2026-12-03 01:55 设备短暂恢复在线时完成修复；
修复后 uptime 与日志正常，但该设备的重启/失联问题仍需另案跟踪。

残留：/etc/config/homeproxy 仍存在于受影响设备上，均为无包配置，
      不影响运行；确认不再使用 homeproxy 后可一并删除。
```

## 备注

- 该警告与设备重启/失联无关，不要把它当作复位原因。
- 同一批设备的重启问题（含一次长时间未恢复）另案跟踪。
- 相关代码位置：
  - `/etc/init.d/dnsmasq`：`procd_add_jail_mount $EXTRA_MOUNT ...`
  - `/sbin/ujail`：挂载参数校验
  - homeproxy init：`config_get dns_port "infra" "dns_port" "5333"`
