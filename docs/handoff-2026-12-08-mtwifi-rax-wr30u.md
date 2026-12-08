# Handoff — mtwifi / RAX3000M / RAX3000Me 256M / WR30U / BE12 Pro

日期：2026-12-08  
目标会话：`ses_da9f4e20affeSBJVOiiJzlcus0`

## 1. 负责范围

- mtwifi（MT7981）无线页面/驱动/quick settings
- RAX3000M（128M / 256M）、RAX3000Me 256M
- WR30U（stock / ubootmod，minimal 无代理）
- BE12 Pro（MT7987 + MT7992，wifi7，chasey `25.12-dev-wifi7`）
- 相关公共线：AP8220、AX6600、AX3600（LibWrt 25.12-nss）
- 12 台 AP 的 IP/标签在 `tools/ap-patrol/targets.conf`（.144/.146/.148/.149/.145/.150/.151/.155/.156/.23/.152/.153）
- SSH：`root@192.168.2.x`，key `~/.ssh/id_ed25519_vps_ap`，`StrictHostKeyChecking no`

## 2. 仓库与分支

| 用途 | 仓库/路径 | 说明 |
| --- | --- | --- |
| RAX/WR30U 构建 | `kaiwater/immortalwrt-mt798x-build`；Mac clone `/Users/bob/Other/wrt_work/build-repo` | workflows + defconfig + inject/prepare 脚本 |
| BE12/LibWrt 构建 | `kaiwater/wrt_release`；`/Users/bob/Other/wrt_release` | `build.sh`、`wrt_core/`、`compilecfg/`、`deconfig/` |
| 上游 | `chasey-dev/immortalwrt-mt798x-rebase` | `25.12`（RAX/WR30U）；`25.12-dev-wifi7`（BE12） |
| Lima 构建树 | `/mnt/qnap/projects/wrt/wrt_release` | `libwrt`、`libwrt-807x`、`mt798x-wifi7`、`immortalwrt` |
| Lima RAX source | `/mnt/qnap/projects/wrt/rax-src` | 当前 `local-build-25.12`；PR 分支 `luci-mtwifi-cache-bust` 保留 |
| Lima build repo | `/mnt/qnap/projects/wrt/wrt-build` | 当前 `65cfe85` |

关键当前 HEAD：

- chasey `25.12`：`974dbf44`（5 个 `mtwifi-cfg-ucode` 提交）
- chasey `25.12-dev-wifi7`：`dca9468`（无新提交）
- build repo main：`65cfe85`
- wrt_release main：`29bb4ad`

## 3. 暗号 / 检查 commit

### 3.1 LuCI `?v=` 暗号

- 位置：
  - `/usr/share/ucode/luci/template/header.ut` 的 `luci.js?v=...`
  - Argon：`/usr/share/ucode/luci/template/themes/argon/head.ut` 的 `version.luciversion`
- mtwifi 替换页的 cache-bust 形式：
  - `?v=26.322...-<chasey-commit>`（如 `-573c5cd`）
  - 上游 PR #156 改为 `-mtwifi-<md5>`（`wireless.js` 的 md5）
- 设备侧检查：

```sh
grep -n "luci.js?v=" /usr/share/ucode/luci/template/header.ut
grep -n "luciversion" /usr/share/ucode/luci/template/themes/argon/head.ut
curl -s http://127.0.0.1/luci-static/resources/luci.js | wc -c
```

- 标准 `wireless.js`：86,705 B
- mtwifi 页：94,908 B（文本 94,902）
- Chrome：DevTools → Network → `luci.js?v=`，或用 `performance.getEntriesByName(...)` 看 `encodedBodySize`

### 3.2 上游 commit 检查脚本

```sh
cd /Users/bob/Other/wrt_release
MAX_COMMITS=60 ./tools/upstream-check.sh
```

- 对比 4 条线：LibWrt、AP8220、chasey wifi7、chasey 25.12
- 基线：`tools/release-baseline.tsv`；兜底 `tools/upstream-baseline.tsv`
- `release-baseline.tsv` 记录 release/tag/commit，发布后要更新

### 3.3 镜像/构建 commit 检查

```sh
# 设备
. /etc/openwrt_release; echo "$DISTRIB_DESCRIPTION"
apk list -I | grep -E 'mtwifi-cfg-ucode|smartdns|luci-app-openclash'

# GHA release 资产
gh release download <tag> -R kaiwater/immortalwrt-mt798x-build -p manifest -p config.buildinfo
grep -E 'smartdns|mtwifi-cfg-ucode' manifest
grep -E 'INCLUDE_SmartDNS|PACKAGE_smartdns' config.buildinfo
```

- `mtwifi-cfg-ucode 3-r2` = 含 chasey 974dbf44 的 5 个提交
- SmartDNS 三个包应为 0
- 构建日志看 `HEAD is now at <sha>`

## 4. 本次主要修复

