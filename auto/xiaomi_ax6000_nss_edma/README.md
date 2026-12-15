# Xiaomi AX6000 · NSS-EDMA 轻合并构建

> 结论：可以按 rax3000m_auto / mt798x-build 的方式做「轻合并」——本目录只保存
> **workflow、config overlay、patch、rootfs files 和构建脚本**，上游
> `kuncy7/openwrt-nss-edma` 的源码树不进入 `wrt_release`，每次构建时临时 clone。

## 1. 上游与目标

| 项 | 值 |
| --- | --- |
| 上游 | `kuncy7/openwrt-nss-edma` |
| 分支 | `c3po-tag-8021q`（默认分支，IPQ50xx + NSS vendor stack + upstream stmmac/DSA） |
| 目标 | `qualcommax/ipq50xx` |
| 设备 | `xiaomi_ax6000`（IPQ5018 + QCN9074 5G，板载 512 MB RAM / 128 MB NAND） |
| NSS 档位 | `NSS_MEM_PROFILE_MEDIUM`、NSS firmware 12.5（继承上游 `std.config`） |
| 源码 pin | `.last_sync_commit`（当前 `5b38de02a196`，2026-12-11） |

上游自己的 CI 配置（`.github/ci/ipq50xx/common.config` + `std.config`）是 config
的第一层；本目录的 `config/ax6000-nss-edma.config` 只叠设备和非平台软件包差异。
这样上游调整 NSS 固件版本、内存档位或 ath11k 选项时会自动跟随。

## 2. 目录

```text
auto/xiaomi_ax6000_nss_edma/
├── upstream.env                 # 上游 repo / branch / 设备键
├── .last_sync_commit            # 最近一次成功构建或观察到的上游 commit
├── config/
│   └── ax6000-nss-edma.config   # 叠在上游 CI config 上的本地差异
├── patches/
│   ├── source/                  # 直接打在上游源码树上的 patch（git apply）
│   └── ca-certificates/         # 包级 patch（放进包的 patches/ 目录）
├── files/                       # rootfs overlay（uci-defaults 等）
├── templates/                   # 构建时渲染的版本标记模板
└── scripts/build.sh             # 本地 Lima 与 GHA 共用
```

构建目录默认：

- Lima 有 `/mnt/build` 时：`/mnt/build/projects/wrt/nss-edma-src`
- 否则：`~/nss-edma-src`
- 产物：`auto/xiaomi_ax6000_nss_edma/out/<build-id>/`

`out/`、源码树、`dl/`、`staging_dir/` 都不入库。

## 3. 非平台软件包对齐

以本地 `xiaomi_ax3600_immwrt` 的实际组合为基准（`compile_base.config` +
`nss` + `nss_mem_512m` + `proxy` + `light_apps`）：

- PassWall + sing-box，关闭 Xray / SmartDNS / Haproxy / geodata（`light_apps`
  的选择），保留 `Shadowsocks Rust Server`（AX3600 的默认值）。
  本地 AX3600 的 **libwrt** 变体额外带 `xray-core`；AX6000 默认按
  **immwrt** 的 `light_apps` 只带 sing-box。需要 xray 时取消
  `config/ax6000-nss-edma.config` 里 `INCLUDE_Xray` / `xray-core` 两行注释
  （约多 5–10 MB）。
- LuCI：Argon 主题、OAF、PBR、DDNS、UPnP、WOL、ZeroTier、Socat、
  VLMCSD、Commands、Filemanager、TTYD、Autoreboot。
- NSS UI：`luci-app-nss`（Status -> NSS Offload）和
  `luci-app-nssqos` + `nssqos`（Network -> NSS QoS）。
- 中文 LuCI：`CONFIG_LUCI_LANG_zh_Hans=y`（`luci-i18n-base-zh-cn` 等）。
- AdGuardHome **不装**：OpenWrt main 的 `luci-app-adguardhome` 强制依赖
  约 30 MB 的 `adguardhome` 二进制，而 AX6000 的 rootfs 分区只有约 81 MB；
  本地 AX3600 只装 UI（`INCLUDE_binary=n`）的做法在 OpenWrt main 上不可用。
  需要时在系统里从 feed 安装。
- 基础工具：bash / coreutils / htop / btop / tcpdump / iperf3 / mtr / fping /
  conntrack / jq / nano / screen / socat / ethtool / iw / nload / zram 等。
- `wpad-mesh-openssl`（本地 AX3600 用的 OpenSSL mesh 变体）。

与本地 AX3600 的有意差异：

