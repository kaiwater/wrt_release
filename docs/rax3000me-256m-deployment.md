# RAX3000Me 256 MiB NAND 部署手册（已验证）

> 目标机器：CMCC RAX3000Me（MT7981B，512 MiB RAM，Micron 256 MiB SPI NAND，无 USB 版）
> 本文记录 2026-12-01 实际跑通的一次完整迁移，命令与数值均来自现场。
> 相关排查过程见 `docs/rax3000me-256m-runtime-nand-handoff.md`。

---

## 0. 一次性总览

```text
旧布局   ubi = <0x580000 0x07200000>   114 MiB   旧 U-Boot 2024.10
新布局   ubi = <0x580000 0x0fa80000>   250 MiB   新 U-Boot 2025.10
分区      bl2 0x0+0x100000 | u-boot-env 0x100000+0x80000 | factory 0x180000+0x200000
          fip 0x380000+0x200000 | ubi 0x580000+0xfa80000
```

顺序必须是：**先换 FIP → 再格式化并写入 UBI**。反过来会让旧 U-Boot 用 114 MiB 视图
去 attach 一个 250 MiB 的 UBI。

---

## 1. 产物（本次验证通过的版本）

| 文件 | 大小 | sha256 |
| --- | --- | --- |
| `immortalwrt-mediatek-filogic-cmcc_rax3000me-256m-nand-preloader.bin`（BL2） | 230,232 | `704dc38f2daa0768f7efb615200e9e3c0b822f00a81b14d43b0403f42391b7fb` |
| `immortalwrt-mediatek-filogic-cmcc_rax3000me-256m-nand-bl31-uboot.fip`（FIP） | 1,073,172 | `ff6fe43b605bfd99230ec258b7d123f18207399689ecff1aa53a819b03136cc2` |
| `immortalwrt-mediatek-filogic-cmcc_rax3000me-256m-initramfs-recovery.itb`（现场实际启动的那份） | 24,248,320 | `87adeaaeba1a1b90b3f1a21256bf9a2dc87449b12d96c367c81d058b46cb0754` |
| `immortalwrt-mediatek-filogic-cmcc_rax3000me-256m-squashfs-sysupgrade.itb` | 28,836,121 | `bffbd7e05493942fcfcf31ae9092803726175f0aa4d4fbc5c0ec9526e895a77c` |

> 后续重新构建时 recovery 的 sha 会因构建时间戳变化（例如 `77adf3d2…`），功能一致。
> 以实际写入/启动的文件 sha 为准，写前务必本地核对。

构建配置：`kaiwater/immortalwrt-mt798x-build` 的 `scripts/inject-rax3000me-256m.py`，
接入 commit `5468319` / `f5ee4ac` / `6ba4062` / `e6e7061`。

---

## 2. 前置准备

1. **备份**（必须）：
   - 旧 `fip` 分区 2 MiB：`dd if=/dev/mtdX of=/tmp/old-fip.bin bs=64k`
   - 整段旧 UBI（可选但强烈建议）：`dd if=/dev/mtdX of=/tmp/ubi-old.bin bs=131072 count=912`
   - 在用的配置备份：`sysupgrade -b /tmp/backup.tar.gz`
2. **TFTP 服务**（U-Boot 只会用这个入口）：
   - 服务器地址 `192.0.2.254`，路由器地址 `192.168.1.1`
   - recovery 同时放两个名字，内容相同：
     - `immortalwrt-mediatek-filogic-cmcc_rax3000me-initramfs-recovery.itb`
     - `immortalwrt-mediatek-filogic-cmcc_rax3000me-256m-initramfs-recovery.itb`
   - 服务端务必先自测一次下载（`curl`/`tftp` 均可），并核对 sha256
3. **串口**：强烈建议接上（115200 8N1，触点顺序 `GND TX 3.3V RX`），刷 bootloader 时唯一的兜底。

---

## 3. 写 FIP

在能看见 NAND 的任意系统里（旧的 recovery 通过运行期 overlay 也行，见排查文档），
确认目标分区后写入：

```bash
# 核对目标
cat /sys/class/mtd/mtdN/name     # 必须是 fip
cat /sys/class/mtd/mtdN/offset   # 必须是 3670016 (0x380000)
cat /sys/class/mtd/mtdN/size     # 必须是 2097152
cat /sys/class/mtd/mtdN/bad_blocks  # 期望 0

# 校验输入
sha256sum /tmp/me256-fip.bin     # 必须等于 ff6fe43b…

# 写入（OpenWrt 的 mtd write 自带逐块擦除）
mtd write /tmp/me256-fip.bin fip

# 独立回读校验
dd if=/dev/mtdN of=/tmp/fip-rb.bin bs=131072 count=9
head -c 1073172 /tmp/fip-rb.bin > /tmp/fip-rb2.bin
sha256sum /tmp/fip-rb2.bin        # 必须与上面一致
```

回读不一致就不要重启。

---

## 4. 进入新 U-Boot 的 TFTP 入口

新 FIP 的 U-Boot 控制 DTB 里有：

