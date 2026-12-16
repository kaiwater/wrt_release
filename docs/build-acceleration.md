# 构建加速与缓存复用

适用于 `wrt_release` 的本地 Lima 构建和 GitHub Actions 构建。核心思路是：
**保留可复用缓存、提前准备大文件、先做低成本配置验证、避免重复 feed
克隆和并发抢占**；所有加速手段都不能绕过源码包 SHA256 校验。

## 1. 先选对构建入口

根据当前目的选择最小开销的命令：

| 目的 | 命令 | 是否拉源码/克隆 feeds | 是否编译 |
| --- | --- | --- | --- |
| 只看配置片段组合 | `./build.sh <profile> config_preview` | 否 | 否 |
| 验证 `update.sh`、补丁、feeds 和 `make defconfig` | `./build.sh <profile> debug` | 是 | 否，停在 `.config` |
| 产出可刷机镜像 | `./build.sh <profile>` | 是 | 是 |

经验：

- 改 `.ini`、`BASE_CONFIG`、fragments 时先用 `config_preview`。
- 改 mainline 兼容脚本、补丁、包配置后先跑 `debug`，检查 `.config`
  里的 `=y` 状态和日志 WARNING/ERROR，不要直接等完整编译。
- `debug` 成功后再决定是否完整编译；`debug` 本身也会执行一次
  `update.sh` 和 feeds 克隆，反复跑 `debug` 同样有网络开销。

## 2. 四层缓存要保住

### 2.1 源码包缓存 `dl/`

- 每个构建目录有独立缓存：`<repo>/<BUILD_DIR>/dl/`。
- OpenWrt 的 `scripts/download.pl` 会按 Makefile/内核版本中的 SHA256
  校验并复用已有文件；文件哈希不匹配时会删除重下。
- **不要为了“干净”删除整个 `dl/`**；大型包重新下载代价很高：
  例如 `linux-firmware-*.tar.xz`（约 650 MiB）和内核源码包
  （约 150 MiB）可能耗时数小时。
- 多个构建目录（例如不同源/不同 profile）之间可以共享同一个已校验文件，
  复制后仍应让构建流程再次校验哈希。

### 2.2 编译目录 `build_dir/` 与 `staging_dir/`

- 本地 `build.sh` 的最终清理只针对 `action_build`；正常本地构建会保留
  `<BUILD_DIR>/build_dir`、`<BUILD_DIR>/staging_dir`、`<BUILD_DIR>/dl`
  等缓存目录，不要手工 `rm -rf`。
- 包级增量编译只需清理对应包的目录，例如：
  ```bash
  cd <repo>/<BUILD_DIR>
  rm -rf build_dir/target-*/<pkg>-<ver>
  make -j$(nproc+1) package/<pkg>/compile V=s
  ```
  不要因为单个包失败就删除整棵 `build_dir/` 或 `staging_dir/`。
- 同一 `BUILD_DIR` 被多个 profile 共用时（例如 AP8220/AX3600），
  每次重新配置 `.config` 后 `make` 仍能复用未受影响的编译产物；
  不同 profile 的产物由 `artifacts/<profile>/` 分开保留。

### 2.3 共享 ccache

- `build.sh` 在检测到构建机共享 ccache 目录时会自动写入
  `CONFIG_CCACHE_DIR=...`；本地 Lima 构建应尽量保持该缓存长期存在。
- GitHub Actions 使用 workflow 的独立 ccache 缓存；缓存 key 包含模型等
  维度，避免不同构建相互覆盖。
- 频繁重编时尽量保持工具链、架构、`CONFIG_CCACHE` 相关参数稳定；
  更换编译器/全局 CFLAGS 会让 cache miss 增多。
- 注意 ccache 只加速 C/C++ 编译，**无法加速下载、feeds 克隆和包源码
  解压**。

### 2.4 语言工具链与 bootstrap

- Lima 为 arm64 时，`build.sh` 会复用 `/opt/go-bootstrap`，跳过下载约
  70 MiB 的 Go bootstrap 并绕过 feed 的架构白名单问题。
- 不需要重复删除 `/opt/go-bootstrap`；只有上游要求升级 Go 版本时再处理。

## 3. 本地 dl 镜像与大型包预热

本机有本地 `dl` 镜像与每 10 分钟自动回填（镜像目录、清单、预取脚本见
本机 `docs/local-dl-mirror.md`，该文档不入 Git 仓库）：

- 回填脚本对比构建机多个 `dl`（含 `libwrt-807x`、`libwrt`、
  `mt798x-wifi7`、`openwrt-mainline`、共享缓存）与镜像目录，只补缺失文件，
  跳过 `.*`、`*.download`、`*.dl`、`*.hash`。
- 有新增时才 rsync 并重建 `_manifest.tsv` / `index.html`；无新增时直接退出。
- 旧版本清理上限当前为每包 12 个版本；清理前先 `--cleanup` dry-run，
  不要在没有确认的情况下 `--apply`。

### 预热原则

1. **只在构建空闲时预取**：不要在构建正在下载时向同一个 `dl/` 写入文件，
   避免两个写手同时写 `<file>.dl`。
2. 预取脚本按 `_manifest.tsv` 中的 `sha256` 校验临时文件，成功后原子改名；
   失败只删除临时文件，不覆盖已有缓存。
3. 对于 100 MiB 以上的大包（`linux-firmware`、内核源码、大工具链包），
   优先检查本地镜像是否已有完整文件；镜像中已有且 SHA256 与 Makefile/
   下载日志中的期望值一致时，可直接复制到构建目录 `dl/`，避免重复慢速下载。
