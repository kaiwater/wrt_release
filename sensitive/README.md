# sensitive/ — 只在本机保存的现场信息

这个目录里的文件**全部被 `.gitignore` 排除**，只有本 README 会入库。

用途：把真实设备地址、eMMC UUID、SSID、跳板机/构建机路径等集中放在一处，
仓库里的文档、changelog、脚本模板统一用占位符。这样：

- 需要现场信息时在本机查 `sensitive/site.env`
- 提交前不会因为复制粘贴把私网地址带进公开仓库
- `tools/check-sensitive.sh` 扫的是「不属于本目录」的文件

## 占位符约定

| 占位符 | 含义 | 文档里的替代写法 |
|---|---|---|
| `192.0.2.x` | 第一段内网 | RFC 5737 文档地址 |
| `198.51.100.x` | 第二段内网（跳板/客户端网段） | RFC 5737 文档地址 |
| `02:00:00:00:00:xx` | MAC / BSSID | 本地管理地址 |
| `<eMMC-UUID-P1>` / `<eMMC-UUID-P2>` | 设备 eMMC 分区 UUID | 见 `site.env` |
| `<SSID>` | 真实无线名称 | 见 `site.env` |
| `$HOME` | 个人主目录 | 不写用户名 |
| `<local-notes>` | 本机笔记目录 | 不写目录结构 |
| `lima-build` | lima 构建 VM 名 | 不写真实实例名 |
| `/mnt/build` | 构建存储挂载点 | 不写真实 NAS 路径 |

`192.168.50.1` 和默认 WiFi key `kaiwater/wrt_release` 是**固件公开默认值**，
不算敏感信息，故意保留在 README 和构建脚本里。

## 本机文件

| 文件 | 内容 |
|---|---|
| `site.env` | 真实地址/UUID/SSID、构建机与挂载点 |
| `deny-models.txt` | 不想公开的型号/关键词（每行一个），`check-sensitive.sh` 会扫 |
| `tapchk-*.txt` | 一次性 TAP 检查输出（原始文件已脱敏后移入） |
| `targets.conf` | 实际部署在 AP 上的巡检目标表（在 `tools/ap-patrol/`，同样被忽略） |

`tools/ap-patrol/config.env` 与 `targets.conf` 是部署配置，保留在工具目录里方便
直接 scp，但已加入 `.gitignore`；仓库里只提交 `*.example`。

## 提交前检查

```sh
./tools/check-sensitive.sh          # 扫描工作树中将被提交的内容
./tools/check-sensitive.sh --staged # 只扫暂存区
```

发现命中时脚本以非 0 退出，并打印文件:行号。确属误报的（例如公网文档示例）应
加进脚本的 allowlist，而不是关掉检查。

型号黑名单（可选）：

```sh
# sensitive/deny-models.txt，每行一个，大小写不敏感
<型号或关键词>
```

`check-sensitive.sh` 会读取这个文件，命中同样以非 0 退出；文件本身被忽略，
不会因为检查而泄露型号。默认路径可用 `DENY_FILE=...` 覆盖。

## 历史

2026-10-30 与 2026-12-01 两次脱敏都只改工作树，**没有重写 git 历史**（避免影响
已有提交和 Release 引用）。旧提交里仍可能看到当时的原文；需要彻底清理要单独做
history rewrite。
