# BE12 Pro 适配 OpenWrt mainline 的经验

本文记录把现有设备 profile 从 chasey（mt_wifi7 厂商无线栈）切到
OpenWrt mainline（mt76）时的改动和排查经验，适用于 `wrt_release`
里使用同一套 `compile_base.config` + fragments 的其他源码切换场景。

## 1. 背景与目标

新增 profile：

```text
wrt_core/compilecfg/tenda_be12_pro_openwrt.ini
wrt_core/deconfig/tenda_be12_pro_openwrt.config
```

目标是在**保持同一套通用软件基础**的前提下，改用 OpenWrt mainline
作为源码：

```text
REPO_URL=https://github.com/openwrt/openwrt.git
REPO_BRANCH=main
BUILD_DIR=openwrt-mainline
CONFIG_FRAGMENTS=openclash,light_apps,tenda_be12_pro_minimal
```

`compile_base.config` 和 fragments 尽量原样复用；设备专属差异只放在
新的 `.ini` / `.config` 和必要的构建脚本兼容判断里。

## 2. 先确认新上游是否真的支持设备

在 OpenWrt mainline（本次验证基线 `627e6a56071c`）确认过：

- `target/linux/mediatek/dts/mt7987a-tenda-be12-pro.dts`
- `target/linux/mediatek/image/filogic.mk` 中的 `Device/tenda_be12-pro`
- `tenda-mkdualimageheader` 镜像规则
- `target/linux/mediatek/filogic/base-files/etc/board.d/02_network`
  中的 `tenda,be12-pro`
- 设备包：`mt7987-2p5g-phy-firmware`、`airoha-en8811h-firmware`、
  `kmod-phy-airoha-en8811h`、`kmod-mt7992-firmware`
- DTS 无线节点使用 `mediatek,mt76`（mainline mt76 栈）

注意：mainline 的无线栈与 chasey 的 `mt_wifi7` 厂商栈不同。切源后
不会再有 `mt_wifi7`、`luci-app-mtwifi-cfg` 等厂商组件，Wi-Fi 行为和
可用功能会与 chasey profile 不同；repo 里针对 `mt_wifi7` 的补丁函数
会因目录不存在而自动跳过。

## 3. 为什么不是只改 REPO_URL

不能只复制 `tenda_be12_pro_openclash.ini` 后改 `REPO_URL`：

1. **`BUILD_DIR` 必须独立**
   - 现有 chasey profile 使用 `mt798x-wifi7`，其 git `origin` 是
     chasey 仓库。
   - `repo.sh` 更新时按现有目录的 `origin/$REPO_BRANCH` 复位；
     复用目录会 fetch/reset 到错误源。
   - mainline profile 单独使用 `BUILD_DIR=openwrt-mainline`。

2. **去掉 chasey 专属 `BASE_CONFIG`**
   - 原 `BASE_CONFIG=defconfig/low-mem-512m/mt7987-mt7992-be7200.config`
     只存在于 chasey 源码树，OpenWrt mainline 没有该文件。
   - 去掉 `BASE_CONFIG` / `BASE_CONFIG_FILTER` 后，由 mainline 目标定义
     提供设备默认包，再叠加 `tenda_be12_pro_openwrt.config`、
     `compile_base.config` 和 fragments。

3. **设备符号保持一致**
   - mainline 仍使用：
     `CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_tenda_be12-pro=y`

## 4. 用 debug 模式先拿到合法 `.config`

在 Linux 构建机（需 bash 4+；macOS 自带 bash 3.2 不支持 `local -n`）
执行：

```bash
./build.sh tenda_be12_pro_openwrt debug
```

`debug` 会执行到 `make defconfig` 后停止，不进入编译。本次成功结果：

- 源码：`openwrt/openwrt` main @ `627e6a56071c`
- 生成：`openwrt-mainline/.config`
- 统计：1246 个 `=y`，0 个 `=m`
- 关键 `=y`：

```text
CONFIG_TARGET_mediatek=y
CONFIG_TARGET_mediatek_filogic=y
CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_tenda_be12-pro=y
CONFIG_PACKAGE_kmod-mt7992-firmware=y
CONFIG_PACKAGE_mt7987-2p5g-phy-firmware=y
CONFIG_PACKAGE_airoha-en8811h-firmware=y
CONFIG_PACKAGE_kmod-phy-airoha-en8811h=y
CONFIG_PACKAGE_wpad-basic-mbedtls=y
CONFIG_PACKAGE_luci=y
CONFIG_PACKAGE_luci-base=y
CONFIG_PACKAGE_luci-i18n-base-zh-cn=y
CONFIG_PACKAGE_uhttpd=y
CONFIG_PACKAGE_dnsmasq-full=y
CONFIG_PACKAGE_luci-app-openclash=y
CONFIG_PACKAGE_luci-theme-argon=y
CONFIG_PACKAGE_luci-theme-bootstrap=y
CONFIG_PACKAGE_default-settings=y
CONFIG_PACKAGE_default-settings-chn=y
```

