# [AP8220/ipq807x] 崩溃持久化抓取：ramoops 不跨重启，改用 mtdoops？

> 状态：已放弃（2026-12-06；ramoops 不跨 DDR 重训，需 QSDK/bootloader 配合，代价过高）
> 设备：AP8220-P3（IPQ8071A，2GB DDR4 改机，4MB SPI NOR + 512 MiB NAND）
> 版本：LibWrt 25.12-SNAPSHOT `r38385-4923bfe4d1 20261206 025135`，内核 6.12.118
> 关联：`2026-12-03-ap8220-intermittent-offline.md`、`2026-12-05-ap8220-ddr-hang-recovery.md`
> 脱敏：真实管理地址/MAC 只在 `sensitive/site.env`；本文用 P1/P2/P3 代称

## 最终结论：放弃（2026-12-06）

- 受控 panic 后 `/sys/fs/pstore` 为空；AP8220 每次复位都会跑 SBL1/DDR training，
  把 `0x51100000` 的保留 RAM 清掉。
- 要让 ramoops 活下来，必须让 PBL/SBL1/U-Boot 不清/不重训该区域（或搬走），
  这需要 QSDK/厂商 bootloader；stock U-Boot 做不到。
- 因此它不是 MTK 那种开箱即用方案。决定**放弃崩溃持久化抓取**，只保留：
  - 米家插座自愈（恢复）；
  - Graylog 里的自愈动作日志。
- 已从 2G profile 移除 `pstore`；P3 上已卸载 pstore/ramoops；`mtdoops` 分区未使用。

## 决策摘要（2026-12-06，GPT 讨论后更新）

> P3 暂保留 `20261206 025135` 在线。下一版优先做 **C（低写入量 flash 事件环）**；
> **A（mtdoops）仅用于「不触发 panic、系统继续运行」的 Oops 收集**；
> **B（watchdog pretimeout→panic）暂不开启**。

原因：本仓库内核 6.12.118 中，SPI-NOR 核心没有注册 `_panic_write`，
`mtd_panic_write()` 在缺少该回调时返回 `-EOPNOTSUPP`；`mtdoops` 在 panic 上下文
调用 `mtd_panic_write()` 失败并打印 `Cannot write from panic without panic_write`。
本机 `panic_on_oops=1`，任何 oops 都会立即转 panic，所以 A 实际上抓不到 panic；
B 即使触发 panic 也无法落盘。能落盘的只有 C——在系统还能调度时提前提交记录。

连续逐行 console 交给外部串口；板载 NOR 只保存有诊断价值的事件和低频心跳。

## 现象

AP8220 系列存在「无 shutdown 记录的间歇性失联 / 自动重启」，疑似 watchdog 级复位。
目标：在 P3（测试机）上启用**持久化**的崩溃记录，尽量只记录 oops/panic，
不要整份 dmesg，以便定位复位前的内核状态。

本次先验证 pstore/ramoops 能否在 P3 上跨重启保留记录。

## 环境

| 项 | 值 |
|---|---|
| 设备 | AP8220-P3（2GB 改机，测试机，`2G` profile） |
| SoC | Qualcomm IPQ8071A |
| Flash | 4MB SPI NOR（14 分区） + 512 MiB NAND（MT29F4G08，SLC，擦除块 128 KiB，整盘 UBI） |
| 固件 | LibWrt 25.12-SNAPSHOT |
| 内核 | 6.12.118 |
| U-Boot | 2016.01（`bootcmd=mw 0x0102E004 0x2; bootipq`，无 `pstore check`） |
| 看门狗 | `qcom_wdt` 30s，pretimeout 1s，由 `procd`（pid 1，持有 `/watchdog`）喂 |
| 电源 | 12V/2A DC 或 802.3at PoE |

## 证据

### 1. 分区与低层状态（无异常交错）

```text
NAND 512 MiB：mtd0 "rootfs" 整盘 UBI
SPI NOR 4 MiB：mtd1–mtd14（sbl1/mibib/qsee/appsbl/art/mtdoops/priv_data1 等）
UBI：4 个卷（kernel 5.4M / rootfs 73.1M / rootfs_data 406.9M / layout）
     bad PEBs 0，corrupted PEBs 0，max erase count 14
启动日志：UBIFS (ubi0:2): recovery needed → recovery completed
```

结论：没有分区重叠/交错；`recovery needed` 说明上次不是干净关机，但已自动恢复。

### 2. 设备树已有 ramoops 节点

来自 `target/linux/qualcommax/patches-6.12/0102-arm64-dts-ipq8074-add-reserved-memory-nodes.patch`：

