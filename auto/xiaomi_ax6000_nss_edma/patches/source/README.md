# 源码树补丁

把补丁命名为 `NNNN-name.patch` 放在这里，`scripts/build.sh` 会在 clone
上游之后按文件名顺序执行：

```sh
git -C "$SRC_DIR" apply --check "$patch"
git -C "$SRC_DIR" apply "$patch"
```

补丁路径以源码树根为基准（`git diff` 默认格式）。不适用时构建直接失败。
不要在这里放需要放进包 `patches/` 目录的补丁（例如 ca-certificates），
那些放在 `../ca-certificates/` 并在 `build.sh` 里单独安装。

当前：

- `0001-ax6000-merge-ubi-kernel-into-rootfs.patch`
  - 按真机 DTB 把 `ubi_kernel + rootfs` 合并成单 `rootfs@0xa80000/0x7580000`
  - 运行时真机的 `mtd18` 和 `/proc/device-tree` 均为单 `rootfs`
- `0002-ax6000-merged-rootfs-platform-sh.patch`
  - `platform.sh` 里 AX6000 的 `CI_KERN_UBIPART` 改成 `rootfs`
  - `xiaomi_initramfs_prepare()` 允许没有 `ubi_kernel` 分区（合并布局）
  - 这样新镜像自己的 tar `.bin` sysupgrade 才能在合并布局上工作
- `0003-dropbear-2026.95-cve-2026-146431.patch`
  - Dropbear 2026.94-r4 → 2026.95-r1（CVE-2026-146431 ECDSA 时序侧信道）
  - 采用上游 OpenWrt `d8db73cb91` 的 2026.95 更新：删除已合入的
    001/002/003 补丁，更新 100/130/160 补丁，PKG_HASH 同步