| 本地 AX3600 | AX6000 轻合并 | 原因 |
| --- | --- | --- |
| `default-settings` / `-chn` | `files/etc/uci-defaults/995_ax6000_defaults` | vanilla OpenWrt 没有 emortal 包；LAN 地址、主机名、时区、主题在本地脚本里设置 |
| `luci-app-adguardhome`（仅 UI） | 不装 | OpenWrt main 的 LuCI 应用硬依赖 30 MB 的 adguardhome 二进制，81 MB rootfs 放不下 |
| `luci-app-istorex`、`luci-app-lucky` | 不装 | 本地 `light_apps` 已把两者关掉（compile_base 里的 `=y` 被覆盖） |
| `luci-app-diskman`、`sgdisk`、`smartmontools-drivedb` | 不装 | AX3600/AX6000 都没有 USB 口，没有磁盘管理/分区/SMART 需求 |
| `ntfs3-mount` | 不装 | 无 USB；OpenWrt main 也没有同名包 |
| `luci-i18n-zerotier-zh-cn` | 不保证存在 | 老式 Lua 应用不生成 i18n 包；可在系统内从官方 feed 安装 |
| qosmio IPQ807x NSS 符号 | 上游 `nss-tools-dwmac` / `nss-firmware` / `NSS_MEM_PROFILE_MEDIUM` | 两个 NSS 打包体系不同，不能照搬符号 |
| USB host/network | 关闭 | AX6000 没有 USB 口 |
| exFAT / VFAT / NTFS3 | 关闭 | 无 USB 存储；也避免了 Diskman 把这一组依赖带进来 |

如果上游或 feed 漂移导致某个包找不到，`build.sh` 会在 `make defconfig` 后
列出所有被丢掉的 `CONFIG_...=y` 并直接失败，不会悄悄产出缺包镜像。

安全更新：`patches/source/0003-dropbear-2026.95-cve-2026-146431.patch`
把 nss-edma 树的 Dropbear 从 2026.94-r4 升到 2026.95-r1，修复
CVE-2026-146431（ECDSA 签名时序侧信道）。

## 4. 本地 Lima 构建

源码树 + 工具链 + `build_dir` 大约需要 25–30 GB；`dl/` 和 `ccache` 建议放到
共享盘，方便多次构建复用。

```sh
cd /path/to/wrt_release

SRC_DIR=/mnt/build/projects/wrt/nss-edma-src \
DL_DIR=/mnt/build/dl \
CCACHE_DIR=/mnt/build/ccache \
./auto/xiaomi_ax6000_nss_edma/scripts/build.sh
```

默认会用当前分支 HEAD。要固定到某个 commit：

```sh
REF=<40位commit> ./auto/xiaomi_ax6000_nss_edma/scripts/build.sh
```

只想验证 feeds + config（不编译、不占 30 GB）：

```sh
CONFIG_ONLY=1 ./auto/xiaomi_ax6000_nss_edma/scripts/build.sh
# 结果在源码树的 .config；脚本会先检查所有请求的包没有被 defconfig 丢掉
```

成功后在 `auto/xiaomi_ax6000_nss_edma/out/<build-id>/` 得到：

- `*-xiaomi_ax6000-squashfs-sysupgrade.bin`
- `config.buildinfo` / `feeds.buildinfo` / `profiles.json`
- `config.txt`（最终 `.config`）
- `SOURCE.txt`（上游 repo / branch / commit）
- `SHA256SUMS`

构建脚本会在成功时打印路径；默认**不**改写 `.last_sync_commit`。确认镜像通过
真机验证后，把 `out/<build-id>/SOURCE.txt` 里的 `source_rev` 写入
`.last_sync_commit`，或带 `UPDATE_PIN=1` 重跑一次构建脚本。

## 5. GitHub Actions（可选）

`.github/workflows/ax6000_nss.yml` 是手动触发的备份通道，不替代本地构建：

- 输入 `ref` 可指定 commit/tag；留空用分支 HEAD。
- 输入 `draft_release=true` 会创建一个 **draft** release（遵循仓库的
  「真机验证后才公开」门禁）。
- 输入 `update_pin=true`（默认）在成功后把源码 SHA 写回
  `.last_sync_commit` 并提交。

日常仍建议在 Lima 构建；GHA 只作为异地/无 VM 时的补位。

## 6. 观察上游更新

两套机制：

1. **本地**：`./tools/upstream-check.sh` 的摘要里新增第 5 条
   `NSS-EDMA (Xiaomi AX6000)`，基线取 `auto/xiaomi_ax6000_nss_edma/.last_sync_commit`。