```text
ramoops_region: ramoops@51100000 {
    reg = <0x0 0x51100000 0x0 0x100000>;   // 1 MiB
    no-map;
    record-size  = <0x4000>;               // 16 KiB（oops/panic）
    console-size = <0x4000>;               // 16 KiB（控制台尾巴）
};
```

### 3. 本次改动：只给 2G profile 加 pstore

新增 `wrt_core/deconfig/fragments/pstore.config`（已于 2026-12-06 移除）：

```text
CONFIG_PACKAGE_kmod-pstore=y
CONFIG_PACKAGE_kmod-ramoops=y
# CONFIG_PSTORE_PMSG is not set
# CONFIG_PSTORE_FTRACE is not set
```

`wrt_core/compilecfg/aliyun_ap8220_2g_libwrt.ini` 的 `CONFIG_FRAGMENTS` 末尾追加 `pstore`。
P1/P2 的 1G profile 不含该片段，不受影响。

构建后内核 `.config` 实际生效（OpenWrt 认包名，不认裸 `CONFIG_PSTORE=y`）：

```text
CONFIG_PSTORE=m
CONFIG_PSTORE_RAM=m
CONFIG_PSTORE_CONSOLE=y
# CONFIG_PSTORE_PMSG is not set
STRICT_DEVMEM 未开（IO_STRICT_DEVMEM 缺省=n）
```

产物：

```text
artifacts/aliyun_ap8220_2g_libwrt/libwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-sysupgrade.bin
大小 82,340,114 字节
sha256 2747ee8d173c64344a2a7d615e407bb4a9e6ea29b4e868ab245b40ec327637e5
```

已刷入 P3。刷前配置备份：

```text
backup-AP8220-P3-20261206.tar.gz
sha256 94dfadcb92ecb3bfdf949007df1acfa3452c468b1890beefdc813331fe0298a0
```

### 4. 刷后运行态：ramoops 注册成功

```text
/sys/fs/pstore: pstore on /sys/fs/pstore type pstore (rw,...)

/sys/module/ramoops/parameters/:
  record_size   = 16384
  console_size  = 16384
  mem_address   = 1360003072   // 0x51100000
  mem_size      = 1048576
  ecc           = 0
  max_reason    = 2            // KMSG_DUMP_OOPS
  dump_oops     = -1

dmesg:
  OF: reserved mem: 0x51100000..0x511fffff (1024 KiB) nomap non-reusable ramoops@51100000
  pstore: Registered ramoops as persistent store backend
  printk: legacy console [ramoops-1] enabled
  ramoops: using 0x100000@0x51100000, ecc: 0
```

参数与设备树一致，`max_reason=2` 表示 panic(reason=1) 也在记录范围内，不是过滤问题。

### 5. 受控 panic 实验：跨不过重启

```text
05:21:16  echo c > /proc/sysrq-trigger（sysrq=1，panic=3，panic_on_oops=1）
05:21:35  内核启动（约 19s 后）→ 确认是 panic=3 正常重启，不是 30s 硬件看门狗
重启后    /sys/fs/pstore 为空，record 区没有保留任何记录
```

### 6. 源码确认：record 区本应持久，console 区每次启动清零

在 `fs/pstore/ram.c`（内核 6.12.118）：

```text
dmesg(record) 区：ramoops_init_przs(..., flags=0)          // 不带 ZAP_OLD，设计上跨重启保留
console 区：     ramoops_init_prz(..., PRZ_FLAG_ZAP_OLD)     // 每次启动主动清零
pmsg 区：        ramoops_init_prz(..., PRZ_FLAG_ZAP_OLD)
```

`max_reason` 默认值（`ram.c`）：

```text
ramoops_max_reason = -1, ramoops_dump_oops = -1
若都未设置 → pdata.max_reason = KMSG_DUMP_OOPS (=2)
// kmsg_dump_reason: UNDEF=0, PANIC=1, OOPS=2, EMERG=3, SHUTDOWN=4
// panic(1) <= 2，应当会被记录
```

因此 record 区为空，不是因为被驱动清零，也不是被 `max_reason` 过滤。

### 7. 最可能原因：每次启动 DDR training 重写 RAM

- `2026-12-05-ap8220-ddr-hang-recovery.md` 记录：AP8220 每次启动都会执行 `do ddr sanity test` 与 `HAL DDR Training`。
- ramoops 依赖「RAM 内容跨重启保留」；DDR training 会对 `0x51100000` 附近 RAM 写入测试图样，等于把它清掉。
- 这也解释了为什么这次 panic 重启仅 19s、没有任何 DDR 卡顿，record 区仍为空。
- 备注：`/dev/mem` 被内核拒绝（读取返回 0 字节），无法直接 dump 该物理区域做二次确认。