### 4.1 SmartDNS 根除（设备 + 构建）

- 原因：`/etc/init.d/smartdns` 的 `set_forward_dnsmasq()` / `set_main_dns()` 改写 dnsmasq 上游，PassWall 切 chinadns-ng 后残留 `127.0.0.1#15354` 死上游，叠加 `all-servers` 导致投毒抢答。
- 构建侧：
  - `wrt_release`：`152477a`、`a675799`、`29bb4ad`
    - 删 `luci-app-smartdns`、`INCLUDE_SmartDNS`、`smartdns`、i18n
    - 删 4 个 `passwall-smartdns-*.patch` + `100-smartdns-optimize.patch`
    - 删 `update_smartdns()`、`apply_hash_fixes()`
  - build repo：`a53df56`（RAX/WR30U/AX6000 defconfig）、`b2938a0c`（Me-256M 包列表）
- 设备侧：12 台全部清理，`/etc/config` 中 `smartdns`/`15354` 为 0
  - `.144/.148/.152`：旧 PassWall 包硬依赖 smartdns，已移除已禁用的 PassWall LuCI 包
  - `.150/.151`：删死上游、清 `noresolv`、`rebind_protection=1`
  - 备份：各设备 `/root/smartdns-cleanup-20261207/`
- 文档：`changelogs/2026-12-07_remove-smartdns.md`、`docs/issues/2026-12-07-passwall-dnsmasq-stale-upstream.md`

### 4.2 mtwifi 无线页缓存 bug

- 现象：Chrome 缓存 86,705B 标准页，`?v=` 不变；Safari 正常显示 mtwifi 页。
- 修法：替换 `wireless.js` 后把 `-mtwifi-<md5>` 追加到 `header.ut` / Argon `head.ut` 的 `luci.js?v=`，重启 `uhttpd`；`Makefile` 加 `postinst` 让升级也刷新。
- 上游 PR：`chasey-dev/immortalwrt-mt798x-rebase#156`（open）
  - 分支 `kaiwater:luci-mtwifi-cache-bust`
  - 只改 `luci-app-mtwifi-cfg` 的 uci-defaults + Makefile
- 本地设备 `.144/.146/.148/.149` 曾用 `-573c5cd` 手工补丁临时修复。

### 4.3 OpenClash core / geodata

- 问题：CI `auto_rax3000m.yml` 原来不跑 `prepare-openclash.sh`，镜像缺 `clash_meta`，OpenClash 起不来。
- 修复：
  - `auto_rax3000m.yml` 在 defconfig 后执行 `prepare-openclash.sh`（commit `9f3e832a`）
  - `prepare-openclash.sh` 保留 `Country.mmdb`（200K）作为 GEOIP 兜底，删 `GeoSite.dat`/`chnlist`，复制 `gfwlist`（commit `65cfe85`）
  - 本地 `build-rax-set.sh` / `rebuild-rax-core.sh` 调同一脚本
- geodata 策略：不打包大 `GeoSite`/`GeoIP`；OpenClash 自带 `geoip_auto_update=1`/`geosite_auto_update=1`（每周一 cron）或手动更新。
- `gfwlist` 不是 `GEOSITE` 的兜底；`Country.mmdb`/`geoip.metadb` 只覆盖 `GEOIP`。
- 当前 `.148` OpenClash provider 订阅 404（`speedtest.jp.systemd.icu:10698/sce-ai/providers/*.yaml`），需更新订阅。

## 5. 本次升级结果

| 设备 | 状态 |
| --- | --- |
| `.148` RAX3000M 256M | `r0-974dbf4`，无 SmartDNS，OpenClash core 已从备份恢复，WiFi 正常；DAT `f2:62:5a:ca:99:f7`；overlay ~80M/122M；provider 404 |
| `.149` WR30U stock | `r0-974dbf4`，无 SmartDNS，WiFi 正常；DAT `da:3d:b9:a9:d9:39`；overlay 212K |
| `.144` RAX3000Me 256M | 仍为旧固件；最终 CI `48063977565` 进行中（Me-256M 完整包），该 run 在 core 修复前启动，刷后需补 `clash_meta` |
| 其他 9 台 | SmartDNS 已清理；`.146/.150/.151/.152/.156` 等见上 |

- iCloud 备份：
  `~/Library/Mobile Documents/com~apple~CloudDocs/OpenWrt-Backups/2026-12-08-upgrade-148-149/`
  （sysupgrade、`/root` + DAT、包列表、uci）
- `.144/.148` 的 PassWall LuCI 包已移除（设备上），新 CI 镜像会重新带 PassWall 包但不依赖 SmartDNS。

## 6. Lima 操作方法

```sh
limactl shell qnap-test -- sh -lc '<command>'
limactl copy <local> qnap-test:/path
```