2. **自动**：`.github/workflows/watch_nss_edma.yml` 每天跑
   `tools/watch-nss-edma.sh`。上游 HEAD 与 pin 不一致时，会创建/更新一个 issue，
   带上新增 commit 列表和 compare 链接；追平后自动关闭 issue。

看到更新后，评估是否需要重编：

```sh
./tools/upstream-check.sh          # 看提交分类（SECURITY / KERNEL / WIFI / DRIVER）
REF=<new-sha> ./auto/xiaomi_ax6000_nss_edma/scripts/build.sh
```

## 7. 刷机与验证

上游 release 只提供 **sysupgrade** 镜像，不提供原厂 web 直刷的 factory 镜像。
首次从小米原厂固件进入需要 initramfs/UART 或已有的 OpenWrt；不要试图在 stock
web UI 里直接刷 `squashfs-sysupgrade.bin`。

### 7.1 运行时确认（真机）

实测这台 AX6000：

- `ubus call system board`：`xiaomi,ax6000`，`OpenWrt SNAPSHOT r0-78c6dc6`，内核 6.18.64
- NAND 只有一个 `rootfs` mtd：`mtd18 07580000 "rootfs"`
- UBI 卷：`kernel`（FIT，magic `d00dfeed`）、`rootfs`（squashfs，magic `hsqs`）、`rootfs_data`
- 运行时 DTB 的 `partition@a80000` 是 `label="rootfs"`、`reg=<0xa80000 0x7580000>`

### 7.2 产物格式与首次刷入

实际构建同时产出四个镜像，**不要只看扩展名**：

| 文件 | 实际类型 | 用途 |
| --- | --- | --- |
| `*-squashfs-sysupgrade.bin` | **tar**（`CONTROL` + `kernel` FIT + `root` squashfs） | 正常 sysupgrade；需要运行中的 `platform.sh` 正确设置 `CI_KERN_UBIPART` |
| `*-squashfs-factory.ubi` | **raw UBI**（含 `kernel` / `rootfs` / `rootfs_data`） | 首次或恢复；`nand_upgrade_ubinized()` 会整体写到 `rootfs` mtd |
| `*-initramfs-factory.ubi` | raw UBI initramfs | initramfs 启动/救砖 |
| `*-initramfs-uImage.itb` | FIT | initramfs 内核，不是正常 sysupgrade 镜像 |

运行时 DTB 是**合并后的单 `rootfs`**，而当前上游 DTS 仍是
`ubi_kernel + rootfs` 两段。因此本地加了：

- `patches/source/0001-ax6000-merge-ubi-kernel-into-rootfs.patch`
  - 把两段合并成 `rootfs@0xa80000/0x7580000`，与真机一致
  - 同时把 `bootargs-append` 的 root 改成 `/dev/ubiblock0_1`
    （合并后 UBI 卷是 kernel=0 / rootfs=1，`ubiblock0_0` 会指到 kernel 卷）
- `patches/source/0002-ax6000-merged-rootfs-platform-sh.patch`
  - AX6000 的 `platform.sh` 改用 `CI_KERN_UBIPART="rootfs"`
  - `xiaomi_initramfs_prepare()` 允许没有 `ubi_kernel`

> 早期 `034310` 构建使用 `ubiblock0_0`，会导致 rootfs 挂不上；不要刷。
> 修正版是 `040354`（iCloud `ax6000/nss-edma-040354/`）。

关键限制：**刷机时用的是设备上正在运行的 `/lib/upgrade/platform.sh`**，不是新镜像里的那份。  
真机现在跑的是旧脚本（仍写死 `CI_KERN_UBIPART=ubi_kernel`），所以：

- 直接用 `*-squashfs-sysupgrade.bin`（tar）会失败：找不到 `ubi_kernel` mtd。
- 首次建议用 `*-squashfs-factory.ubi`（raw UBI）：运行中的
  `nand_upgrade_ubinized()` 只用到 `CI_UBIPART`（回退到 `rootfs`），
  不依赖 `ubi_kernel`。
- 或者临时把设备上的 `/lib/upgrade/platform.sh` 改成
  `CI_KERN_UBIPART="rootfs"`，再走正常 `.bin`。

刷入包含 patch 0002 的新镜像后，设备上的 `platform.sh` 就是合并布局版本，
以后可以直接用 `*-squashfs-sysupgrade.bin`。

### 7.3 配套 U-Boot（可选）

Release 里附带 `openwrt-ipq5018_xiaomi_ax6000-u-boot.mbn`：

