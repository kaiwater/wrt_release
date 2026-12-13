# 上游 042–056 基线四台落地（R4）

日期：2026-12-13 23:30
基线：`25.12-upstream-security` = `6f52f74ec1`（chasey `b011f5a826` + 本地板级/dropbear/8001）
构建：`/mnt/qnap/logs/rax-set-20261213-223159`（`SKIP_SYNC=1`，未走 `sync-rax-sources.sh`）

## 镜像

| 设备 | 文件 | SHA-256 | 大小 |
|---|---|---|---|
| `.148` RAX3000M 256M | `rax3000m-256m-squashfs-sysupgrade.itb` | `bbada88e620235869d65b104482bb574293dc0b35053bc8a46bb877c5689915d` | 72M |
| `.146` RAX3000M 128M | `cmcc_rax3000m-squashfs-sysupgrade.itb` | `903425268676b465082fe92bc1ea62f3f14f1880d366dbe2b5a979321f41b0a3` | 61M |
| `.144` RAX3000Me 256M | `rax3000me-256m-squashfs-sysupgrade.itb` | `e998adb2a8729f0c615940c14452e111e528d76e842898f692c36250b2b614d4` | 61M |
| `.149` WR30U stock | `wr30u-stock-squashfs-sysupgrade.bin` | `4ed8960136aaf95270fdbeab451436b8fa15510101224793188815acd88209be` | 25M |

四台统一：

```text
DISTRIB_REVISION     r23-6f52f74ec1
mt_wifi.ko           c692c8a281e3d31dcf327b611e165c01728562d56406baf1cf354a369732ad68
/usr/sbin/wpad       89cb8ca27ccdb53ad865a556fb9be5999d761da69796ead3458867fbdadcb6c1
```

`.148` 先刷的是 `build-rax-256-test.sh` 产物（`r22+1-b011f5a826`，69M，
额外强制安装了 diskman/ksmbd/USB serial/xray-core）。为保持四台镜像一致，
23:18 用 set 构建的 256M 镜像重刷，现为 `r23-6f52f74ec1`，多出的包已消失。

## 验收

| 项目 | `.148` | `.146` | `.144` | `.149` |
|---|---|---|---|---|
| 启动/SSID | 4 SSID 正常 | 4 SSID 正常 | 4 SSID 正常 | 2 SSID 正常 |
| DNS | 通过 | 通过 | 通过 | 通过 |
| OpenClash | 运行 | 运行 | 运行 | 不适用 |
| Oops/BUG/panic/soft lockup | 0 | 0 | 0 | 0 |

`.148` 额外：

- `wifi reload`：4 SSID 恢复，无异常。
- 5G WPA3-SAE（`.149` 作 STA，`apclix0`）：冷启动首连成功；3 轮 down/up +
  15 轮快速重连全部关联成功。此项在 test 镜像上完成，重刷后 ko/wpad 相同。
- 2.4G WPA2/WPA3 mixed（`.149` 作 STA，`apcli0`）：用正确 IoT 密钥后关联成功，
  3 轮 down/up 正常。该 SSID 属 `iotlan` 隔离网络，ping `.148` 管理地址不通属预期。

## 关于 status 53

AP 重启后日志出现一次 `APBuildAssociation invalid status code(53)`，来源是
Apple 客户端 `58:b6:23:77:eb:d3` 携带旧 PMKID 关联。AP 拒绝后客户端回退完整
SAE 并连上。属于 PMKSA 在 AP 重启后的正常失效回退，测试 STA 未复现。

## 备份

- `.148`：`OpenWrt-Backups/2026-12-13-mtwifi-test-upstream-148/`（刷上游前）
- `.146`：`OpenWrt-Backups/2026-12-13-mtwifi-upstream-r4-146/config.tgz`
- `.144`：`OpenWrt-Backups/2026-12-13-mtwifi-upstream-r4-144/config.tgz`
- `.149`：`OpenWrt-Backups/2026-12-13-mtwifi-upstream-r4-149/config.tgz`

`.148` 仍在 `/root/up-soak.log` 每 5 分钟记录内存/load/Oops/RCU。

## 发布

已发布到 `kaiwater/immortalwrt-mt798x-build`：

```text
build-20261213-5
https://github.com/kaiwater/immortalwrt-mt798x-build/releases/tag/build-20261213-5
```

资产：四台 sysupgrade 镜像 + `sha256sums`。release note 同时列出上游 042–056
各项安全变更。本次未上传 initramfs/recovery 和 uboot/preloader。

## 待观察

- 上游 055 的 SAE 实例删除/过期路径（回调内删除、timer 生命周期）继续观察；
  目前 15 轮快速重连未触发异常。
- 上游 054 的 SA-Query 在手机休眠唤醒/漫游时的等待时间。
- 若后续出现 SAE 卡死或 timer 告警，再评估把 v5 的 destroying/延迟回收方案
  以最小补丁形式叠加到 055 之上。
