# 2026-12-01 19:00 — 提交前脱敏 + 敏感信息独立忽略

## 背景

仓库是公开的，工作树里积压的 changelog / 文档 / 巡检脚本包含现场信息
（私网地址、客户端 MAC/BSSID、eMMC UUID、真实 SSID、本机路径与用户名）。
本次在提交前统一脱敏，并把只应留在本机的东西集中到 `sensitive/` 排除。

沿用的规则来自 `2026-10-30_2044_changelog-redaction.md`，这次扩展到整个仓库，
并加了自动检查。

## 脱敏替换

| 类型 | 替换为 |
|---|---|
| 第一段内网地址 | RFC 5737 文档地址 `192.0.2.0/24` |
| 第二段内网地址（跳板/客户端） | `198.51.100.0/24` |
| 客户端 MAC / BSSID | `02:00:00:00:00:xx`（本地管理地址） |
| 设备 eMMC 分区 UUID | `<eMMC-UUID-P1>` / `<eMMC-UUID-P2>` |
| 真实无线 SSID | `<SSID>` |
| 本机主目录 / 用户名 | `$HOME`、`ops@` |
| 本机笔记路径 | `<local-notes>/...` |
| 设备 mDNS 主机名 | `ap1.local` / `ap2.local` |
| lima 实例名 / NAS 挂载点 / 本地片段名 | `lima-build`、`/mnt/build`、`local_extra` |
| 子网通配写法 | 同样换成文档网段 |

保留的公开默认值：

```text
192.168.50.1            固件默认 LAN
kaiwater/wrt_release    固件默认 WiFi key（release notes 本来就公开）
```

## 新增的忽略结构

`.gitignore` 新增一段，只排除本机内容：

```text
.DS_Store
sensitive/*
!sensitive/README.md
tapchk-*.txt
relbase/
tools/ap-patrol/targets.conf
tools/ap-patrol/config.env
*.local.env
*.local.conf
```

- `sensitive/`：只提交 README（占位符约定 + 用法），`site.env` 保存真实
  地址/UUID/SSID，不入库
- `tools/ap-patrol/targets.conf`、`config.env`：部署配置留在本机，
  仓库只放 `targets.conf.example` / `config.env.example`
- `tapchk-*.txt` 已从仓库根目录移到 `sensitive/tapchk/`
- `relbase/` 作为构建产物快照不入库

## 脚本调整

- `ap-patrol.sh`、`build-daily-report.sh`：不再内置真实 eMMC UUID，
  `EMMC_UUID` 空值时明确记录/报错，由 `config.env` 提供
- `tools/check-sensitive.sh`：新增，扫描将被提交的内容，命中即非 0 退出
- `.githooks/pre-commit`：新增并已在本仓库启用
  （`git config core.hooksPath .githooks`），提交前自动跑上面的检查

## 验证

```text
./tools/check-sensitive.sh        → 干净（worktree）
git status --short                → 无 .DS_Store / tapchk / relbase / 真实配置
```

## 型号关键词

- 工作树里唯一的型号命中出现在 haproxy 那篇 changelog 的升级检查列表里，
  已改成「交换机监控插件」，不再带型号
- 新增 `sensitive/deny-models.txt`（不入库），`check-sensitive.sh` 会按它
  拦截型号/关键词；当前已登记要隐藏的型号，以后再加直接多写一行

## 已发布 Release 的复查

对 `wrt_release`、`immortalwrt-mt798x-build`、`immortalwrt-mt798x-25.12`
共 37 个 release 的正文和资产名做了同样的扫描：

- 命中：2 个 2026-11-12 的 release 正文里有第一段内网地址
- 未命中：MAC/BSSID、UUID、SSID、本机路径、邮箱、私钥、目标型号词
- 型号词（AX6600、AP8220、AX3600、RAX3000M/Me、WR30U、AX6000、BE12 等）
  出现在 release 标题/标签/资产名里，属于固件产品标识；如需隐藏要改
  tag/资产，不只是改正文

> 正文可以用 `gh release edit <tag> --notes-file ...` 直接改；资产名改不了，
> 只能重传。历史版本（tag 指向的源码）不受影响。

## 注意

- 只改工作树，没有重写 git 历史；旧提交和已有 Release 里仍是脱敏前的文本。
  2026-12-02 已按「不要历史」方案重建公开仓库（单提交），旧历史只保留在
  私有归档 `kaiwater/wrt_release-prehist-20261202`。
  需要彻底清理要单独做 history rewrite。
- 改动覆盖 22 个文本文件；另有 2 个巡检脚本去掉内置真实 UUID，
  真实部署配置改为忽略、只提交 `*.example`。
- 文档里的 `.150` / `.151` 这类角色简写保留，它们对应设备标签，不含网段。
