# 本地 patch

四类，均由 `scripts/build.sh` 处理：

## `luci/*.patch`

打在 LuCI feed（`$SRC_DIR/feeds/luci`），`feeds update/install` 之后执行：

```sh
git -C "$SRC_DIR/feeds/luci" apply --check patches/luci/NNNN-name.patch
git -C "$SRC_DIR/feeds/luci" apply       patches/luci/NNNN-name.patch
```

重复构建时若反向 `--check` 通过，视为已应用并跳过。当前：

- `luci-mod-network-wireless-uptime.patch`
  - 无线页关联站点加“Uptime / 已运行时长”列（`bss.connected_time`）
  - 表头加 `Uptime`，Disconnect 表头计数 `< 6` → `< 7`
  - 与本地 LibWrt 构建 `wrt_core/patches/luci-mod-network-wireless-uptime.patch` 相同
- `luci-base-header-uptime-version.patch`
  - LuCI `header.ut` 的 `luci.js?v=` 追加 `-uptime1`，确保缓存版本随补丁变化
  - 与本地 LibWrt 构建 `wrt_core/patches/luci-base-header-uptime-version.patch` 相同

## `custom-feed/*.patch`

打在 `$SRC_DIR/custom_feed`（每次构建由 `prepare_custom_feed` 重建）：

```sh
patch --batch --fuzz=0 -p1 --dry-run -d "$SRC_DIR/custom_feed" < patches/custom-feed/NNNN-name.patch
patch --batch --fuzz=0 -p1 -d "$SRC_DIR/custom_feed" < patches/custom-feed/NNNN-name.patch
```

当前：

- `luci-theme-argon-head-uptime-version.patch`
  - custom_feed 的 `luci-theme-argon` 在 `head.ut` 的 `luci.js?v=` 追加 `-uptime1`
  - 与 LibWrt 的 Argon `header.ut` 缓存版本补丁效果一致

## `source/*.patch`

直接打在上游源码树根目录，按文件名排序执行：

```sh
git -C "$SRC_DIR" apply --check patches/source/NNNN-name.patch
git -C "$SRC_DIR" apply       patches/source/NNNN-name.patch
```

适合改 `target/linux/...`、`package/.../files/...` 这类上游文件。补丁不适用时
构建会直接失败，不会跳过。

## 包级补丁

有些包（例如 `ca-certificates`）的源码在构建时才解压，补丁要放进包的
`patches/` 目录，而不是源码树根。当前只有：

- `ca-certificates/1000-blacklist-certs.patch`
  - 来源：`wrt_core/patches/ca-certificates-blacklist-certs.patch`
  - 作用：把 Debian 已 distrust 的根证书加入 `mozilla/blacklist.txt`
  - 仅当上游 `ca-certificates` 仍是 Debian 源码布局时安装；否则跳过并告警。

新增包级补丁时，在 `scripts/build.sh` 的 `apply_local_patches()` 里加一段
定位包目录并 `cp` 到其 `patches/` 的逻辑。