- 路径：
  - `/mnt/qnap/projects/wrt/wrt_release`
  - `/mnt/qnap/projects/wrt/wrt-build`
  - `/mnt/qnap/projects/wrt/rax-src`
  - `/mnt/qnap/logs`、`/mnt/qnap/dl`、`/mnt/qnap/ccache`
- 本地脚本：
  - `/mnt/qnap/projects/wrt/build-rax-set.sh`（RAX 128M/256M/Me-256M + WR30U）
  - `/mnt/qnap/projects/wrt/rebuild-rax-core.sh`
  - `/mnt/qnap/projects/wrt/sync-rax-sources.sh`
- 代理：
  - 默认 `BUILD_PROXY=http://192.168.2.144:7881`（编译下载代理）
  - `BUILD_PROXY=` 强制直连
  - `sync-rax-sources.sh` 的 git 同步默认直连（大仓库经 7881 会 SSL timeout）；下载走 7881
- `sync-rax-sources.sh` 会：
  1. `wrt-build` → `origin/main`
  2. `rax-src` → `origin/25.12`（`local-build-25.12`）
  3. 重新注入 `inject-rax3000m-256m.py` + `inject-rax3000me-256m.py`
  4. dropbear patches、保留本地 mtwifi 温度补丁
  5. 清理 `rax3000m-openclash-nopw128.config` 的 SmartDNS
- Lima 是 arm64：BE12/需要 golang host 的树会 `go-bootstrap cannot be installed on linux/arm64`，用 GHA（x86_64）。
- 可用性检查：`curl -sI` / `git ls-remote`；GitHub 直连偶发卡住，重试或显式 `BUILD_PROXY=...`。

## 7. 历史文档位置

- `/Users/bob/Other/wrt_release/docs/firmware-update-workflow.md`
- `/Users/bob/Other/wrt_release/docs/handoff-2026-12-01-build-and-tracking.md`
- `/Users/bob/Other/wrt_release/docs/handoff-2026-12-02-agent-roles.md`
- `/Users/bob/Other/wrt_release/docs/handoff-2026-12-02-milestone-v1.md`
- `/Users/bob/Other/wrt_release/docs/issues/2026-12-07-mtwifi-wireless-page-cache.md`
- `/Users/bob/Other/wrt_release/docs/issues/2026-12-07-passwall-dnsmasq-stale-upstream.md`
- `/Users/bob/Other/wrt_release/docs/issues/2026-12-07-rax3000m-bssid-clone-storm.md`
- `/Users/bob/Other/wrt_release/docs/issues/2026-12-07-duplicate-bssid-color-storm.md`
- `/Users/bob/Other/wrt_release/docs/issues/2026-12-03-dnsmasq-serversfile-ujail.md`
- `/Users/bob/Other/wrt_release/docs/issues/2026-12-05-ap8220-ddr-hang-recovery.md`
- `/Users/bob/Other/wrt_release/changelogs/2026-12-07_remove-smartdns.md`
- `/Users/bob/Other/wrt_release/changelogs/2026-12-06_rebuild-and-release.md`
- `/Users/bob/Other/wrt_release/changelogs/2026-12-07_ax3600-rebuild-and-release.md`
- `/Users/bob/Other/wrt_release/tools/README.md`、`docs/package-inventory.md`

## 8. 待办

1. `.144`：等 `48063977565` 完成，刷 `cmcc_rax3000me-256m-squashfs-sysupgrade.itb`；从 `.148` 或自己的 `/root/openclash-static-backup` 恢复 `clash_meta`；验证 OpenClash/WiFi/DAT。
2. `.148`：更新 OpenClash 订阅地址（当前 404）；geodata 自动更新为每周 cron，首次可手动更新。
3. `.148` 空间：`/root` 备份 48M + geodata 27M；可选清理旧 OpenClash 备份 tar、删除冗余 GeoSite（`/rom` 与 `/etc` 同哈希时）。
4. 上游 PR #156 等 chasey review/merge；合并后新构建自动带 `-mtwifi-<hash>`。
5. 若重新构建 RAX：workflow 已含 core/Country.mmdb 修复；本地 `sync-rax-sources.sh` 先跑一次。
6. `sync-rax-sources.sh` 本次验证因 GitHub 直连卡住被中止；下次网络正常时重跑，确认 `wrt-build`/`rax-src` 更新。

## 9. 关键 commit / run

- wrt_release：`152477a`、`a675799`、`29bb4ad`
- build repo：`a53df56`、`b2938a0c`、`e0f97a7d`、`9f3e832a`、`65cfe85`
- GHA：
  - BE12：`47800313042`（success，`26.12.07_18.36.28_tenda_be12_pro_immwrt`）
  - RAX：`47858789108`（success，`build-20261207-1`）、`48014588680`（success，`build-20261208-2`）、`48063977565`（in progress）
  - WR30U：`48013044328`（success，`wr30u-20261208-1`）
- Release：`build-20261208-2`、`wr30u-20261208-1`、`build-20261207-1`
