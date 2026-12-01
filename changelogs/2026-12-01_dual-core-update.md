# 2026-12-01 — xray + sing-box 双核心批量更新

## 本轮构建

```text
26.11.30_20.05.51_aliyun_ap8220_libwrt    AP8220   xray 26.11.9 + sing-box 1.15.0_alpha15
26.11.30_22.15.26_jdcloud_ipq60xx_libwrt  AX6600   xray 26.11.9 + sing-box 1.15.0_alpha15
rax3000m-20261130                         RAX 系列  sing-box 1.12.25（256M 额外带 xray）
```

AX6600 的上游是 `82007b7ec2ee`（r38371），AP8220 是 `54a6920bd4ac`（r38369）。

## 刷机验收

```text
AX6600 P1/P2   gate 通过，配置保留（69 / 72），xray + sing-box，ksmbd 正常
AP8220 P1/P2/P3 配置保留（69 / 69 / 68），xray + sing-box，ksmbd 正常
RAX3000M 256M  首次刷入 256M + xray 版本，配置保留（33）
RAX3000Me      新版 128M 镜像，配置保留（45）
```

## 遇到的问题

1. AX6600 第一次构建在 docker 包失败：拉取 `github.com/docker/cli` 时
   GitHub 连接被重置。清理 docker 包后跳过 update.sh 直接 `make -j6`，
   4 分钟完成。
2. NAS 上 `git stash pop` 反复与上游 ini 改动冲突，已把
   `BUILD_DIR=libwrt-807x` 固化进仓库，本地只剩 `build.sh -j6` 一处修改。
3. 宿主机代理 `127.0.0.1:10808` 在 VM 里通过 `192.168.5.2:10808` 可用；
   已在 VM 的 `~/.profile` 加入“代理可用才导出”的 http/https/all_proxy。

## 待办

- AX3600 双核心镜像已构建并验证（`26.12.01_00.00.45`），按决定本次不发布
- BE12 Pro 的 OpenClash 版本仍未实机验证