OpenClash profile 预期关闭项：

```text
# CONFIG_PACKAGE_luci-app-passwall is not set
# CONFIG_PACKAGE_luci-app-istorex is not set
# CONFIG_PACKAGE_luci-app-lucky is not set
# CONFIG_PACKAGE_luci-app-quickstart is not set
```

`make defconfig` 的 metadata WARNING 里有一些未选中包（gst 插件、
cloudflarespeedtest、mwan3、trojan-plus 等）的缺失依赖噪音，不能只看
“有 WARNING 就当失败”；应区分是否有被选中的包受影响。

## 5. 本次遇到的兼容点与通用修法

### 5.1 golang 版本化 host 依赖兼容

`fix_golang_versioned_build_deps()` 原逻辑假设：

- golang 源包在 `./feeds/packages/lang/golang/golang/Makefile`
- `golang1.27` 源包在旧路径 `./feeds/packages/lang/golang1.27`

新版 packages feed 实际把两个包并列放在：

```text
feeds/packages/lang/golang/golang/
feeds/packages/lang/golang/golang1.27/
```

另外 `set -e` + `trap ... ERR` 下，进程替换里的 `grep` 无匹配会触发
ERR trap，把错误文本输出成 while 循环的输入，最终传给 `sed` 报
`can't read Error occurred...`。修法：

- 同时检查新旧两个 `golang1.27` 路径；
- `grep` 加 `|| true`，循环内跳过空行。

### 5.2 base-files board.json 补丁兼容

旧 25.12 分支的 `82_config_generate` 用 `[ -f /etc/board.json ]`
判断，repo 通过补丁改成 `-s` 并调整 `board_detect`。

OpenWrt mainline 已经改为：

```sh
[ -s /etc/board-base.json ] || { ... }
/bin/board_detect
```

因此旧补丁不适用，也不应强行打。修法是先检查目标文件内容：

- 已有 `[ -s /etc/board.json ]` 或 `[ -s /etc/board-base.json ]`
  时直接跳过；
- 只有旧布局才打补丁，且保持 `--fuzz=0`。

经验：**目标文件存在不代表补丁适用**；兼容函数应根据内容特征判断
上游是否已修复/布局是否变化。

### 5.3 新 BUILD_DIR 缺少 `dl/`

首次在新 `BUILD_DIR` 运行 `update.sh` 时，`update_openclash_core()`
直接 `wget -O "$BUILD_DIR/dl/openclash-core-meta-arm64.tar.gz"`，此时
新目录还没有 `dl/`，wget 报路径不存在，函数降级为“运行期下载”，
同时跳过后续 geo 数据注入。

修法：下载前 `mkdir -p "$BUILD_DIR/dl"`。经验：任何脚本写入
`$BUILD_DIR/dl` 前都不能假设别的步骤已经建过目录，尤其是新建源码树
和首次构建。

## 6. 通用适配检查清单

新增一个切源/mainline profile 时：

1. **查新上游设备支持**
   - DTS、`image/filogic.mk`（或对应 target 的 image 规则）、
     `board.d/02_network`、默认 `DEVICE_PACKAGES`、无线/网络驱动栈。

2. **建 profile 文件对**
   - `wrt_core/compilecfg/<name>.ini`
   - `wrt_core/deconfig/<name>.config`
   - 使用独立 `BUILD_DIR`，避免覆盖已有源的 git origin。
   - 只有确认新源码存在对应配置基底时才保留 `BASE_CONFIG`；
     否则删掉 `BASE_CONFIG` / `BASE_CONFIG_FILTER`。

3. **先跑 debug 到 defconfig**
   - Linux VM/bash 4+：`./build.sh <profile> debug`
   - 检查日志是否出现补丁失败、下载失败、硬编码路径不存在。

4. **检查生成 `.config`**
   - `=y` / `=m` 数量和关键包状态；
   - 目标设备符号、固件/kmod、base/LuCI/uhttpd/dnsmasq、profile 预期
     开启/关闭项；
   - 区分未选中包的 metadata WARNING 与真正被选中包的依赖缺失。

5. **让脚本兼容上游布局变化**
   - 路径判断同时覆盖新旧布局；
   - 上游已修复的旧补丁通过目标文件内容特征跳过；
   - `set -e` 环境下避免 grep 失败触发 trap/污染管道；
   - 新目录首次使用前显式 `mkdir -p`。

6. **配置稳定后才进入完整构建**
   - `debug` 通过不等于编译通过；下一步再跑完整 `./build.sh <profile>`。
   - 构建/更新后执行本机 `docs/mirror-sync.sh` 回填；新增的
     `BUILD_DIR/dl` 也要加入镜像回填的目录列表（本机脚本不进 Git）。

## 7. 相关提交

- `13d355a`：新增 `tenda_be12_pro_openwrt` profile
- `85a48e6`：兼容 mainline golang 布局与 `82_config_generate`
- `a3ba367`：OpenClash meta core 下载前创建 `dl/`
