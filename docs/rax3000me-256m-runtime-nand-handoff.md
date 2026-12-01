# RAX3000Me 256 MiB 改造：initramfs 运行期挂载 NAND 交接文档

> 面向接手这台机器的 agent / 人。目标：在 **initramfs（recovery）运行期**让内核看见 SPI NAND，
> 进而 `sysupgrade` 写入 256 MiB 正式版。文档里的命令都已经在现场执行过，结论按“证据 → 推论”写。
>
> 最后更新：2026-12-01（写于 rebound 过程中，设备仍停留在旧 initramfs）

---

## 0. TL;DR

```text
1. 这台机器的 NAND 驱动本身没问题，问题是内核 DT 里没有 spi_nand@0 节点。
   me 的 base DTS 把 spi@1100a000 标成 status="disabled"，flash 节点在 overlay 里。
2. U-Boot 的 bootconf 点名要 overlay "mt7981b-cmcc-rax3000m-nand"，
   但当前镜像里没有这个名字 → U-Boot 静默跳过 → spi@1100a000 保持 disabled → 没有 /proc/mtd。
3. 在“当前这个 initramfs”里**无法**把 NAND 挂起来：平台设备都不存在，
   没有 configfs overlay、没有 kexec、没有可加载的 snand 模块。
4. 正确做法是启动一个 config-1 的 base DTS 里就带 NAND 的 initramfs（full-DTS 构建），
   起来后 /proc/mtd 自动出现，UBI 自动 attach，不需要“手动挂载”。
5. 现在缺的只是“怎么把这张 initramfs 送进设备”：TFTP 进不去（boot_ubi 短路），
   只能走串口（U-Boot 命令行 / mtk_uartboot）。
```

---

## 1. 设备与环境现状

| 项 | 值 |
| --- | --- |
| 型号 | CMCC RAX3000Me（MT7981B，512 MiB RAM，256 MiB SPI NAND，无 USB 版） |
| NAND | `spi-nand spi0.0: Micron SPI NAND ... 256 MiB` |
| 运行中系统 | ImmortalWrt 25.12-SNAPSHOT `r0-458d2f7`，kernel `6.12.116`，**initramfs**（`/` 是 tmpfs） |
| 设备地址 | `192.168.1.1`（initramfs 默认 lan），root 可 SSH（免密 key） |
| U-Boot | `2024.10-ImmortalWrt-r33451-5531f6bc76a3`（未刷 256M 版 FIP） |
| U-Boot bootconf | `config-1#mt7981b-cmcc-rax3000m-nand#mt7981b-cmcc-rax3000me-nousb` |
| 目标布局 | `ubi = <0x580000 0xfa80000>`（约 250 MiB），fip 在 `0x380000`，factory 在 `0x180000` |

### 1.1 怎么从 Mac/VM 访问

设备只挂在 138 的 USB 网卡上（网卡名以 `enx` 开头），Mac 直连经常不通，统一走 138：

```bash
PX="ssh -F $HOME/.lima/lima-build/ssh.config -o ControlMaster=no -o ControlPath=none lima-build nc %h %p"
ssh -o BatchMode=yes -o ProxyCommand="$PX" ops@192.0.2.138 \
  'ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o BindAddress=192.0.2.168 root@192.168.1.1 "命令"'
```

- 138 上该网卡被加了 `192.0.2.168/24`；**必须带 `-o BindAddress=192.0.2.168`**，否则走 `eno1` 到边界网关。
- 138 同时跑着 TFTP：`dnsmasq --enable-tftp --tftp-root=/tmp/tftp-root --port=0 --listen-address=192.0.2.254`
  日志 `/tmp/tftp.log`。
- `192.168.1.1` 在物理上还和电信网关同网段，网关也会应答 ping，**不能拿 ping 通就当设备活着**。
  判据用 `ssh` 或 ARP MAC：U-Boot 阶段是随机 MAC，系统阶段是 nvmem 里的 MAC。

---

## 2. 根因（带现场证据）

### 2.1 U-Boot 实际用的 bootconf

```bash
strings /proc/device-tree/chosen/u-boot,bootconf
# config-1#mt7981b-cmcc-rax3000m-nand#mt7981b-cmcc-rax3000me-nousb
```

U-Boot 把 bootconf 写进了 `/chosen`，这是**运行期唯一能直接读到 env 的手段**（env 本身在 UBI 里，读不到）。

### 2.2 overlay 没有生效