```text
/config/bootcmd =
  setenv autostart no ; if button reset ; then <tftpboot + iminfo + bootm config-1> ; fi ; run bootcmd
```

所以：

```text
断电 → 按住 RESET → 上电 → 保持约 10 秒 → 松开
```

- 成功标志：TFTP 日志出现请求并 `sent`；约 20–30 秒后设备在 `192.168.1.1` 起来
- 新 U-Boot 版本应为 `2025.10-ImmortalWrt-r0-458d2f7`
- 没按住 RESET 时会走旧 env（可能仍启动到旧 recovery）

> 关键点：旧 env 里的 `bootconf=config-1#mt7981b-cmcc-rax3000m-nand#mt7981b-cmcc-rax3000me-nousb`
> 保留着 114 MiB 的 overlay 名字。新 FIT 里没有这个 overlay，U-Boot 会静默跳过，
> 因此不会把分区改回 114 MiB。**不要**把该 overlay 加回新镜像。

---

## 5. 格式化 UBI（必须做一次）

旧 UBI 只覆盖 114 MiB，而 250 MiB 视图会把后面 136 MiB 的残留数据一起扫进来，
导致 attach 失败：

```text
ubi0 error: ubi_read_volume_table: bad attaching information, error 1
  vol_id 1  highest_lnum 1338  leb_count 459
```

所以进 recovery 后先整段格式化：

```bash
ubiformat /dev/mtd0 -y
ubiattach -m 0
ubinfo -a            # 期望 2004 LEBs / 237 MiB 可用 / 0 个卷
```

---

## 6. 写入正式系统

手工方式（可控、可在重启前回读）：

```bash
# fit 卷大小 = ceil(28836121 / 126976) = 228 LEB
ubimkvol /dev/ubi0 -N fit -s 28950528
ubiupdatevol /dev/ubi0_0 /tmp/me256-sysupgrade.itb      # 用文件路径，stdin 方式需要 -s

# 回读校验
dd if=/dev/ubi0_0 of=/tmp/fit-rb.bin bs=126976 count=228
head -c 28836121 /tmp/fit-rb.bin > /tmp/fit-rb2.bin
sha256sum /tmp/fit-rb2.bin        # 必须等于 bffbd7e0…

# 数据区
ubimkvol /dev/ubi0 -N rootfs_data -m
sync
reboot
```

> `ubiupdatevol` 从标准输入读时必须带 `-s <字节数>`，直接用文件路径最省事。

---

## 7. 验收

```bash
cat /proc/mtd                    # mtd0: 0fa80000 "ubi"
ubinfo -a                        # fit 228 LEBs / rootfs_data 1730 LEBs
df -h /overlay                   # 约 191.6M 可用（旧布局约 52M）
cat /proc/device-tree/chosen/u-boot,version   # 2025.10-ImmortalWrt-r0-458d2f7
cat /proc/device-tree/chosen/u-boot,bootconf  # config-1#mt7981b-cmcc-rax3000me-nousb
ip -br link | grep -E 'ra[0-9]'  # WiFi 接口存在、hostapd 运行
```

然后恢复配置备份：

```bash
sysupgrade -r /tmp/backup.tar.gz
reboot
```

注意：恢复会带回原来的 LAN 地址、主机名和 SSH 密钥，**重启后设备可能换 IP、换登录凭据**，
提前确认怎么再连上去。

---

## 8. 回滚

| 场景 | 做法 |
| --- | --- |
| 只想换回旧 bootloader | 把备份的 2 MiB fip 写回 `fip` 分区（同样回读校验） |
| 系统起不来 | 按住 RESET + TFTP 仍可用（`/config/bootcmd` 不依赖 env） |
| UBI 状态混乱 | 重新 `ubiformat` 后按第 6 步重写；旧 UBI 备份只用于取数据，不要整段写回 250 MiB 分区 |

---

## 9. 已知坑

1. **reset 键在旧 U-Boot 里是无效的**：`CONFIG_BUTTON` 未启用，`button reset` 永远失败。
   新 FIP 已启用 `CONFIG_BUTTON/BUTTON_GPIO/CMD_BUTTON`。
2. **`bootcmd` 不检查按键**：老版本只有 `boot_first`（bootmenu 初始化项）才检查，
   所以运行中按 reset 只会普通重启。
3. **`ubi_create_env` 的 `ubi_format` 回退会擦整段 UBI**：新默认 env 已去掉该回退，
   `_init_env` 也改成 no-op，迁移构建不会写环境。
4. **TFTP 服务器地址必须真的挂在网卡上**：本次现场 `192.0.2.254` 曾经不在任何接口上，
   dnsmasq 没有监听 69，U-Boot 下载必然失败。先自测下载再刷机。
5. **`CONFIG_AUTOBOOT_MENU_SHOW`**：必须在最终 `.config` 里确认是 `is not set`，
   否则 `bootdelay_process()` 会先跑 `menu_show()`。注意别查错构建目录
   （`u-boot-mt7981_cmcc_rax3000m-…` 是 RAX3000M，`…rax3000me-…` 才是 Me）。
