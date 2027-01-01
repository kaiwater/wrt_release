# 固件升级与发布流程

适用于 LibWrt / VIKINGYFY / chasey 各条线，以及两个仓库：

- `kaiwater/wrt_release`（LibWrt、VIKINGYFY、chasey wifi7）
- `kaiwater/immortalwrt-mt798x-build`（chasey 25.12，RAX3000M / WR30U 等）

核心原则：

1. **先备份，再刷机**
2. **刷机后能正常启动即为基础验收，可发布 release**
3. **release tag 等于镜像里的 build id**
4. **同型号同哈希的固件只留一份**
5. release notes / changelog 不写私网地址、主机名、SSID、MAC、密钥

---

## 0. WR30U 发布基线（强制）

适用于 **所有发行线、所有版本、所有渠道**（正式 release、pre-release、灰度、回退与后续版本）：

- Xiaomi Mi Router WR30U（stock / ubootmod）**一律使用最小化软件包配置**：以
  `kaiwater/immortalwrt-mt798x-build` 的 `defconfig/wr30u-minimal.config` 为基础
  （按需仅追加 `kmod-nft-bridge` 等基础模块），并执行 defconfig 复核。
- **WR30U 不含任何代理/旁路由/加速器组件**：不得选择或打入 OpenClash（`luci-app-openclash` /
  `openclash`）、PassWall（`luci-app-passwall` / `passwall`）、`sing-box`、`xray-core`、
  `haproxy` 及对应的 geodata/核心二进制；即使同一批构建的 RAX3000M/Me 使用
  OpenClash/PassWall 配置，也不得将那些软件包配置套用到 WR30U。
- 构建守卫（硬性）：
  - `.config` 中不得出现 `CONFIG_PACKAGE_luci-app-openclash=y`、`CONFIG_PACKAGE_luci-app-passwall=y`、
    `CONFIG_PACKAGE_openclash=y`、`CONFIG_PACKAGE_passwall=y`、`CONFIG_PACKAGE_haproxy=y`、
    `CONFIG_PACKAGE_sing-box=y`、`CONFIG_PACKAGE_xray-core=y`；
  - 最终 rootfs 不得包含 `etc/openclash`、`usr/share/openclash`、`usr/share/openclash-ui-app`、
    `usr/sbin/haproxy` 等代理路径；WR30U 镜像输出应明确标注 minimal/无代理。
- 该规则对 WR30U 的所有发行版固件一致；不得因机型批次、灰度或补丁版本而放宽。
- 发布说明需注明 WR30U 为最小化无代理镜像；若误用非 minimal 配置，应停止发布/刷机并重建。

### WR30U 恢复异常与健康备份（强制）

- 每次升级前必须保留一份**健康备份**到 iCloud；升级后若出现 root 密码丢失（`/etc/shadow` 中 root 密码字段为空）、WiFi 无法起来、mtwifi 配置丢失或异常，按以下规则恢复：
  1. **跳过已损坏版本的备份**：不得使用异常版本上刚生成的“最新备份”（例如 root hash 为空、DAT 已被重置的备份）；向前查找并核对上一份健康备份（升级前、root 密码非空、mtwifi 配置与 DAT 完整）。
  2. 恢复前先核对健康备份内：`etc/shadow` root 密码字段长度非 0、`etc/config/wireless` 哈希、`etc/wireless/mediatek/mt7981.dbdc.b0.dat` / `b1.dat` 与其它 `/etc/wireless` 文件存在且哈希符合预期。
  3. 以**最小必要范围**恢复：仅替换健康备份中的 root 密码行（保留当前镜像的其它账户行，避免恢复已删除账户/包配置）、`/etc/config/wireless`、`/etc/wireless/l1profile.dat` 与 `/etc/wireless/mediatek/*.dat`；文件属主/权限保持 root，`/etc/shadow` 600。
  4. 恢复后确认 root 密码字段非空、`/etc/config/wireless` 与 DAT 哈希一致，执行 `wifi down && wifi up`（或必要时 reload）并确认主接口/SSID/信道恢复；不要仅因页面显示异常就全量回滚其它无关配置。