```bash
ls /proc/device-tree/chosen/          # 没有 rootdisk
cat /proc/device-tree/soc/spi@1100a000/status   # disabled
cat /proc/device-tree/soc/spi@1100a000/compatible  # mediatek,mt7981-spi
ls /proc/device-tree/soc/spi@1100a000/          # 没有 spi_nand@0
cat /proc/mtd                                   # 只有表头
```

`mt7981b-cmcc-rax3000m-nand.dtso` 的两个作用：`spi0 { status = "okay" }` + 挂 `spi_nand@0`，
外加 `chosen { rootdisk = <&ubi_rootdisk> }`。现在三者都没有 → overlay 没应用。

### 2.3 为什么没应用

当前镜像（早期 256 MiB recovery）的 FIT 里 overlay 名字是
`mt7981b-cmcc-rax3000m-nand-256m` / `mt7981b-cmcc-rax3000me-nousb`；
bootconf 要的是 `mt7981b-cmcc-rax3000m-nand`（没有 `-256m`）。

现场表现：boot 不失败、系统正常起来、但 NAND 不可见
→ **U-Boot 对 FIT 里不存在的 overlay 是静默跳过**，不是报错退出（重要结论，见 §5.3）。

### 2.4 平台设备根本没创建

```bash
ls /sys/bus/platform/devices | grep -i spi   # 空
ls /sys/class/spi_master                     # 空
ls /sys/bus/spi/devices                      # 空
ls /sys/bus/platform/drivers/mtk-spi         # bind uevent unbind（没有任何设备）
```

DT 节点 `status="disabled"` 时不会实例化 platform device，所以 `mtk-spi` / `mtk-snand` 两个
driver 虽然存在（built-in），也没有东西可 bind。这解释了为什么“加载模块”没用：模块数为 0，
驱动全在内核里，缺的是设备树节点。

---

## 3. 这台机器上 NAND 到底怎么“挂载”

MTK Filogic（OpenWrt）链路是自动的，正常启动不需要任何 mount 命令：

```text
DTS: spi@1100a000 (okay)
      └── spi_nand@0  compatible = "spi-nand"
            └── partitions (fixed-partitions)
                  └── partition@580000  compatible = "linux,ubi"  reg = <0x580000 0xfa80000>
                        └── volumes { ubi-volume-fit { volname = "fit" } }

内核：spi-nand → MTD；MTD 带 "linux,ubi" → UBI 自动 attach；
      UBI 卷 fit → fitblk → root=/dev/fit0（U-Boot 传的 cmdline）；rootfs_data 卷 → overlay
```

只有在“要手工检查/写卷”时才需要这些命令：

```bash
cat /proc/mtd                 # 应有 mtd0: 0fa80000 ... "ubi"
ubinfo -a                     # 卷：ubootenv / ubootenv2 / fit / rootfs_data
ubiblock -c /dev/ubi0_1       # 需要只读块设备时
mount -t ubifs /dev/ubi0_2 /mnt                       # 挂 rootfs_data
mount -t ubifs -o ro ubi0:rootfs_data /mnt            # 或按名字
ubiattach -m 0 -d 0           # 仅当 UBI 没有自动 attach 时用
```

结论：**“如何在 runtime 挂载 NAND” = “如何让 DT 里有 spi_nand@0”**，
拿到节点之后一切自动；拿不到节点时上面的命令全部无效（没有 `/dev/mtd*`，`ubiattach` 也没有 mtd 可绑）。

---

## 4. 正确路径：用 full-DTS 的 initramfs

已在 `kaiwater/immortalwrt-mt798x-build` 里改好（commit `e6e7061`）：

```text
DEVICE_DTS        := mt7981b-cmcc-rax3000me-256m   # 完整 DTS，base 自带 NAND
DEVICE_DTS_OVERLAY := mt7981b-cmcc-rax3000me-nousb # 只留幂等的 no-usb
```

生成脚本：`scripts/inject-rax3000me-256m.py`，完整 DTS 数据：`scripts/data/mt7981b-cmcc-rax3000me-256m.dts`
（该 DTS 由 `me base + nand-256m + me-nousb` 离线 `fdtoverlay` 合并而来，已验证含
`spi_nand@0`、`status="okay"`、`partition@580000 reg = <0x580000 0xfa80000>`）。

### 4.1 为什么必须去掉 `mt7981b-cmcc-rax3000m-nand` overlay

公共 recipe `Device/cmcc_rax3000m_common` 自带：

```make
DEVICE_DTS_OVERLAY := mt7981b-cmcc-rax3000m-emmc mt7981b-cmcc-rax3000m-nand
```