### 8. 板上已有 mtdoops 专用分区

```text
mtd13  "mtdoops"  131072 字节（0x20000）  SPI NOR  可写
当前内容：全 0xFF（空）
kmod-mtdoops 可用（KernelPackage/mtdoops，KCONFIG=CONFIG_MTD_OOPS）
当前 CONFIG_MTD_OOPS 未开
mtdoops 模块参数：record_size / mtddev（按名字选分区）/ dump_oops
```

`ipq8071-ap8220.dts` 里 `partition@3d0000 { label = "mtdoops"; reg = <0x3d0000 0x20000>; }`。

### 9. 看门狗相关

```text
/sys/class/watchdog/watchdog0: state=active, timeout=30, pretimeout=1
pretimeout_governor=(none)         // 内核未启用 governor 机制
喂狗者：procd (pid 1, fd -> /watchdog)
内核配置：CONFIG_WATCHDOG_CORE=y
          CONFIG_WATCHDOG_PRETIMEOUT_GOV 未开
```

含义：当前如果 procd/系统卡死导致 pre-timeout，**不会触发 panic**，30s 后直接硬复位；
这类「静默看门狗复位」没有任何 oops，ramoops 和 mtdoops 都抓不到。

### 10. SPI-NOR 无 `_panic_write`（决定 A/B 取舍的关键）

在本仓库内核 6.12.118 源码中复核：

```text
drivers/mtd/spi-nor/：未注册 _panic_write
drivers/mtd/mtdcore.c: mtd_panic_write()
    if (!master->_panic_write) return -EOPNOTSUPP;
drivers/mtd/mtdoops.c: mtdoops_write(..., panic)
    if (panic) ret = mtd_panic_write(...);
    else       ret = mtd_write(...);
    失败时：pr_err("Cannot write from panic without panic_write\n");
```

→ mtdoops 只能在「非 panic、由工作队列调度」的路径写 SPI-NOR；panic 上下文写不进去。
除非本构建额外实现了 SPI-NOR panic write 并端到端验证，否则 A 不能作为 panic/看门狗黑匣子。

### 11. P3 实机可读的复位/开机原因（2026-12-06 探测）

```text
/sys/class/watchdog/watchdog0/bootstatus = 0   // 本次正常/上电启动，无 WDIOF_CARDRESET
bootstatus_source                              // 不存在（6.12.118 未暴露）
dmesg                                          // 无 PON / IMEM / restart reason 打印
/proc/device-tree、/sys                        // 未见 imem / pon / restart_reason 节点或文件
qcom-wdt 源码                                  // probe 时读 WDT_STS bit0 → bootstatus=WDIOF_CARDRESET，且不清 bit
```

→ 本机 `RESET_INFO` 实际只有 watchdog `bootstatus` 可读，其余记 `unavailable`；
C 必须同时持久化「上轮是否请求重启」，不能只靠 bootstatus 判因。

## 假设

- H1：ramoops 记录写失败（社区 `writing error (-28)`）——部分可能，但即便如此也跨不过 DDR training。
- H2：ramoops 写成功，但重启时 RAM 被 DDR training 清掉——**最符合现有证据**。
- H3：console 区能帮忙——不成立，`PRZ_FLAG_ZAP_OLD` 每次启动主动清零。
- H4：这些复位是静默看门狗（无 oops）——现有文档已排除 OOM/计划任务/干净关机，H4 仍待证。

## 结论

确认的事实：

1. pstore/ramoops 在 P3 上能注册、能映射 `0x51100000`，但没有跨 panic 重启保留记录。
2. record 区设计上持久、console 区设计上每次清零；record 仍为空 → 指向 RAM 在启动时被 DDR training 重写。
3. **ramoops 在 AP8220 上不能作为跨重启的崩溃抓取方案。**
4. 板上有专用 `mtdoops` flash 分区（128 KiB），`kmod-mtdoops` 可启用；但 SPI-NOR 无 `_panic_write`，
   而本机 `panic_on_oops=1`，所以 A 实际上抓不到 panic，只能用于「不触发 panic、系统继续运行」的 Oops。
5. 无 oops 的静默看门狗复位，ramoops/mtdoops 都抓不到；且 panic 本身也落不了 NOR。
   → **优先做 C（系统可调度时提前提交的 flash 事件环），而不是 A/B。**

