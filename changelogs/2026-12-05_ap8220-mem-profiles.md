# 2026-12-05 — AP8220 2G / 1G 内存档位

## 2G profile（AP8220-P3）

新增 device profile：

```text
wrt_core/compilecfg/aliyun_ap8220_2g_libwrt.ini
wrt_core/deconfig/aliyun_ap8220_2g_libwrt.config
wrt_core/deconfig/fragments/nss_mem_1g.config
wrt_core/deconfig/fragments/openclash_extra.config
```

档位：

```text
IPQ_MEM_PROFILE=1024
KERNEL_IPQ_MEM_PROFILE=1024
ATH11K_MEM_PROFILE=1G
NSS_MEM_PROFILE=HIGH
```

OpenClash 与 PassWall 同时安装；OpenClash 默认关闭，避免两边同时接管
dnsmasq/防火墙。构建：

```text
26.12.05_02.15.54_aliyun_ap8220_2g_libwrt
```

P3 已刷入并验收：FW memory mode 0、12 个无线接口、regd 无 ch14、
ksmbd 正常；PassWall 正常，OpenClash 已安装但 disabled。

## 1G profile（AP8220-P1）

新增 `nss_ipq_512` 片段，1G 机型从 IPQ 256 调到 512：

```text
IPQ_MEM_PROFILE=512
KERNEL_IPQ_MEM_PROFILE=512
ATH11K_MEM_PROFILE=512M   （不变）
NSS_MEM_PROFILE=HIGH      （不变）
```

构建：

```text
26.12.05_10.00.28_aliyun_ap8220_libwrt
```

P1 已刷入并验收：FW memory mode 1、12 个无线接口、regd 无 ch14、
ksmbd 正常、PassWall/DNS 正常。P2 为生产设备，等手动通知后再升级。

## 备注

P1 第一次 `sysupgrade` 在 “Saving config files” 阶段失败：
`/tmp/sysupgrade.conffiles` 不存在，原因是 `sysupgrade` 的
“Edit config file list” 交互提示在非交互 SSH 下仍执行了 `vi`。
临时改 `/sbin/sysupgrade` 去掉该提示后重试成功；P2 升级前需要同样处理，
或用可交互终端运行。
