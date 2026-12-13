# mt_wifi R1 现场基线（2026-12-13）

对象：SAEnguine R1 缓解补丁（9001–9004c）在 MT7981 四台设备上的运行基线。
用途：R2（9005/9006）性能、可靠性与回归对照；R1 72 小时观察起点。

## 版本与分支

```text
source base   974dbf4404  mtwifi-cfg-ucode: add AP MAC filters to quick settings
R1 commit     58d1943c97  mt_wifi: add SAEnguine R1 mitigations (9001-9004c)
LuCI commit   13ee175156  luci-app-mtwifi-cfg: bust browser cache after replacing wireless.js
fork branch   kaiwater/immortalwrt-mt798x-rebase  25.12-R1
fork tag      r1-driver-baseline -> 58d1943c97
firmware      ImmortalWrt 25.12-SNAPSHOT r6-974dbf4404（构建 20261213 054421）
kernel        6.12.118
mt_wifi       kmod-mt_wifi-6.12.118.7.6.7.3-r1（driver 7673）
```

## 设备基线

| 设备 | 型号 / board | 镜像 SHA256 | boot_id | entropy | mt_wifi.ko SHA256 |
|---|---|---|---|---|---|
| `.148` | RAX3000M 256M / `cmcc,rax3000m` | `b3dd0b66e005dd4b4000c4838245d47e9dbe61cbf22d819c76cb6100825c4725` | `a7a59fe6-8939-41d6-b625-f84dca9c46cb` | 256 | `825a136eb5a76d0d5f68a641bde510f3db1c47c15b7c86fa9a071e57213213a9` |
| `.146` | RAX3000M 128M / `cmcc,rax3000m` | `e6d1cbb39085762220d9f89915e85680c45001ecc82e701a9bfb4e60b799b9b0` | `0d6bbb1a-d6d3-44f0-a76e-cfa52706e449` | 256 | 同上 |
| `.144` | RAX3000Me 256M / `cmcc,rax3000me` | `07487e46b20cfcf44489fd9ebb112b82f5aa490bc8722dafc2e6be1e6d35efb3` | `5bea4cdf-1222-496b-8f2c-93c2339abb24` | 256 | 同上 |
| `.149` | WR30U stock / `xiaomi,mi-router-wr30u-stock` | `3d107504ac6be91841e5fc90c06f02b1802b08618bd3d679c503831878929652` | `d0021117-7548-43d1-95bc-031c67c1a5e3` | 256 | 同上 |

四台 `mt_wifi.ko` 完全一致，说明驱动镜像同一份；差异只在 target profile 与用户配置。

每台完整只读快照见同目录 `<设备>.txt`（无线配置中的 key/password/psk 已脱敏）。

## 构建输入指纹

```text
rax3000m-openclash-nopw128.config  a083656e0155eb6d907c242c19a7115120be0aaf8edcf1a2c4bd80b93f109e89
wr30u-minimal.config               fd47ed7c5c2a4fc9f0f2327ad8bd0b395275c44ae8a57eaffc3f3faf569afd06

9001 82b30138e793aad157596cf1b2a4618d377b2166f318065bcb0f8a66bbf7c359
9002 719a821ce6f0322db4b0ba7fa3cebafad78427bc91f13f753bfc2982daace15d
9003 2a60e6752f75f2a67b79bce6c2d743ec247ac85d43d6e2343e32cf806c559fc6
9004 af450d7e51794cd112a27ef89235c34f3497b2fde6d4086ae3d203d8115b166b
9004c 7903a926e814b26eb51eb0ffe8ed47ad30015920160528db9c2417bb2772843a
```

## 已知现象

- `.149` 启动后 2.4G 从 HE40 落到 HE20；`iwpriv ra0 set HtBw=1` 可立即恢复 HE40。
  驱动与固件正常，R1 五个补丁均不涉及带宽路径。属于启动配置/VIF 应用顺序问题，
  留作独立问题跟踪，不计入 R1 回归。
- `.146`/`.148` 5G 使用 `channel auto`，重启后信道可能变化（如 153 → 48），属正常 ACS 行为。
- `.149` 使用 `wr30u-minimal.config`，本轮不含 OpenClash/PassWall，符合“代理栈不优先”的测试口径。

## 复现命令

```sh
# 每台只读采集（输出已脱敏）
ssh root@<ip> '
  cat /etc/openwrt_release; ubus call system board; uname -a; uptime
  cat /proc/sys/kernel/random/entropy_avail
  cat /proc/sys/kernel/random/boot_id
  find /lib/modules -name "mt_wifi.ko*" -exec sha256sum {} \;
  apk list -I | grep -iE "mt_wifi|mtwifi|hostapd|wpad|wireless-regdb"
  for i in ra0 ra1 rax0 rax1; do iwinfo $i info; done
'
```

## 回滚

- `.148`：`build-20261208-3` 256M sysupgrade（sha256 `059740cc2c5e5ae6d4aeaa60604cac56a9a3c99281b2e0748e34e69af3b429dd`）。
- `.146`/`.144`/`.149`：刷机前配置备份与原始配置在 iCloud
  `OpenWrt-Backups/2026-12-13-mtwifi-test-{146,144,149}/`；原厂对应版本镜像可从构建仓库
  `build-20261208-3` / 12-06 构建取回。
