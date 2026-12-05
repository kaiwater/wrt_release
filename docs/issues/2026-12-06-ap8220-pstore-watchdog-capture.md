# [AP8220/ipq807x] 崩溃持久化抓取：ramoops 不跨重启，改用 mtdoops？

> 状态：调查中，方案待定（留给 GPT 讨论）
> 设备：AP8220-P3（IPQ8071A，2GB DDR4 改机，4MB SPI NOR + 128MB NAND）
> 版本：LibWrt 25.12-SNAPSHOT `r38385-4923bfe4d1 20261206 025135`，内核 6.12.118
> 关联：`2026-12-03-ap8220-intermittent-offline.md`、`2026-12-05-ap8220-ddr-hang-recovery.md`
> 脱敏：真实管理地址/MAC 只在 `sensitive/site.env`；本文用 P1/P2/P3 代称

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
| Flash | 4MB SPI NOR（bootloader/art/mtdoops 等） + 128MB NAND（整盘 UBI） |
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

新增 `wrt_core/deconfig/fragments/pstore.config`：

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
4. 板上有专用 `mtdoops` flash 分区（128 KiB），`kmod-mtdoops` 可启用，天然跨重启/断电保留，且只记 oops/panic。
5. 若是无 oops 的静默看门狗复位，ramoops/mtdoops 都抓不到；需要把 watchdog pretimeout 变成 panic，或做 flash 上的持久 console ring。

排除的可能：

- 不是 `max_reason`/`dump_oops` 过滤问题；
- 不是 record 区被 `ZAP_OLD` 清零（console 区才是）；
- 不是 U-Boot 的 `pstore check` 阻止启动（本机 U-Boot 没有该分支）。

## 方案选项（都需要重编 2G，只刷 P3）

### A. mtdoops（推荐作为基础）

- 启用 `CONFIG_PACKAGE_kmod-mtdoops=y`（内核 `CONFIG_MTD_OOPS=y`）。
- 让 mtdoops 指向专用分区：`mtdoops.mtddev=mtdoops`、`dump_oops=1`。
- 效果：oops/panic 写入 SPI NOR 上的 `mtdoops` 分区，跨重启/断电保留；只记 oops/panic，符合「不要整份 dmesg」。
- 读法：重启后 `mtdoops` 加载时会把上次 oops 打印到 dmesg；也可直接读 `/dev/mtd13`。
- 局限：抓不到「无 oops 的静默看门狗复位」。

### B. watchdog pretimeout → panic（配合 A，才能抓 watchdog 级复位）

- 启用 `CONFIG_WATCHDOG_PRETIMEOUT_GOV=y`，默认 governor 设为 `panic`。
- 效果：`qcom_wdt` 的 1s pretimeout 触发内核 panic → mtdoops 记录现场（含 dmesg 尾巴）。
- 风险：正常长耗时操作（如大写入）若 29s 未喂狗会主动 panic；需确认 procd 在升级/高负载时仍喂狗。

### C. flash 上的持久 console ring（抓静默卡死，但不是「只要 oops」）

- 用专用分区 + 限速环形日志，持续写最后若干 KB 控制台输出；断电/硬复位也能保留最后几行。
- 优点：连「无 oops 的静默看门狗」也能看到卡死前最后输出。
- 缺点：与「只要 oops，不要整份 dmesg」诉求冲突；有 flash 磨损与实现复杂度。
- 可考虑 `pstore_blk`（当前 `CONFIG_PSTORE_BLK` 未开）或自建小守护进程。

## 恢复

- P3 当前运行 `20261206 025135`（含 pstore/ramoops），功能正常；ramoops 虽不跨重启，但无副作用。
- U-Boot 无 `pstore check`，不会因 pstore 记录阻塞启动。
- 刷前备份：`backup-AP8220-P3-20261206.tar.gz`（sha 见上）。
- 可回滚镜像：`firmware-AP8220-2G-20261205.bin`（iCloud，pstore 之前版本）。
- P1/P2 未改动。

## 交接（给 GPT / 构建角色）

需要先决策：A 单独，还是 A+B 一起，还是先走 C。

若选 A / A+B，最小改动：

1. `wrt_core/deconfig/fragments/pstore.config` 增加：
   ```text
   CONFIG_PACKAGE_kmod-mtdoops=y
   ```
   （可保留 kmod-pstore/ramoops，或移除以免混淆。）
2. 配置 mtdoops 模块参数（OpenWrt 需要在 `/etc/modules.d/` 或
   `/etc/modules.conf` 里写 `options mtdoops mtddev=mtdoops dump_oops=1`，
   并确保启动时加载；具体方式待确认）。
3. 若做 B，改内核配置：
   ```text
   CONFIG_WATCHDOG_PRETIMEOUT_GOV=y
   CONFIG_WATCHDOG_PRETIMEOUT_DEFAULT_GOV_PANIC=y
   ```
   注意 `CONFIG_WATCHDOG_NOWAYOUT` 当前未开。
4. 重编 `aliyun_ap8220_2g_libwrt`，只刷 P3；刷前 `sysupgrade -b` 备份。
5. 验证：panic 后重启，检查 `/dev/mtd13` / dmesg 是否出现上次 oops；再验证静默看门狗场景（可选）。

## 开放问题（留给 GPT）

1. AP8220 的 DDR training 是否可跳过（warm reset / fast boot）？若能，ramoops 是否可行？
2. `mtdoops` 在 OpenWrt 上正确的模块参数注入方式与分区选择（`mtddev` 名字 vs `mtddevnum`）。
3. `CONFIG_WATCHDOG_PRETIMEOUT_GOV` 打开后，`qcom_wdt` 的 pretimeout 是否真的会走 panic governor？
   是否需要在 DTS 或驱动里额外配置？
4. 能否用 `pstore_blk` + 专用 flash 分区实现「持久 console + oops」而避免自建守护进程？
5. 若要抓「静默看门狗」，flash 写磨损与实时性如何权衡（限速、只在 pretimeout 时落盘等）。

## 参考

- 社区：<https://forum.openwrt.org/t/get-ramoops-mtdoops-or-mtdpstore-working-on-more-devices/212316>
- 内核源码：`fs/pstore/ram.c`、`fs/pstore/ram_core.c`、`drivers/mtd/mtdoops.c`
- 本仓库相关 case：`2026-12-03-ap8220-intermittent-offline.md`（其「后续」已建议用 mtdoops，并提醒不要用 ramoops + U-Boot pstore 分支）、`2026-12-05-ap8220-ddr-hang-recovery.md`
- 配置：`wrt_core/deconfig/fragments/pstore.config`、`wrt_core/compilecfg/aliyun_ap8220_2g_libwrt.ini`
