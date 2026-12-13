# mt_wifi R3 四台 rollout（2026-12-13）

分支：`25.12-R2`（R3 增量），fork HEAD `84a88d2`。
构建：`rax-set-20261213-201327`，source `5636de09df`。
四台 `mt_wifi.ko` 均为 `8c9ca13a4f22cb3657607af3f8203f1fd7b2864321f5d7110b2a8b57df3b5246`（与 R2 的 `e411…` 不同）。

## 镜像与设备

| 设备 | 型号/布局 | 镜像 SHA256 | 结果 |
|---|---|---|---|
| `.148` | RAX3000M 256M | `b57dd5f60223ab45153998dc31faff803c6492843a7d6281502776377abd6f06` | R3，保持最新 |
| `.146` | RAX3000M 128M | `78ef9789b2ea551727652696ab1642e52bdcd2869e50756501e87f91a8e3a606` | R3 |
| `.144` | RAX3000Me 256M | `9882fa92e41a0ae3a0d788c4779a699da09df40c0f5d18e6d78b8ae6eb3a538e` | R3 |
| `.149` | WR30U stock | `acf841f53113fa2c7c75a45aa1b9b8354dfb212b3f57c15ab2f5218a9f11fcc0` | R3 |

四台版本：

```text
DISTRIB_REVISION     r0+10-5636de09df
DISTRIB_DESCRIPTION  ImmortalWrt 25.12-SNAPSHOT r0-5636de0 20261213 201327
```

## 验收

| 设备 | 4 SSID/双频 | DAT | DNS | OpenClash | 异常 |
|---|---|---|---|---|---|
| `.148` | 通过 | 与 R2 前一致 | 通过 | 通过 | 无 |
| `.146` | 通过 | 与刷机前一致 | 通过 | 通过 | 无 |
| `.144` | 通过 | 与刷机前一致 | 通过 | 通过 | 无 |
| `.149` | 通过 | ACS 信道 13→12 导致 DAT 变化；SSID/密钥/network 与备份一致 | 通过 | 不适用（minimal） | 无 |

`.148` 另做了 WPA3-SAE 客户端接入、DHCP、ping AP 验证；`.146`/`.144` 保持原 AP 配置。

## 备份

- `.146`：`OpenWrt-Backups/2026-12-13-mtwifi-test-r3-146/`
- `.144`：`OpenWrt-Backups/2026-12-13-mtwifi-test-r3-144/`
- `.149`：`OpenWrt-Backups/2026-12-13-mtwifi-test-r3-149/`
- `.148`：`OpenWrt-Backups/2026-12-13-mtwifi-test-r2-148/`（R3 前备份）

## 说明

- `.148` 首次 sysupgrade 在保存配置阶段失败一次，重试成功；镜像与配置均校验通过。
- `.149` 的 `DBDC_card0.dat` / `mt7981.dbdc.b0/b1.dat` 变化来自 2.4G ACS 信道变化，不是配置丢失。
- 9015 SAE timer 生命周期仍未实施，按设计文档留到下一轮；本轮不声称该项已修复。

## 后续基线切换（2026-12-13 22:10）

上游 chasey 在 25.12 合入 042–056 安全补丁后，`.148` 已单独切到
`25.12-upstream-security`（`b011f5a826` + 本地板级/dropbear/8001 温度补丁），
不再使用本轮 9001–9021。详见
`2026-12-13-mtwifi-upstream-042-056-decision.md`。

`.146/.144/.149` 暂时保持本页 R3 镜像，等 `.148` 观察期通过后再统一切基线。
