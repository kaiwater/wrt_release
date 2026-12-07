# 2026-12-07 board.json 0 字节复发与根治

## 现象

P3（AP8220 2G）在 22:12 左右再次出现 `/etc/board.json` 为 0 字节：

- `wifi status` 无 radio up，SSID 0 个
- `netifd` 报 `json(readfile("/etc/board.json")).wlan` 读取失败
- 接口数从 26 降到 13

## 根因

`/lib/preinit/82_config_generate` 的判断条件是：

```sh
[ -f /etc/board.json ] || { ... board_detect /tmp/board.json; mv /tmp/board.json /etc/board.json ... }
```

两个问题叠加：

1. `-f` 只看文件是否存在。0 字节文件也算“存在”，于是后续启动都不会再重建，
   0 字节状态会一直保留。
2. 生成时先写 `/tmp/board.json`，再跨文件系统 `mv` 到 `/etc/board.json`。
   断电正好落在复制过程中时，目标文件会留下 0 字节。

2026-12-06 曾在设备上手改过，但随后 P3 刷入 `20261206` 镜像，
`/lib/preinit/82_config_generate` 被镜像覆盖，修复丢失，因此复发。

## 修复

设备侧与构建侧统一改为：

```sh
[ -s /etc/board.json ] || {
    ...
    /bin/board_detect /etc/board.json
    /bin/config_generate > /dev/null; sync
}
```

- `-s`：0 字节会触发重建
- `board_detect /etc/board.json`：board_detect 自己在同文件系统内用
  `/etc/.board.json.tmp` + `mv`，避免跨文件系统复制
- `sync`：生成后落盘

## 设备处置

- P3：重新生成后 `board.json` 614 B，`wifi reload` 恢复 2 个 radio、
  13 个 SSID、26 个接口
- 其余 LibWrt 设备（P1、P2、AX3600、AX6600 ×2）均已就地打上同一补丁，
  当前 `board.json` 均非 0 字节

## 构建侧

- 新增外挂补丁 `wrt_core/patches/base-files-board-json-empty.patch`
  - 目标：`package/base-files/files/lib/preinit/82_config_generate`
  - 用 `[ -s /etc/board.json ]` 替代 `[ -f ... ]`
  - 改为 `board_detect /etc/board.json`（同文件系统临时文件）
  - `config_generate` 后加 `sync`
- `wrt_core/modules/target_fixes.sh`
  - `fix_config_generate_board_json()` 用 `patch -p1` 应用上述补丁
  - 已应用时跳过，适配同一 build 目录连续构建多个 profile
- `wrt_core/update.sh`
  - 在 `update_dnsmasq_conf` 之后调用

补丁已在临时目录对原始文件做过 `patch -p1` 正向验证，结果与预期文件一致。

## 后续

- 今天已构建的 nosmartdns 镜像早于本修复，需要重编后才能让新刷机自带该修复。
- 设备侧补丁会随后续刷机被覆盖，因此构建侧修复是必需的。
