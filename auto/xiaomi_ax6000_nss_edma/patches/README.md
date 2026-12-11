# 本地 patch

两类，均由 `scripts/build.sh` 处理：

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