而 bootconf 恰好点名 `mt7981b-cmcc-rax3000m-nand`。如果镜像里有它，U-Boot 会在
full-DTS 之上再应用一次，把 `partition@580000` 覆盖回 `0x7200000`（114 MiB），
256 MiB 布局当场失效。所以 256M 设备要显式覆盖成只剩 `...-nousb`。

### 4.2 构建

```bash
cd /mnt/build/projects/wrt/rax-src            # lima VM
python3 ../wrt-build/scripts/inject-rax3000me-256m.py .
cp ../wrt-build/defconfig/rax3000m-openclash.config .config
sed -i 's|^CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT=.*|CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="/opt/go-bootstrap"|' .config
echo 'CONFIG_CCACHE=y' >> .config
sed -i '/^CONFIG_CCACHE_DIR=/d' .config
echo 'CONFIG_CCACHE_DIR="/mnt/build/ccache"' >> .config
make defconfig && make -j8
```

产物：`bin/targets/mediatek/filogic/immortalwrt-mediatek-filogic-cmcc_rax3000me-256m-{initramfs-recovery.itb,squashfs-sysupgrade.itb}`，
另有 `...-nand-preloader.bin`（BL2）与 `...-nand-bl31-uboot.fip`（U-Boot）。

---

## 5. 走到设备的几条路（按优先级）

### 5.1 串口进 U-Boot 命令行（推荐）

TTL 触点：**电源接口左侧，从左到右 `GND TX 3.3V RX`**，`115200 8N1`，3.3V，**不要接 VCC**。
部分批次没有过孔，用针夹/杜邦线从格栅伸入；主板可能有防水涂层，需轻刮触点。

```text
上电，30 秒倒计时内按任意键
U-Boot> setenv bootconf config-1#mt7981b-cmcc-rax3000me-nousb
U-Boot> saveenv
U-Boot> run boot_tftp_recovery          # 138 的 /tmp/tftp-root 里放新 recovery
```

进去后：

```bash
cat /proc/mtd            # 期望 0fa80000 "ubi"
sysupgrade -n /tmp/<...>-squashfs-sysupgrade.itb
```

> `-n` 是刻意的：布局变了，不要带旧配置；起来后再恢复备份。

### 5.2 mtk_uartboot RAM 加载我们自己的 FIP

原 U-Boot 进不去命令行时的兜底（不写 flash，纯 RAM 启动）：

```bash
mtk_uartboot -s /dev/ttyUSB0 -p nand-preloader.bin -f nand-bl31-uboot.fip -a
```

注意内存类型：本机按 DDR4 编（`mt7981-bl2 spim-nand-ddr4`）。选错 DDR3/DDR4 会只识别 0 MB。

### 5.3 为什么现在 TFTP 触发不了

```text
bootcmd   = if pstore check ; then run boot_recovery ; else run boot_ubi ; fi
boot_ubi  = run boot_production ; run boot_recovery ; run boot_tftp_forever
boot_first= if button reset ; then ... run boot_tftp_recovery ...
```

- `bootcmd` **不检查 reset 按钮**，`boot_first` 只有 bootmenu 的“初始化环境”才调用
  → 上电时按住 RESET 没有任何作用（现场验证多次）。
- `boot_production` 失败后会落到 `boot_recovery`，而 UBI 里的 `recovery` 卷一直能启动
  → 永远走不到 `boot_tftp_forever`。
- 想靠“缺失 overlay 让 bootm 失败”也不行：U-Boot 是静默跳过（§2.3）。

所以软件侧没有入口，只有串口。

---

## 6. 已排除的 runtime 方案（别再重复试）

| 方案 | 现场结果 |
| --- | --- |
| configfs 动态 DT overlay | `mount -t configfs none /sys/kernel/config` 成功但目录为空，无 `device-tree/overlays` → 内核未开 OF overlay |
| kexec 换内核 | 无 `kexec` 二进制；`/sys/kernel` 下无 kexec 节点 |
| `ubiattach` | 只有 `/dev/ubi_ctrl`，没有 `/dev/mtd*`，无 mtd 可绑 |
| `insmod` snand/mtd 模块 | `/lib/modules/6.12.116` 里没有任何 snand/mtd/spi 模块（全部 built-in） |
| 手动 bind 驱动 | `mtk-spi` / `mtk-snand` 的 bind 目录为空，且 DT 节点 disabled → 无 platform device，`bind` 无对象 |
| `spi_master` 下加子设备 | 无 `spi_master`、无 `spi` bus 设备 |
| 等 `recovery` 卷失效 | 需要写 NAND，循环依赖 |
| 按住 RESET 上电 | `bootcmd` 不检查按钮 |

