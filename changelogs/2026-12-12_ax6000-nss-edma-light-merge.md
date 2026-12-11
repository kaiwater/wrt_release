# 2026-12-12 Xiaomi AX6000 NSS-EDMA 轻合并

## 背景

`kuncy7/openwrt-nss-edma` 是一个完整的 OpenWrt 源码树（IPQ50xx + NSS），
不适合像 LibWrt / ImmortalWrt 那样直接塞进现有 `wrt_core` 设备表：
它的 feed、apk、NSS 打包体系和 `update.sh` 里的 ImmortalWrt 专用修补大量重叠。
按 rax3000m_auto / mt798x-build 的做法，改为**只保存构建支持文件**。

## 变更

- 新增 `auto/xiaomi_ax6000_nss_edma/`：
  - `upstream.env`：固定 `kuncy7/openwrt-nss-edma` `c3po-tag-8021q`
  - `patches/source/0001-ax6000-merge-ubi-kernel-into-rootfs.patch`：
    按真机 DTB 把 `ubi_kernel + rootfs` 合并成单 `rootfs@0xa80000/0x7580000`
  - `config/ax6000-nss-edma.config`：以 AX3600 immwrt 的非平台包为基准，
    叠在上游 `.github/ci/ipq50xx/{common,std}.config` 之上
  - `files/`：LAN/主机名/时区、Argon、Wi-Fi 首启、conntrack/firewall log 默认值
  - `patches/`：源码补丁与包级补丁机制；先迁入 ca-certificates 根证书黑名单
  - `scripts/build.sh`：Lima/GHA 共用，clone 到仓库外，构建后收集产物
- 首次构建遇到两个包文件冲突，已在构建脚本里修掉：
  - `open-app-filter` 的 ACL 改名为 `appfilter-oaf.json`，避免覆盖
    `luci-app-oaf` 的 `luci-app-oaf.json`
  - `luci-app-zerotier` 改用 ImmortalWrt luci 的版本，不再安装
    `etc/init.d/zerotier`，避免覆盖官方 `zerotier` 包
- 新增 `.github/workflows/ax6000_nss.yml`：手动构建，可选 draft release，
  成功后回写 `.last_sync_commit`
- 新增 `.github/workflows/watch_nss_edma.yml` + `tools/watch-nss-edma.sh`：
  每日对比 pin 与上游 HEAD，有更新时创建/更新 issue
- `tools/upstream-check.sh` 增加第 5 条 NSS-EDMA 线；
  `tools/upstream-baseline.tsv` 增加兜底基线
- `.gitignore` 忽略 `auto/xiaomi_ax6000_nss_edma/out/`

## 对齐策略

平台相关（NSS 内存档位、firmware 12.5、ath11k NSS、nss-tools-dwmac）完全继承
上游 CI config；非平台包沿用 AX3600 的 `compile_base + proxy + light_apps`：
PassWall + sing-box、Argon、OAF、PBR、ZeroTier、Socat、VLMCSD、基础工具等。
`default-settings` 用本地 uci-defaults 替代；`istorex`/`lucky` 因 AX3600 的
`light_apps` 已关闭而不装；AX3600/AX6000 都没有 USB 口，所以 USB host 包、
Diskman、sgdisk、smartmontools-drivedb 以及 exFAT/VFAT/NTFS3 存储支持一并关闭。
`luci-app-adguardhome` 因 OpenWrt main 版本硬依赖 30 MB 二进制、81 MB rootfs
放不下而不装（需要时运行期安装）。

## 状态

- 上游基线：`5b38de02a196`（2026-12-11）
- 配置已在 `qualcommax/ipq50xx` 的 `make defconfig` 中验证：
  AX6000、NSS MEDIUM、firmware 12.5、LuCI、PassWall、sing-box、kmod-oaf、
  Argon、dnsmasq-full 均保留；`appfilter` / `vlmcsd` 由构建期的
  sparse custom feed 提供，沙箱因为 GitHub 网络抖动没有拉到这两个包。
- 真机运行 `OpenWrt SNAPSHOT r0-78c6dc6`（6.18.64）：
  NAND 单 `rootfs` mtd18，UBI 内有 `kernel`（FIT）/`rootfs`（squashfs）/
  `rootfs_data`。
- 2026-12-12 首次完整构建成功：`ax6000-nss-20261212-033211-5b38de02a196`。
  产物同时包含 tar 形式的 `squashfs-sysupgrade.bin`、raw UBI 的
  `squashfs-factory.ubi`、initramfs `.ubi` 和 initramfs `.itb`。
- `034310` 这一版真机首次升级失败：合并布局下 UBI 卷是
  `kernel=0 / rootfs=1 / rootfs_data=2`，但 DTS 仍写
  `root=/dev/ubiblock0_0`，指到了 kernel 卷，rootfs 挂不上。**034310 作废。**
- 修正 `0001-ax6000-merge-ubi-kernel-into-rootfs.patch`，同时把 cmdline 改成
  `root=/dev/ubiblock0_1`，重编 `040354` 并成功刷入（配置保留）。
- 最终版 `043235` 增加两个 NSS UI 和中文语言包：
  - `luci-app-nss`（Status -> NSS Offload）
  - `luci-app-nssqos` + `nssqos`（Network -> NSS QoS）
  - `CONFIG_LUCI_LANG_zh_Hans=y`（`luci-i18n-base-zh-cn` 等）
- `043235` 真机刷入并通过验收：
  - build id：`ax6000-nss-20261212-043235-5b38de02a196`
  - sysupgrade sha256：`bcc3e5eda9013831ac98bcb456a52cdaf8d9e27846f3ae417b2fad7739c13f6b`
  - kernel 6.18.66，cmdline `root=/dev/ubiblock0_1`
  - `luci.main.lang=zh_cn`，`base.zh-cn.lmo` 存在
  - `luci-app-nss.json` / `luci-app-nssqos.json` 菜单文件存在
  - `nss-status` = `OFFLOAD ACTIVE`；`nssqos` running/enabled
  - radio0/radio1/radio2 全部 up；PassWall running；WAN ping 正常
- release：`26.12.12_04.32.35_xiaomi_ax6000_nss_edma`
  - 附带配套 U-Boot `openwrt-ipq5018_xiaomi_ax6000-u-boot.mbn`
    （sha256 `6f5d60d26284b86d317ed2f71d28d155b380bb0ec1d0bcebaa521c03fbf2501d`），
    来源 / credit：恩山论坛原帖
    <https://www.right.com.cn/forum/thread-8500737-1-1.html>；
    已与真机 mtd11/mtd12 逐字节核对一致
- 已加 `patches/source/0002-ax6000-merged-rootfs-platform-sh.patch`，新镜像
  自己的 `platform.sh` 会在合并布局上正确处理 tar `.bin`。
- 更早的 `034310` 仍是作废版本（`ubiblock0_0`）；`040354` 是首个可用版本，
  `043235` 是最终发布版本。