排除的可能：

- 不是 `max_reason`/`dump_oops` 过滤问题；
- 不是 record 区被 `ZAP_OLD` 清零（console 区才是）；
- 不是 U-Boot 的 `pstore check` 阻止启动（本机 U-Boot 没有该分支）。

## 方案选项（都需要重编 2G，只刷 P3）

### A. mtdoops（仅 Oops，不能作为 panic 黑匣子）

- 启用 `CONFIG_PACKAGE_kmod-mtdoops=y`（内核 `CONFIG_MTD_OOPS=y`）。
- 让 mtdoops 指向专用分区：`mtdoops.mtddev=mtdoops`、`dump_oops=1`。
- 效果：仅「非 panic、系统继续运行」的 Oops 可写入 SPI NOR；panic 上下文因 SPI-NOR 无 `_panic_write` 写不进去。仍是 oops-only，符合「不要整份 dmesg」。
- 读法：重启后 `mtdoops` 加载时会把上次 oops 打印到 dmesg；也可直接读 `/dev/mtd13`。
- 局限：抓不到「无 oops 的静默看门狗复位」。

### B. watchdog pretimeout → panic（暂缓）

- 启用 `CONFIG_WATCHDOG_PRETIMEOUT_GOV=y`，默认 governor 设为 `panic`。
- 效果：`qcom_wdt` 的 1s pretimeout 触发内核 panic；但 SPI-NOR 无 `_panic_write`，panic 现场落不了 NOR（除非有已隔离的串口）。
- 风险：正常长耗时操作（如大写入）若 29s 未喂狗会主动 panic；需确认 procd 在升级/高负载时仍喂狗。

### C. flash 上的持久事件环（决策：优先）

- 用现有 `mtdoops` 分区（128 KiB）做 256 B 定长事件环，系统可调度时提交。
- 断电/硬复位能保留**最后一条成功提交的事件及此前有效记录**；不是「最后几行 console」。
- 连续逐行 console 不写 NOR；需要秒级现场输出时另用隔离串口，不作为验收前提。
- 详细设计见下方「C 最终设计」。

## 恢复

- P3 当前运行 `20261206 025135`（含 pstore/ramoops），功能正常；ramoops 虽不跨重启，但无副作用。
- U-Boot 无 `pstore check`，不会因 pstore 记录阻塞启动。
- 刷前备份：`backup-AP8220-P3-20261206.tar.gz`（sha 见上）。
- 可回滚镜像：`firmware-AP8220-2G-20261205.bin`（iCloud，pstore 之前版本）。
- P1/P2 未改动。

## C 最终设计（2026-12-06 GPT 收敛）

### 现场验收（只做两项）

```text
1. 普通重启一次
2. 短掉电一次
恢复后只从板载 NOR 按 boot_id + 全局 seq 读回
串口 / Graylog / 人为 panic 均不参与验收
```

P3 保持 `20261206 025135`；验收前不重编、不刷机。

### 记录分区与格式（按 P3 实机定稿）

```text
分区：mtd13 "mtdoops"，0x3d0000，128 KiB（0x20000），C 独占
擦除粒度：64 KiB（0x10000）→ 2 个擦除块 × 256 槽 = 512 槽
记录：256 B 定长；magic/版本/类型/标志 8B、seq 8B、boot_id 16B、
      CLOCK_BOOTTIME 8B、UTC 8B、长度/保留 4B、负载 200B、CRC32C 4B
轮转：两块写满后擦除最老整块，一次淘汰 256 条
留存：纯 5 分钟心跳下，刚回收旧块约 21h20m，两块写满约 42h40m
```

### 启动记录与复位判因

- 每次 Linux 启动先提交 `BOOT`（带构建号）。
- 再采集硬件复位信息；驱动稍后就绪时，在同一 `boot_id` 下追加 `RESET_INFO`。
- 优先保存 watchdog `bootstatus` 的**来源、原值、读取状态**。
- IMEM、PMIC PON/POFF 只采集本机有明确含义的驱动快照；读不到记 `unavailable`，
  读到零记「无肯定标志」。

### qcom-wdt 的坑（6.12.118）

- `qcom-wdt` 依据 `WDT_STS` bit 0 上报 `WDIOF_CARDRESET`。
- 同一驱动也可在**软件请求重启**时主动触发 watchdog bite。
- 所以 C 分开记录：「上轮是否请求重启」与「硬件报告了哪种复位机制」。
- 普通重启验收拿到的原值，就是 P3 自己的第一份对照。

