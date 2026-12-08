# OpenClash 与 IoT LAN 隔离规范

> 状态：现行标准（2026-12-09）  
> 适用范围：所有启用 OpenClash 的路由器/AP  
> 目标：IoT LAN 的流量和 DNS 都不进入本机 OpenClash，代理只服务主 LAN

## 1. 结论

不要在 nft/iptables 里手工加例外（OpenClash 重启会重建规则）。  
统一使用 OpenClash 自带的 **访问控制黑名单**：

```text
openclash.config.lan_ac_mode = 0              # 0 = 黑名单（列出的客户端绕过 OpenClash）
openclash.config.lan_ac_black_ips = <IoT CIDR> # 例如 192.168.80.0/22
```

这样会同时影响：

- 代理转发：`openclash` 链中生成 `ip saddr @lan_ac_black_ips ... return`
- DNS hijack：支持 nft DNS hijack 的版本会生成 `... th dport 53 ip saddr != @lan_ac_black_ips ... redirect`

配置持久化在 `/etc/config/openclash`，OpenClash 重启后仍然生效。

## 2. 本网络的约定

| 项 | 值 |
| --- | --- |
| 主 LAN | `br-lan` / `192.168.12.1/22` |
| IoT LAN | `br-iotlan` / `192.168.80.1/22` |
| IoT 网段 | `192.168.80.0/22` |
| IoT DHCP DNS | `6,192.0.2.1,192.0.2.2`（站点自定义，实测 `dig 163.com @192.0.2.2` 可用） |
| OpenClash DNS | `127.0.0.1#7874`（本机 dnsmasq 的上游） |

关键点：

- IoT 客户端必须使用 `192.0.2.1/192.0.2.2`，**不要**指向 `192.168.80.1`。  
  本机 dnsmasq 的上游是 `127.0.0.1#7874`，指到 AP 自己就会回到 OpenClash。
- `192.0.2.0/24` 在本网络不是公网 TEST-NET，而是实际可用的 IoT DNS；不要按 RFC 5737 当成死地址删掉。

## 3. 标准操作（单台，幂等）

以 `.152` 为例，其他设备把 `IP` 和 `IOT_CIDR` 换掉：

```sh
IP=192.168.2.152
IOT_CIDR=192.168.80.0/22

ssh -n root@$IP '
  [ "$(uci -q get openclash.config.enable)" = "1" ] || { echo "OpenClash disabled"; exit 0; }
  uci set openclash.config.lan_ac_mode="0"
  uci -q del_list openclash.config.lan_ac_black_ips="'"$IOT_CIDR"'" 2>/dev/null || true
  uci add_list openclash.config.lan_ac_black_ips="'"$IOT_CIDR"'"
  uci commit openclash
  if pidof clash >/dev/null 2>&1; then
    /etc/init.d/openclash restart
    sleep 6
  fi
  echo "mode=$(uci -q get openclash.config.lan_ac_mode)"
  echo "ips=$(uci -q get openclash.config.lan_ac_black_ips | tr '\n' ',')"
'
```

说明：

- `del_list` 再 `add_list` 是为了幂等，同时保留其他已有黑名单项。
- 如果 OpenClash 没在运行，配置会在下次启动时生效；不需要为了应用配置强行启动它。
- 如果设备本来用 `lan_ac_mode=1`（白名单）做特殊策略，不要直接改成 0；按该设备的策略把 IoT 网段加入白名单之外的处理。
- `lan_interface_name=0`（自动识别主 LAN）可以保留。IoT 隔离的可靠性来自黑名单，不依赖它。

## 4. 验证

### 4.1 UCI

```sh
ssh -n root@$IP 'uci -q get openclash.config.lan_ac_mode; uci -q get openclash.config.lan_ac_black_ips'
```

期望：

```text
0
192.168.80.0/22
```

### 4.2 nft set 和代理绕过

```sh
ssh -n root@$IP '
  nft list set inet fw4 lan_ac_black_ips
  nft list chain inet fw4 openclash | grep lan_ac_black_ips
'
```

期望：

```text
set lan_ac_black_ips {
  type ipv4_addr
  flags interval
  auto-merge
  elements = { 192.168.80.0/22 }
}
...
ip saddr @lan_ac_black_ips counter packets ... return
```

### 4.3 DNS hijack 例外

```sh
ssh -n root@$IP 'nft list ruleset | grep "dport 53.*lan_ac_black_ips"'
```

- `.144/.146/.148/.156` 会看到：

```text
... th dport 53 ip saddr != @lan_ac_black_ips ... redirect ... "OpenClash DNS Hijack"
```