- **每次刷机后都应检查 root 密码是否仍为健康备份中的状态**：OpenWrt sysupgrade 可能以新镜像的空白 `/etc/shadow` 覆盖/未保留 root 密码；若发现 root 密码被重置，立即按上述健康备份恢复，不等待下次重启。
- 健康备份的识别与恢复过程必须脱敏记录（不写入密码哈希、私网地址、SSID、MAC、密钥），并在基线/验收记录中标注使用了哪一份备份及恢复结果。
- 若 `/root` 自定义脚本/工具、自定义 `/etc/init.d` 服务、`/etc/rc.local`、`/usr/bin` 自定义脚本或 `/etc/sysupgrade.conf` keep 列表在升级后丢失，说明新镜像默认 `sysupgrade.conf` 未保留自定义路径；必须从最后一份健康 mtwifi 备份**完整恢复这些配置与脚本**，恢复 `/etc/sysupgrade.conf` 的自定义 keep 列表，启用/启动对应服务，并核对 `/root` 关键脚本存在且权限正确，确保后续 sysupgrade 备份能继续包含 `/root/` 等路径。
- 完整恢复时仍须遵守 WR30U minimal/无代理基线：跳过备份中的 `/etc/openclash/` 等代理二进制/目录；账户信息保留当前镜像的账户行，仅按上述规则恢复 root 密码行，避免把已移除代理包的用户/配置带入 WR30U。
- 恢复完成后应重新生成一份健康备份到 iCloud（校验 SHA256），并确认备份内含 `root/rmac.sh` 等自定义脚本、`etc/shadow` root 密码字段非空、wireless 与 mtwifi DAT 哈希一致。

---

## 0.1 MT7981 崩溃诊断与自动恢复基线（强制，含 mainline）

适用于所有 MT7981 版本与发行线（正式 release、pre-release、灰度、回退，以及 OpenWrt mainline 试验/长期版本），无独立 pstore 分区的 RAX3000M/Me 与带 `crash_log` 分区的 WR30U 均须保持：

- **内核 panic 行为**：保持 `CONFIG_PANIC_ON_OOPS=y`（运行时 `/proc/sys/kernel/panic_on_oops=1`）和 `kernel.panic=3`（`/etc/sysctl.d/10-default.conf`）；任何构建/配置清理不得关闭 `panic_on_oops` 或删掉 `kernel.panic=3`。其含义是内核 Oops 会触发 panic 并等待 3 秒自动重启，避免带损坏状态继续运行，同时留出 pstore/串口落盘窗口。
- **RAX3000M/Me（无独立 pstore/crash_log MTD 分区）**：保持 `CONFIG_PSTORE=y`、`CONFIG_PSTORE_RAM=y`、`CONFIG_PSTORE_CONSOLE=y`、`CONFIG_PSTORE_PMSG=y`，并保留 DTS `reserved-memory` 的 `ramoops@42ff0000`；运行时 `/sys/module/pstore/parameters/backend` 必须为 `ramoops`，`/sys/fs/pstore` 已挂载。
- **WR30U（有 `crash_log` MTD 分区）**：保持 MTD pstore（`PSTORE_BLK`/`MTD_PSTORE` 绑定 `crash_log`，`crash_log` 可写，WR30U DTS 删除 `ramoops@42ff0000` 以避免双后端冲突）；运行时 backend 为 `pstore_blk` 并挂载 `/sys/fs/pstore`。
- **验收门禁**：每次构建/刷机后核对 `panic_on_oops=1`、`panic=3`、对应 pstore backend 与 `/sys/fs/pstore` 挂载；发布前保留一次可控 Oops 验证记录（确认 Oops/panic 写入 pstore 且随后自动重启恢复），但不在正常生产设备上例行做破坏性注入。
- **已知边界/后遗症**：
  - `panic_on_oops=1` 会把原本可能“带病继续运行”的 Oops 变成一次重启；持续性的启动/驱动缺陷可能造成重启循环，因此仍须保留健康备份、串口/外部日志与人工断电恢复手段。
  - RAX3000M/Me 的 `ramoops` 位于保留 RAM，只对热重启（panic/watchdog/软件重启）保留日志，冷断电或 bootloader 清空保留内存后会丢失；它不替代 MTD `crash_log`、串口或远程 syslog，占用的是少量保留内存、不产生 flash 磨损。
  - `panic=3` 期间不会同步文件系统或完成网络上报；在 panic 路径上只依赖 pstore/串口等同步写入，日志容量有限且会被后续记录覆盖。