4. 如果上游 URL 是滚动 `latest` 且文件频繁更新，不要用写死的旧 SHA 去碰运气；
   构建脚本应校验官方 release 元数据/资产摘要或明确的固定版本文件。

### 下载卡住时的恢复

判断是慢速还是卡死：

```bash
D=<repo>/<BUILD_DIR>/dl
stat -c '%s %y %n' "$D/<file>.dl"
```

- 文件持续增长：只是慢，优先等待或换源/预热，不要重复启动下载。
- 长时间不增长：只停止**当前构建**的相关进程，不要动其他项目的构建；
  然后用已校验的完整文件替换，清理残留 `<file>.dl` 和 `<file>.hash`，
  再恢复构建。
- 替换前必须确认完整文件的 SHA256 等于 Makefile 的 `PKG_HASH` / 内核
  `LINUX_KERNEL_HASH`/下载日志中的期望值。
- 已完成构建机的 `make download` 会再次快速命中已有 `dl/` 缓存；不要重复
  下载同样的包到多个目录，能复制就复制后再校验。

## 4. 避免重复的 feeds 克隆与源码同步

当前 `build.sh` 每次都会调用 `wrt_core/update.sh`：

- `stage_repo_checkout`：`clone_repo`、`clean_up`（会清理 `.config`、
  `tmp`、`logs`，并执行 `scripts/feeds clean`）、`reset_feeds_conf`；
- `stage_upstream_feeds_update`：`feeds update -a`，重新克隆/更新所有 feed；
- `stage_custom_feed_prepare` 和 `stage_feeds_install`：同步 custom feed 并安装。

因此**中断后直接重跑完整 `./build.sh` 会重复这段耗时（常见数分钟到
十几分钟，取决于网络）**。策略：

1. 只是验证配置/补丁：用 `debug`，不要反复重新编译。
2. 源码和 `.config` 未变、只是某个包编译失败或被中断：优先在现有
   `<BUILD_DIR>` 里执行最小目标续编（`make ... compile` 或
   `make -j$(nproc+1)`）；确认后需要重新产出正式产物时再走一次完整
   `./build.sh`（或按 `build.sh` 末尾逻辑收集 `bin/targets` 到
   `artifacts/<profile>/`）。
3. 上游源码、feeds、patch、`.ini`/fragments 改变：走完整 `build.sh`，
   不要手工在旧 `.config` 上拼接。
4. 同一个 `BUILD_DIR` 不能同时跑两个 `build.sh`：会互相覆盖
   `feeds/`、`.config`、`tmp/` 和 `dl/*.dl`。
5. 多个 profile 共享同一 `BUILD_DIR` 时按顺序构建；不共享目录的 profile
   也建议串行，原因见下一节。

## 5. 并行度与资源管理

- `build.sh` 默认使用：
  - `make download -j$(nproc*2)`
  - `make -j$(nproc+1)`，失败时自动回退 `make -j1 V=s`
- 本地构建机是 8 核 / 8 GiB 内存级别时应使用默认并行度并**避免同时跑
  两个完整 OpenWrt 构建**：两个构建会争抢 CPU、内存、磁盘 I/O、网络和
  共享 ccache/网络代理，实测可能让两边都长时间卡在大文件下载或编译。
- 需要与别人共用构建机时，先检查是否有其他项目的 `make`/`build.sh`：
  ```bash
  ps -eo pid,etime,pcpu,pmem,args --sort=-pcpu | head -30
  ```
  不要结束别人的构建；如果必须并行，先用 `nice -n 5` 降低优先级，并接受
  构建时间明显变长。
- 内存紧张（出现 OOM 或 `free -h` 余量很小）时，降低并行度或在串行调试
  模式使用 `make -j1 V=s` 定位具体失败包。
- 大包下载期间保持网络稳定；代理配置只在当前 shell 生效，宿主机的
  `export http_proxy=127.0.0.1:...` 不会自动传到 VM。VM 内构建要用 VM
  自己的代理环境；如果只是补一个已知大文件，优先用本地镜像 + SHA256
  校验，而不是反复让构建走慢速代理。

## 6. 构建产物与验证的省时做法

- 产物按 profile 保留在 `artifacts/<profile>/`，不会因同仓库其他机型构建
  被覆盖；只有需要该机型新版本时才重编。
- 先用镜像内的 manifest / buildinfo 做检查，不必为看包版本重新编译：
  ```bash
  grep '^Package: \|^Version: ' artifacts/<profile>/*.manifest | head
  cat artifacts/<profile>/version.buildinfo
  ```
- 检查 rootfs/镜像内文件时，优先从 `bin/targets` 或 `build_dir` 中查看，
  避免只为了确认一个文件而再跑完整镜像生成。
- 只有配置/脚本修改才会影响结果；同一源码 + 同一 `.config` 的完全重编
  不会带来新产物，优先用构建日志、manifest、已有产物确认。

## 7. 常见反模式

- 一遇到问题就 `rm -rf build_dir staging_dir dl ccache`：缓存全丢，重编
  时间大幅增加。
- 为了看配置直接跑完整构建，而不是先 `config_preview` / `debug`。
- 同一 VM/同一 `BUILD_DIR` 同时启动多个 `build.sh`，导致相互覆盖或争抢
  下载。
- 下载仍在运行时手工写同名文件或删除 `.dl`，结果两边写坏文件。
- 从不可信来源复制源码包而跳过 SHA256 校验；或把 `latest` 滚动资产写死
  成旧 SHA 后反复失败。
- 在宿主 Mac 设置代理后误以为 Lima VM 内的 `127.0.0.1` 也会命中同一代理。
- 不清点镜像已有大文件就让构建重新从海外源下载数百 MiB。