- 来源 / credit：恩山论坛（right.com.cn）原帖
  <https://www.right.com.cn/forum/thread-8500737-1-1.html>
- 文件按原样附带，未修改
- 已和真机当前 `/dev/mtd11`、`/dev/mtd12` 的前 470364 字节逐字节比对，
  sha256 完全一致

仅在当前 U-Boot 损坏或确实需要重刷时使用；写入过程不要断电：

```sh
mtd write /tmp/openwrt-ipq5018_xiaomi_ax6000-u-boot.mbn /dev/mtd11
mtd verify /tmp/openwrt-ipq5018_xiaomi_ax6000-u-boot.mbn /dev/mtd11

mtd write /tmp/openwrt-ipq5018_xiaomi_ax6000-u-boot.mbn /dev/mtd12
mtd verify /tmp/openwrt-ipq5018_xiaomi_ax6000-u-boot.mbn /dev/mtd12

sync
```

`mtd11` = `0:appsbl`，`mtd12` = `0:appsbl_1`；两个槽都 verify 通过后再重启。

### 7.4 iCloud 归档约定

iCloud 按 build 分目录，历史版本原地保留，不删除旧目录：

```text
ax6000/firmware/<build-id>/
  openwrt-qualcommax-ipq50xx-xiaomi_ax6000-squashfs-sysupgrade.bin
  YYYYMMDD-HHMMSS-<hostname>.tar.gz     # 该版本升级前系统备份
  SHA256SUMS
```

每个 build 目录里只放一个用于升级/回退的 sysupgrade `.bin`；factory `.ubi` /
initramfs 镜像留在本地构建输出和 GitHub release，不进 iCloud。每次新 build
新增一个 `<build-id>` 目录即可。刷机前先跑：

```bash
DEV=root@<device> \
ICLOUD_DIR="$HOME/Library/Mobile Documents/com~apple~CloudDocs/ax6000/firmware" \
./scripts/archive-icloud.sh <build-dir>/openwrt-...-squashfs-sysupgrade.bin
```

`<build-id>` 默认取镜像父目录名（`ax6000-nss-<日期>-<时间>-<sha>`），也可以
`BUILD_ID=...` 指定。脚本会在设备上执行 `sysupgrade -b` 抓升级前配置、按上面的
命名保存到该 build 目录，只清理**当前 build 目录**里的其他 `.bin/.ubi/.itb`，
并重写 `SHA256SUMS`；历史 build 目录不动。

刷机前至少确认：

```sh
tar xOf *-squashfs-sysupgrade.bin sysupgrade-*/CONTROL   # BOARD 必须是 xiaomi,ax6000
sha256sum -c SHA256SUMS
```

启动后检查：

- `ubus call system board` 的 `board_name` 是 `xiaomi,ax6000`，版本尾部带
  `- nss-edma <source_rev>`。
- `uname -r` 是上游当前内核（6.18）。
- 2.4G / 5G 都能起来；`/etc/init.d/nss status`、`nssinfo` 正常。
- LAN 是 `192.168.50.1`（`995_ax6000_defaults`），Wi-Fi 默认
  `AX6000` / `AX6000_5G`，密码默认 `kaiwater/wrt_release`。要改默认值，
  构建前直接改 `files/etc/uci-defaults/992_set-wifi-uci.sh`；首次启动后
  也可以在 LuCI 里改。
- PassWall 能启动，DNS 正常；NSS 加速规则有命中。

未真机验证前，只保留本地产物或 draft release。

## 8. 维护提示

- 改包：只改 `config/ax6000-nss-edma.config`，然后重跑 `build.sh`；
  `make defconfig` 会重新解析依赖。
- 加本地源码补丁：放 `patches/source/NNNN-name.patch`，按文件名顺序
  `git apply`；不适用会直接失败。
- 加包级补丁：参考 `patches/ca-certificates/`，在 `build.sh` 的
  `apply_local_patches()` 里加对应安装逻辑。
- 改 rootfs 默认值：放 `files/`，构建时整体复制到源码树的 `files/`。
- 上游若把 `xiaomi_ax6000` 从 `std.config` 移除或改名，脚本会在
  `assemble_config()` 的 grep 处失败，而不是产出空镜像。
- 这个目录是自包含的：以后若要拆成独立的 builder 仓库，把整个
  `auto/xiaomi_ax6000_nss_edma/` 连同 `.github/workflows/ax6000_nss.yml`、
  `.github/workflows/watch_nss_edma.yml` 一起搬走即可，脚本里的相对路径不用改。
