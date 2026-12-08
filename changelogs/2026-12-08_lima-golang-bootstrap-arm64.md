# 2026-12-08 Lima arm64 构建：根除 go-bootstrap 架构拦截

## 背景

在 Lima（aarch64）上构建 BE12 Pro 等需要 `golang [host]` 的配置时，
会在 `Host/Compile` 阶段失败：

```text
Makefile:380: *** go-bootstrap cannot be installed on linux/arm64. Stop.
```

此前把它当成“主机架构限制”，BE12 改走 GHA（x86_64）。实际不是能力问题。

## 根因

`update_golang()` 每次构建都会从 `sbwml/packages_lang_golang`（分支
`27.x`）重新 clone 一份 `feeds/packages/lang/golang`。该 Makefile 已经
提供 aarch64 所需的全部内容：

```make
ifeq ($(HOST_ARCH),aarch64)
	PKG_ARCH:=arm64
	BOOTSTRAP_HASH:=124ea6033a8bf98aa9fbab53e58d134905262d45a022af3a90b73320f3c3afd5
endif
BOOTSTRAP_SOURCE:=go1.24.6.linux-$(PKG_ARCH).tar.gz
```

`124ea6…` 与官方 `go1.24.6.linux-arm64.tar.gz` 的 sha256 一致，压缩包
可用；但 `BOOTSTRAP_GO_VALID_OS_ARCH` 白名单只有
`linux_386 / linux_amd64 / linux_arm`，漏了 `linux_arm64`。于是
`GoCompiler/Bootstrap/CheckHost` 在下载之前就用 `$(error)` 终止。

同一台 Lima 上 `libwrt`、`libwrt-807x` 能编，是因为它们的 `.config` 有
`CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="/opt/go-bootstrap"`
（`/opt/go-bootstrap` → `/mnt/qnap/toolchains/go-bootstrap`，go1.24.13
arm64），跳过下载和该白名单；`mt798x-wifi7`（BE12）这一项是空的。

## 改动

- `wrt_core/modules/feed_source_fixes.sh`
  - 新增 `fix_golang_bootstrap_arch()`：在确认是“预编译 bootstrap”
    变体（`BOOTSTRAP_SOURCE:=go*.linux-$(PKG_ARCH)`）后，向 feed 的
    Makefile 末尾追加 `BOOTSTRAP_GO_VALID_OS_ARCH += linux_arm64`。
  - 幂等（带 marker），只补架构名，不锁 bootstrap 版本；x86_64 不受影响。
  - 不套用到 `golang-bootstrap`（go1.4 源码版），那套本来就不支持 arm64。
- `wrt_core/update.sh`
  - 在 `update_golang` 之后调用该修正（feed 是刚 clone 的）。
- `build.sh`
  - `apply_config` 末尾：主机为 `aarch64/arm64` 且
    `/opt/go-bootstrap/bin/go` 可执行时，写入
    `CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="/opt/go-bootstrap"`，
    省掉约 70MB 下载并绕过白名单。
  - 版本不写死：`/opt/go-bootstrap` 保持跑通过的 1.24.13；上游更新
    bootstrap 基线时再同步。x86_64（含 GHA）不进入该分支。

## 验证

- `bash -n build.sh wrt_core/update.sh wrt_core/modules/feed_source_fixes.sh`
- 用 feed 中真实的 `golang/Makefile` 做幂等测试：连续执行两次，只追加
  一次，末尾为 `BOOTSTRAP_GO_VALID_OS_ARCH += linux_arm64`
- 用最小 GNU make 复现验证：追加后 `GO_HOST_OS_ARCH=linux_arm64` 不再
  触发 `CheckHost` 报错，`linux_amd64` 行为不变

## 本地完整构建验证（2026-12-09）

在 Lima 上跑通 `./build.sh tenda_be12_pro_immwrt`，不再走 GHA：

```text
时间        00:06:03 -> 00:32（约 26 分钟，ccache 命中）
源码        r38781-93d076dd35（chasey 25.12-dev-wifi7）
产物        artifacts/tenda_be12_pro_immwrt/
            squashfs-sysupgrade.bin 49,858,839 B
manifest    435 个包
```

与 12-07 GHA artifact（`dca9468`，435 包）逐包名对比：**包集合完全一致**，
差异只有预期内的版本推进（`base-files`/kmod 的源码 revision、
`dnsmasq-full 2.93-r2 -> r4`、`eip197-mini-firmware` 等）。

- SmartDNS 三包为 0，`CONFIG_PACKAGE_smartdns` 与 PassWall
  `INCLUDE_SmartDNS` 都是 `not set`
- `sing-box 1.15.0_alpha17-r1`、`luci-app-passwall 26.12.1-r1`、
  `chinadns-ng 2025.08.09-r1` 均在
- 构建结束后 Lima：load `0.00`、可用内存 `7.1G`、QNAP `261G` 空闲，
  `nice 10 + -j6` 未对共享主机造成压力

## 说明

- 本地 arm64 与 GHA 仍是同一套 Go 源码（1.27.4），bootstrap 版本允许
  不同（Lima 1.24.13 / GHA 1.24.6），不影响目标产物。
- GHA 继续作为备份通道，不再是 BE12 本地构建的前提。
- GHA workflow artifact 里的 `*-bl2.bin` 来自缓存的 staging，不是 release
  资产（26.12.02 release 只有 sysupgrade/manifest/sha256/version）。