- 该基线对上述机型的 mainline 与 chasey/ImmortalWrt 版本一致；升级/迁移至 mainline 后同样必须保留并在验收中核对，不得以“新版本默认不同”为由取消。

--- 

## 1. 上游检查

```bash
cd ~/Other/wrt_release
./tools/upstream-check.sh
MAX_COMMITS=40 ./tools/upstream-check.sh   # 提交多时看全
```

基线来自两处：

- `tools/release-baseline.tsv`：repo + release tag → 源码 commit
- release 正文里的 `@ <commit>`（表里没有时兜底）

输出 `review` 表示有内核/无线/安全相关提交，建议重编；`optional` 只含其它改动。

---

## 2. 本地构建（Lima）

```bash
limactl start lima-build
limactl shell lima-build
```

VM 内：

```sh
sudo iscsiadm -m node -l
sudo multipathd reconfigure
sudo mount /mnt/build
cd /mnt/build/projects/wrt/wrt_release
git pull --rebase origin main
```

> `git stash pop` 后必须检查冲突标记：
> `grep -rn "^<<<<<<<\|^>>>>>>>" wrt_core build.sh`

构建：

```sh
ADD_CONFIG_FRAGMENTS=local_extra ./build.sh <profile>
```

产物自动留在：

```text
artifacts/<profile>/     镜像、manifest、buildinfo、sha256sums
firmware/                扁平输出，供 Actions 使用
```

配置文件冲突、包路径冲突等修复见 `changelogs/`。

构建加速、缓存复用、断点续编和并行度注意事项见
[构建加速与缓存复用](build-acceleration.md)。

---

## 3. iCloud 备份（刷机前必须）

设备 → iCloud 目录：

```text
AX6600 / CS-02     iCloud/ax6600
AP8220             iCloud/ap8220
AX3600             iCloud/ax3600
AX6000 / NSS-EDMA  iCloud/ax6000/firmware/<build-id>
BE12 Pro           iCloud/be12pro
RAX3000M / WR30U   iCloud/rax3000m
```

配置备份（命名 `YYYYMMDD-HHMMSS-<hostname>.tar.gz`）：

```bash
ts=$(date +%Y%m%d-%H%M%S)
host=$(ssh root@<设备> 'cat /proc/sys/kernel/hostname')
ssh root@<设备> "sysupgrade -b /tmp/${ts}-${host}.tar.gz"
ssh root@<设备> "cat /tmp/${ts}-${host}.tar.gz" > "<iCloud 目录>/${ts}-${host}.tar.gz"
shasum -a 256 "<iCloud 目录>/${ts}-${host}.tar.gz"
# 与设备上 sha256sum /tmp/${ts}-${host}.tar.gz 比对
```

AX6000 的 `iCloud/ax6000/firmware/` 按 build 分目录、历史版本原地保留：

```text
iCloud/ax6000/firmware/<build-id>/
  openwrt-...-squashfs-sysupgrade.bin
  YYYYMMDD-HHMMSS-<hostname>.tar.gz
  SHA256SUMS
```

