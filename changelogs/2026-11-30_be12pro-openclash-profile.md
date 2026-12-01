# 2026-11-30 — BE12 Pro 增加 OpenClash 完整版 profile

## 背景

BE12 Pro 之前只有一个 profile（`tenda_be12_pro_immwrt`，PassWall + sing-box）。
需要一个 OpenClash 完整版，且以后每次构建两个版本都出。

## 新增

```text
wrt_core/compilecfg/tenda_be12_pro_openclash.ini
wrt_core/deconfig/tenda_be12_pro_openclash.config
wrt_core/deconfig/fragments/openclash.config
wrt_core/modules/openclash.sh
```

配置要点：

```text
源            chasey-dev 25.12-dev-wifi7，BUILD_DIR=mt798x-wifi7
BASE_CONFIG   与 immwrt profile 相同（mt7987-mt7992-be7200，低内存 512M）
fragments     openclash,light_apps,tenda_be12_pro_minimal
代理          luci-app-openclash + dnsmasq-full，不安装 PassWall
```

## meta core 注入

`update_openclash_core()` 在 feeds install 之后运行：

```text
下载 https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz
缓存到 dl/openclash-core-meta-arm64.tar.gz
解压出 clash → luci-app-openclash/root/etc/openclash/core/clash_meta
如果存在 passwall 的 gfwlist，复制到 /etc/openclash/gfwlist
```

下载失败只告警，保留 OpenClash 运行期自行下载 core 的能力。

## 构建

两个 profile 共用 `mt798x-wifi7` 构建目录，需要按顺序构建；
`artifacts/<profile>/` 会分别保留产物，不会互相覆盖。

```text
tenda_be12_pro_immwrt       PassWall + sing-box（原有）
tenda_be12_pro_openclash    OpenClash 完整版（新增）
```

## 构建结果（2026-11-30）

```text
26.11.30_10.38.29_tenda_be12_pro_immwrt      48M   luci-app-passwall 26.11.23
26.11.30_11.37.01_tenda_be12_pro_openclash   49M   luci-app-openclash 0.48.002
```

OpenClash 第一次构建失败：OpenClash 依赖 ruby，`RUBY_ENABLE_YJIT=y` 会拉
`rust/host`，而这棵树里 rust host 编译不过。已在 openclash fragment 中关闭：

```text
# CONFIG_RUBY_ENABLE_YJIT is not set
```

镜像内验证（未刷机）：

```text
openclash 版：/etc/openclash/core/clash_meta 存在（13 MB），passwall 文件 0 个
immwrt 版：passwall 存在，无 openclash
```

两个 release 已发布，BE12 Pro 设备保持现有系统未动。