---

## 7. 万一还要在**这个** initramfs 里硬来（不推荐，仅记录）

- `/dev/mem` 存在（root）。理论上可以按 MT7981 SNAND 控制器寄存器（`0x1100a000`）手工发命令，
  但需要自己实现 ECC/UBI 映射，风险远高于拆机；**不要**在没有完整备份和串口的情况下尝试。
- 不要用 `mtdram`/`nandsim` 之类伪造 MTD 去写——只会写到内存，重启即失，且可能误导后续判断。

---

## 8. 诊断命令清单（复制即用）

```bash
# 1) 这次启动到底该看什么
strings /proc/device-tree/chosen/u-boot,bootconf
strings /proc/device-tree/chosen/u-boot,version
ls /proc/device-tree/chosen/                 # 有 rootdisk 才说明 nand overlay 生效

# 2) NAND 是否被识别
cat /proc/mtd
ls /sys/class/mtd /sys/class/ubi
ubinfo -a 2>/dev/null
cat /proc/device-tree/soc/spi@1100a000/status          # okay 才对
ls /proc/device-tree/soc/spi@1100a000/ | grep spi_nand # 有节点才对

# 3) 驱动是否可能 bind
ls /sys/bus/platform/devices | grep -i spi
ls /sys/bus/platform/drivers/mtk-spi /sys/bus/platform/drivers/mtk-snand
ls /sys/class/spi_master /sys/bus/spi/devices /sys/bus/spi/drivers

# 4) 系统身份
. /etc/openwrt_release; echo $DISTRIB_DESCRIPTION
uname -r; cut -d' ' -f1 /proc/uptime
```

判断口诀：

```text
spi@1100a000 status=disabled  → overlay 没应用（看 bootconf 与 FIT 里的 overlay 名字）
status=okay 但没有 spi_nand@0 → DTS 合并不完整
有 spi_nand@0 但 /proc/mtd 空 → 驱动/MTD 拆分问题（本机未出现）
/proc/mtd 有 ubi            → 直接 sysupgrade
```

---

## 9. 产物位置（2026-12-01 08:28 构建，已离线验证）

```text
lima VM:  /mnt/build/projects/wrt/rax-src/bin/targets/mediatek/filogic/
Mac:      /private/var/folders/z_/y5___tbx44dgcm3x0gx6j5n80000gr/T/opencode/rel/20261201/raxme256/
138:      /tmp/tftp-root/immortalwrt-mediatek-filogic-cmcc_rax3000me-initramfs-recovery.itb   （TFTP 用这个名字）
          /tmp/me256-sysupgrade.itb                                                          （待 sysupgrade）
```

| 文件 | 大小 | sha256（前 16） |
| --- | --- | --- |
| `...-cmcc_rax3000me-256m-initramfs-recovery.itb` | 24M | `87adeaaeba1a1b90` |
| `...-cmcc_rax3000me-256m-squashfs-sysupgrade.itb` | 28M | `34c77982ebdacc6c` |

FIT 内容（两张图一致）：

```text
Configuration 0 (config-1)                        ← 默认，full-DTS
Configuration 1 (mt7981b-cmcc-rax3000me-nousb)    ← 幂等 no-usb overlay
（不再包含 emmc / cmcc-rax3000m-nand 这两个 114MiB 相关 overlay）
```

config-1 base DTB 离线校验（`dumpimage -T flat_dt` + `dtc`）：

```text
spi_nand@0 节点         存在（6 处引用）
spi@1100a000 status     "okay"
partition@580000 reg    <0x580000 0xfa80000>
0x7200000（114MiB）     0 次出现
chosen rootdisk         ubi-volume-fit
```

> 注意：`Configuration 1` 的名字里写的是 `mt7981b-cmcc-rax3000me-nousb`，
> 与 bootconf 里的第三个 overlay 名一致，因此启动时不会被跳过。
> bootconf 里的第二个 `mt7981b-cmcc-rax3000m-nand` 在这两个 FIT 里都不存在，按 §2.3 会被静默跳过——
> 这是刻意的，防止它把 ubi 覆盖回 114 MiB。

U-Boot TFTP 固定请求 `immortalwrt-mediatek-filogic-cmcc_rax3000me-initramfs-recovery.itb`
（不带 `-256m`），所以服务端要把 256M 的 recovery **改名**成这个名字。