每个 build 目录只放一个用于升级/回退的 `*-squashfs-sysupgrade.bin` 和该版本
升级前系统备份；factory/initramfs 镜像留在本地构建输出和 GitHub release，
不放进 iCloud firmware。旧 `<build-id>` 目录不删除，每次新 build 新增一个目录。
可直接用：

```bash
DEV=root@<设备> \
ICLOUD_DIR="$HOME/Library/Mobile Documents/com~apple~CloudDocs/ax6000/firmware" \
auto/xiaomi_ax6000_nss_edma/scripts/archive-icloud.sh <build-dir>/openwrt-...-squashfs-sysupgrade.bin
```

`<build-id>` 默认取镜像父目录名（`ax6000-nss-<日期>-<时间>-<sha>`），也可以用
`BUILD_ID=...` 指定。必须在刷机前执行，保证备份是升级前的系统。

### AX6600 额外门禁

AX6600 的 `sysupgrade` 内部是 `reboot -f`，升级前必须先落盘：

```bash
for h in ap1 ap2; do
  ssh "$h" '/root/pre-upgrade/pre-upgrade.sh' || { echo "ABORT: $h"; exit 1; }
done
```

任一台失败就中止升级。

---

## 4. 刷机与验收

```bash
scp <镜像> root@<设备>:/tmp/up.bin
ssh root@<设备> 'sha256sum /tmp/up.bin'      # 必须与 artifact 一致
ssh root@<设备> 'nohup sysupgrade -v /tmp/up.bin >/tmp/sysupgrade.log 2>&1 &'
```

默认保留配置，逐台进行；指定跳过的设备（如 AP8220-P2）不要动。

启动后验收：

> 基础验收标准：刷机后能正常启动即可发布 release；以下版本、服务、无线和配置检查可作为按需的深入验收。

```sh
. /etc/openwrt_release; echo "$DISTRIB_DESCRIPTION"
echo "$DISTRIB_BUILD_ID"; uname -r
ls /etc/config | wc -l
/etc/init.d/ksmbd status
iw dev | grep -c Interface
```

检查点：

- build id 与本次构建一致，版本尾部带 `<YYYYMMDD HHMMSS> - <分支> <commit>`
- 内核版本符合预期（如 6.12.118）
- 配置数量与升级前接近，LAN 地址不变
- 对应服务正常（ksmbd / haproxy / PassWall 名单）
- 无线接口数量正常

### 无线 profile / BSSID 保留

`/etc/wireless/mediatek/DBDC_card0.dat`、`mt7981.dbdc.b0.dat`、`mt7981.dbdc.b1.dat` 是 per-device profile，内含 `MacAddress` / `MacAddress1..N`，由 `/root/rmac.sh` 维护。刷机前后只 preserve/restore **同一台** 的文件，禁止从另一台复制；profile 缺失时在目标机运行 `/root/rmac.sh` 生成随机本地管理 MAC，或恢复该机自己的 `/root/rmac-backup-*.tar.gz`。验收时用 `strings ... | grep '^MacAddress'` 和 `md5sum` 对比两台，确认 BSSID 不重复。详见 `issues/2026-12-07-rax3000m-bssid-clone-storm.md`。

### mtwifi 无线页面

`luci-app-mtwifi-cfg` 的 `mtwifi` 无线页由 `/etc/uci-defaults/luci-app-mtwifi-cfg.default` 从 `/usr/share/luci-app-mtwifi-cfg/wireless-mtk.js` 移入 `/www/luci-static/resources/view/network/wireless.js`。如果升级后 Wireless 页只显示“某些信道可能被限制为仅限室内使用…”，看不到信道/beacon，说明这个 uci-defaults 没执行；手动执行：

```sh
sh /etc/uci-defaults/luci-app-mtwifi-cfg.default
rm -rf /tmp/luci-modulecache /tmp/luci-indexcache*
```