### 失联 vs 开机：两个问题分开

- 「最初失联原因」≠「最后一次开机原因」。
- 若网络失联期间**同一 `boot_id` 仍有心跳提交**，说明那些时刻 Linux 用户态仍可运行；
  这是比「下一轮读到 power_on」更有辨别力的板载证据。
- 人工断电恢复后的 `power_on` 只解释恢复后的启动，不解释最初失联。

### 边界（必须写进文档）

- 复位原因不可读时，**C 单独只能给时间边界，不能判因**。
- 最后一条有效记录 = 最后已知可调度时刻；新 `BOOT` = 已重新进入 Linux 的上界。
- 5 分钟心跳间隔**不能**当成故障时间误差上限。

### 串口策略

- 现场默认不接普通 USB-TTL。
- 将来若用：电气隔离、只收 AP TX、适配器 TX/VCC 悬空、记录机独立供电，
  并避免地线旁路隔离；不作为 C 的验收前提。

## 交接（给 GPT / 构建角色）

已决策：**先做 C**；A 可选（仅 Oops）；B 暂缓。

- C 是用户态守护进程（run/status/dump 三模式，run 单实例可写，status/dump 只读），
  由 procd 管理；不改内核、不启用 pstore_blk、不碰 SBL1/CDT/watchdog 时序。
- 只给 P3 的 2G 构建加入该程序与启动脚本；P1/P2 不受影响。
- 写入量/擦除验收：全 0xff 起步，前 512 条顺序写 0 次擦除；第 513 条前擦 0x00000，
  第 769 条前擦 0x10000；重启守护、status、dump 不得新增擦除。
- 读命令全程只读；遇到坏尾/未知格式转只读并允许导出。

### 若要重新考虑 A/B

唯一条件：本次实际构建有额外的 SPI-NOR panic write 支持，并在同板完成
「受控 panic → 重启 → 从 NOR 读回带标记的 panic 日志」的端到端验证。
在此之前，panic 落盘能力未经证实，B 没有取证收益。

## 开放问题（2026-12-06 更新）

已收敛：分区（mtdoops 独占）、格式（256 B/512 槽）、擦除（64 KiB × 2）、
验收（普通重启 + 短掉电）、串口策略（不作为前提）。剩余：

1. 本机 watchdog `bootstatus` / IMEM / PMIC PON 到底能读到哪些字段？
   需在 P3 上逐项实测并记录「来源/原值/读取状态」。
2. qcom-wdt 在软件请求重启时触发 watchdog bite 的具体路径，是否会让普通重启
   也报 `WDIOF_CARDRESET`；用普通重启验收的原值作对照。
3. 用户态守护的实现与打包方式（源码、构建集成、procd 启动脚本）。
4. （保留）DDR training 是否可跳过；若可，ramoops 是否重新可行。

## 参考

- 社区：<https://forum.openwrt.org/t/get-ramoops-mtdoops-or-mtdpstore-working-on-more-devices/212316>
- 内核源码：`fs/pstore/ram.c`、`fs/pstore/ram_core.c`、`drivers/mtd/mtdoops.c`、`drivers/watchdog/qcom-wdt.c`
- 现场验收补充文档：GPT 会话内 `ap8220-p3-c-acceptance.md`（私有库，未入库）
- 本仓库相关 case：`2026-12-03-ap8220-intermittent-offline.md`（其「后续」已建议用 mtdoops，并提醒不要用 ramoops + U-Boot pstore 分支）、`2026-12-05-ap8220-ddr-hang-recovery.md`
- 配置：`wrt_core/compilecfg/aliyun_ap8220_2g_libwrt.ini`（`pstore` 片段已于 2026-12-06 移除）

## TODO（2026-12-06，收尾）

### 崩溃持久化抓取（已放弃）
- [x] 结论：ramoops 不跨 DDR 重训；需 QSDK/bootloader，代价过高
- [x] 从 2G profile 移除 `pstore`
- [x] P3 卸载 pstore/ramoops，移除 `/etc/modules.d/30-*`
- [x] `mtdoops` 分区保持未使用（不写 flash）

### 自愈（米家插座，已上线）
- [x] 插座定位 / 本地 miIO 工具 / LuCI 命令
- [x] 当前 token 已更新到 `/etc/miio-plug.conf`（0600）
- [x] cron `check` 已启用；`pause`/`resume`、`pending_on`、`get=on` 已验收
- [x] token 只放本机 0600 配置，不进仓库

### 研究/待定
- [x] DDR training 不可跳过（stock U-Boot），不再继续