---

## 10. 约束（务必遵守）

- 任何刷写前先把设备配置备份到 iCloud；恢复备份也是**先刷机、后解压**。
- 不要把私钥、密码、真实 MAC、SSID 写进 changelog / release notes（本文档也不写）。
- 现场调试时先 `wifi down`（initramfs 默认会起 WiFi，且是开放网络）。
- 只在本地 lima 构建，不走 GitHub Actions。
- 同型号同 sha 的镜像只上传/归档一次。

---

## 11. 当前进度（写文档时）

```text
[x] 定位根因：DT 无 spi_nand@0（overlay 名字不匹配 + base DTS 里 spi0 disabled）
[x] 生成 full-DTS（base 内含 NAND），改 recipe 去掉 114MiB overlay（commit e6e7061）
[x] 重新编译完成：FIT 只剩 config-1 + nousb；base DTB 含 spi_nand / 0xfa80000 / status=okay
[x] 新 recovery 已放到 138 的 TFTP 根目录（87adeaaeba1a1b90），sysupgrade 放在 /tmp
[ ] 串口 / mtk_uartboot 进入，TFTP 启动 full-DTS recovery
[ ] /proc/mtd 出现 0fa80000 "ubi" → sysupgrade 256M 正式版
[ ] 恢复备份、验证容量与 UBI 卷、归档 iCloud、发 release
```

---

## 12. 运行期 overlay 实测成功（2026-12-01，免拆机）

第 6 节“已排除 configfs”的结论**只对 configfs 成立**，内核本身支持 `of_overlay_fdt_apply()`。
实测可以把 SPI 控制器和 NAND 在运行期挂进 live tree，不需要串口、不需要重启。

### 12.1 前置条件核对

```bash
# 内核构建目录
grep -E '^CONFIG_(OF_OVERLAY|OF_DYNAMIC|MTD_OF_PARTS|MTD_SPI_NAND|MTD_BLOCK)=' .config
# 导出符号
awk '$2=="of_overlay_fdt_apply"||$2=="of_overlay_remove"{print $1,$2,$4}' Module.symvers
# -> 0x00000000 of_overlay_fdt_apply vmlinux EXPORT_SYMBOL_GPL
# 设备侧
cat /proc/sys/kernel/modules_disabled        # 0
strings /proc/device-tree/chosen/u-boot,bootconf
ls /proc/device-tree/__symbols__/ | grep -E '^(spi0|pio)$'
```

外部模块用构建目录 + `staging_dir/toolchain-aarch64_cortex-a53_gcc-14.3.0_musl` 编译，
vermagic 与运行中的旧 recovery 一致：`6.12.116 SMP mod_unload aarch64`。

### 12.2 两步 overlay（已验证）

**第一步：只启用控制器**（不挂 NAND 子节点）

```dts
/dts-v1/;
/plugin/;
/ {
    fragment@0 { target = <&pio>; __overlay__ {
        spi0_flash_pins: spi0-pins {
            mux { function = "spi"; groups = "spi0", "spi0_wp_hold"; };
            conf-pu { pins = "SPI0_CS","SPI0_HOLD","SPI0_WP"; drive-strength = <8>; bias-disable; };
            conf-pd { pins = "SPI0_CLK","SPI0_MOSI","SPI0_MISO"; drive-strength = <8>; bias-disable; };
        };
    }; };
    fragment@1 { target = <&spi0>; __overlay__ {
        pinctrl-names = "default";
        pinctrl-0 = <&spi0_flash_pins>;
        status = "okay";
    }; };
};
```

编译：`dtc -@ -I dts -O dtb -o step1.dtbo step1.dts`（必须 `-@`，才会生成 `__fixups__`）。

结果：

```text
OF: overlay ... ovcs_id=1
status=okay，pdev=1100a000.spi 自动创建，driver=mtk-spi 已绑定
/sys/class/spi_master/spi0 出现，无子设备
```

> 关键结论：`disabled → "okay"` 会被 `of_reconfig_get_state_change()` 视为
> `OF_RECONFIG_CHANGE_ADD`，`of_platform_notify()` 即使拿不到父 pdev 也会创建平台设备。
> **不需要**手动 `of_platform_device_create()`。
>
> 本板 base DTS 的 spi@1100a000 **没有 pinctrl 属性**（引脚复用由 nand overlay 提供），
> 所以第一步必须把 `spi0_flash_pins` 一起带上，否则控制器 probe 了也没有引脚。