- `.152` 的 OpenClash 版本没有 nft DNS hijack 规则（dnsmasq redirect 模式），这里查不到是正常的。  
  只要 IoT 客户端使用外部 `192.0.2.2`，DNS 仍然不经过本机 OpenClash。

### 4.4 客户端实测

在 IoT 客户端上：

```sh
dig 163.com @192.0.2.2          # 应正常解析
dig 163.com @192.168.80.1       # 会走 AP 的 dnsmasq -> OpenClash，不建议作为 IoT DNS
curl -s https://ipinfo.io/ip    # 对比主 LAN 客户端，确认没有走代理出口
```

如果 IoT 客户端拿到的是 `192.0.2.1/2`，不要手动改成 `192.168.80.1`。

## 5. 当前已应用设备

| 设备 | IP | OpenClash | IoT CIDR | 备注 |
| --- | --- | --- | --- | --- |
| RAX3000MeH | 192.168.2.144 | 是 | 192.168.80.0/22 | 有 nft DNS hijack 例外 |
| RAX3000M128 | 192.168.2.146 | 是 | 192.168.80.0/22 | 有 nft DNS hijack 例外 |
| RAX3000M256 | 192.168.2.148 | 是 | 192.168.80.0/22 | 有 nft DNS hijack 例外 |
| XR1710G | 192.168.2.152 | 是 | 192.168.80.0/22 | 无 nft DNS hijack 规则，靠外部 IoT DNS |
| AP8220-P3 | 192.168.2.156 | 是 | 192.168.80.0/22 | 有 nft DNS hijack 例外 |

其余设备当前未启用 OpenClash（`.23/.145/.149/.150/.151/.153/.155`）。新设备启用 OpenClash 后按第 6 节接入。

## 6. 新设备接入 checklist

1. 确认设备启用 OpenClash：

   ```sh
   ssh -n root@$IP 'uci -q get openclash.config.enable'
   ```

2. 确认 IoT 接口和网段（不要假设一定是 80/22）：

   ```sh
   ssh -n root@$IP 'uci show network | grep -E "iot|br-iot"; ip -4 addr show br-iotlan'
   ```

3. 确认 IoT DHCP DNS：

   ```sh
   ssh -n root@$IP 'uci -q get dhcp.iotlan.dhcp_option'
   ```

   - 应指向不经过本机 OpenClash 的 DNS（本网络为 `192.0.2.1,192.0.2.2`）
   - 不要指向 `192.168.80.1`（AP 自己）

4. 按第 3 节加黑名单并重启 OpenClash。

5. 按第 4 节验证；把设备行补进第 5 节表格。

6. 如果设备版本没有 nft DNS hijack 规则（如 `.152`），确认 IoT DNS 是外部地址即可，不需要强行改 nft。

## 7. 回滚

```sh
ssh -n root@$IP '
  uci -q del_list openclash.config.lan_ac_black_ips="192.168.80.0/22"
  [ -n "$(uci -q get openclash.config.lan_ac_black_ips)" ] || uci -q delete openclash.config.lan_ac_mode
  uci commit openclash
  [ -x /etc/init.d/openclash ] && /etc/init.d/openclash restart
'
```

回滚后 IoT 会重新进入 OpenClash 的代理/DNS 路径，仅在确认不再需要隔离时使用。

## 8. 常见错误

- **手工 `nft add rule` / `iptables -I`**：OpenClash 重启会被清掉，不要作为长期方案。
- **把 `lan_ac_mode` 设成 1（白名单）却只加 IoT**：结果会变成只有 IoT 走代理，和预期相反。
- **把 IoT 网关/DNS 指到 `192.168.80.1`**：AP dnsmasq 的上游是 `127.0.0.1#7874`，等于回到 OpenClash。
- **硬编码 `192.168.80.0/22`**：换设备/换 VLAN 前先用 `ip -4 addr show br-iotlan` 确认真实网段。
- **只看 `lan_interface_name`**：自动识别主 LAN 通常没问题，但黑名单才是显式、可验证的隔离。
- **忽略 IoT zone 的 forward 策略**：本网络 `.152` 的 `iotlan` zone 是 `forward REJECT`；如果 IoT 需要访问外网/主路由，那是 zone 转发策略问题，和 OpenClash 隔离是两件事，另行确认。

## 9. 相关文档

- [固件升级与发布流程](firmware-update-workflow.md)
- [PassWall/dnsmasq 残留上游问题](issues/2026-12-07-passwall-dnsmasq-stale-upstream.md)
- [mtwifi 无线页缓存问题](issues/2026-12-07-mtwifi-wireless-page-cache.md)