文件大小可作判断：标准页约 86.7KB，`mtwifi` 页约 94.9KB。

浏览器可能缓存了旧的 86.7KB 标准页（`?v=` 是 LuCI 版本号，不是文件哈希，替换文件不会自动失效）。换页后需要硬刷新：Chrome `Cmd/Ctrl+Shift+R`，或 DevTools → Network 勾选 Disable cache 后刷新；否则页面会停在“加载视图中…”或字段空白。可在 DevTools → Network 里看 `wireless.js` 的 `encodedBodySize` 是否为 94.9KB。

RAX 构建的 `stamp-version.sh` 会写入 `99-luci-version-commit` uci-defaults，把 `/etc/wrt_release` 的 `SOURCE_REV` 追加到 `/usr/share/ucode/luci/template/header.ut` 和 Argon `head.ut` 的 `luci.js?v=`，所以新构建的 `wireless.js` URL 自带 commit，浏览器缓存自动失效；同一构建内手动替换页面仍需硬刷新或手动追加版本。详见 `issues/2026-12-07-mtwifi-wireless-page-cache.md`。

---

## 5. 归档

```text
firmware-<MODEL>-<YYYYMMDD>.bin                 通用固件
libwrt-...-<日期>.bin / ...-20261128.itb        原始资产名 + 日期
YYYYMMDD-HHMMSS-<hostname>.tar.gz              升级前配置备份
```

AX6000 iCloud `ax6000/firmware/` 仅保留一个
`*-squashfs-sysupgrade.bin` + 上述备份；不重复放 factory/initramfs。

规则：

- **同型号、同 sha256 的镜像只保留一份**（例如 AX6600 P1/P2 用同一镜像）
- 归档后核对 sha256 与构建产物一致

---

## 6. GitHub Release

tag 直接使用镜像里的 `DISTRIB_BUILD_ID`，例如：

```text
26.11.28_08.07.28_jdcloud_ipq60xx_libwrt
rax3000m-20261124
```

资产按机型：

```text
CS-02      factory + sysupgrade + manifest + config/feeds/version buildinfo + SHA256SUMS
AP8220     sysupgrade + manifest + SHA256SUMS
AX3600     sysupgrade + manifest + SHA256SUMS
BE12 Pro   sysupgrade + initramfs + manifest + SHA256SUMS
RAX 系列   sysupgrade/recovery + preloader/FIP/GPT + manifest + buildinfo + RELEASE.txt + SHA256SUMS
```

release notes 必须包含：

```text
上游仓库与 commit、内核版本、主要软件包版本、刷机验证范围
```

禁止出现私网 IP、SSH 目标、主机名、MAC、SSID、真实密钥。

发布后更新基线：

```text
tools/release-baseline.tsv
<repo>\t<tag>\t<源码 commit>\t<备注>
```

删除被取代的 release 时，同步删掉对应基线行。

---

## 7. 变更记录

每次构建/排障在 `changelogs/` 留一篇：

```text
YYYY-MM-DD_<主题>.md
```

写清背景、改动、验证结果和后续 TODO。

---

## 8. Lima 收尾

```sh
sudo umount /mnt/build
sudo systemctl stop iscsi-split.service
sudo iscsiadm -m node -u
sudo multipath -F
limactl stop lima-build
```

不要直接 `limactl stop`：iSCSI 上的 ext4 需要先干净卸载。

---

## 9. 快速检查清单

```text
[ ] upstream-check 结果已确认
[ ] 构建成功，artifacts 完整
[ ] iCloud 配置备份完成并校验
[ ] AX6600 pre-upgrade gate 通过
[ ] 镜像 sha256 与产物一致
[ ] 逐台刷机并验收
[ ] iCloud 固件归档（同哈希只留一份）
[ ] release 发布，notes 无敏感信息
[ ] tools/release-baseline.tsv 已更新并提交
[ ] changelog 已提交
[ ] Lima 干净关闭
```