**第二步：加 NAND 子节点 + 只读测试分区**

```dts
/dts-v1/;
/plugin/;
/ {
    fragment@0 { target = <&spi0>; __overlay__ {
        spi_nand@0 {
            compatible = "spi-nand";
            reg = <0>;
            spi-max-frequency = <52000000>;
            spi-tx-bus-width = <4>;
            spi-rx-bus-width = <4>;
            partitions {
                compatible = "fixed-partitions";
                #address-cells = <1>;
                #size-cells = <1>;
                partition@0 { label = "nand-probe"; reg = <0x0 0x100000>; read-only; };
            };
        };
    }; };
};
```

结果：

```text
spi-nand spi0.0: CASN page check failed
spi-nand spi0.0: Fallback to read ID
spi-nand spi0.0: Micron SPI NAND was found.
spi-nand spi0.0: 256 MiB, block size: 128 KiB, page 2048, OOB 128
0x000000000000-0x000000100000 : "nand-probe"

/proc/mtd            -> mtd0: 00100000 00020000 "nand-probe"
/sys/class/mtd/mtd0/flags = 0x0     （MTD_WRITEABLE 未置位）
UBI 设备 0 个
```

### 12.3 实现要点

- 模块只做三件事：`filp_open`/`kernel_read` 读 dtbo → `of_overlay_fdt_apply(buf, size, &ovcs_id, NULL)` → 打印 `of_find_device_by_node()` 结果。
- overlay **不要 rmmod**：dmesg 会报
  `OF: overlay: WARNING: memory leak will occur if overlay removed`，
  因为覆盖了既有属性/符号；叠加第二层即可，不要移除。
- `CASN page check failed → Fallback to read ID` 是正常路径，不影响识别。
- 探测本身会写少量寄存器（target 选择、块锁），但不做阵列编程/擦除。
- 测试分区 `reg=<0 0x100000>` 覆盖的是本机 **BL2 所在的头 1 MiB**，只因为 `read-only` 才安全，
  不要把它当可写测试区。

### 12.4 后续（已完成，见 §13）

```text
[x] 暴露完整分区表（bl2/orig-env/factory/fip/ubi，不带 linux,ubi）核对现有 UBI 卷表
[x] 决定 fip 与 ubi 尺寸的一致性：旧 U-Boot 认为 ubi=0x7200000，新布局 0xfa80000
[x] 先写 FIP，再 ubiformat + 写 fit
```

---

## 13. 实际完成路径（2026-12-01，已验证）

详细步骤见 `docs/rax3000me-256m-deployment.md`，这里只记与排查相关的结论。

```text
1) 写了新 FIP（ff6fe43b…），回读一致
2) 按住 RESET 上电 → 新 U-Boot（2025.10）TFTP 加载 full-DTS recovery
3) attach 旧 UBI 失败：error 1，vol_id 1 highest_lnum 1338
   → 250 MiB 视图把扩展区里残留的旧 UBI 数据扫了进来
4) ubiformat /dev/mtd0 -y → 2004 LEB / 237 MiB 可用
5) ubimkvol fit 228 LEB + ubiupdatevol（用文件路径）→ 回读 sha 一致
6) ubimkvol rootfs_data -m → reboot
7) 正式系统起来：fit 228 LEB、rootfs_data 1730 LEB、/overlay 191.6M
8) sysupgrade -r 恢复配置 → LAN 变 198.51.100.1、SSH 密钥变回用户自己的
```

关键教训：

- 卷表解析出来是 5 个卷（ubootenv/ubootenv2/fit/recovery/rootfs_data），
  但**扩展区的残留数据**让 attach 校验失败，“起点没变”不等于“扩展区是空的”。
- `ubiupdatevol` 从 stdin 读必须带 `-s`；用文件路径最稳。
- 恢复配置备份会同时改回 LAN 地址与 SSH 密钥，重启前先想好怎么再连。

### 11.1 恢复时第一件要确认的事

启动新 recovery 后先跑这三条，全部符合再往下走：

```bash
strings /proc/device-tree/chosen/u-boot,bootconf
# config-1#mt7981b-cmcc-rax3000m-nand#mt7981b-cmcc-rax3000me-nousb （名字没变也正常）
cat /proc/device-tree/soc/spi@1100a000/status    # 必须是 okay
cat /proc/mtd                                    # 必须是 0fa80000 "ubi"
```

三条不满足就**不要**执行 sysupgrade —— 那会把镜像写不进去或写坏。
