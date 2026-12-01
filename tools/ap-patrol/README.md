# ap-patrol

Owner：`ap-patrol`。共享交接文档
`ax6600-emmc-restart-flush-hookup.md` 的 §5 / §9 / §9.1 已认领本行。

主机映射：**P1 = `192.0.2.150` = `ap1`**；
**P2 = `192.0.2.151` = `ap2`**。

AP 本地只读巡检：每 5 分钟查询全部 AP 的 `getDbm` HTTP 接口，先写 tmpfs；
每 6 小时把缓冲追加到 eMMC，日文件尾部带 `YYYYMMDD`。

## 文件

| 文件 | 用途 |
|---|---|
| `ap-patrol.sh` | 主脚本；`sample` 采样到 tmpfs，`flush` 落盘，`run` = 两者 |
| `targets.conf` | AP 列表；`ip\|section\|期望块数\|要求5G\|5G关键\|名称` |
| `config.env` | 本机配置；目前只有 `EMMC_UUID`，换宿主时改这里 |
| `README.md` | 本说明 |

## 运行

```cron
*/5 * * * * nice -n 10 /root/ap-patrol/ap-patrol.sh sample
5 */6 * * * nice -n 10 /root/ap-patrol/ap-patrol.sh flush
```

```sh
/root/ap-patrol/ap-patrol.sh sample   # 只写 /tmp/ap-patrol/buffer.tsv
/root/ap-patrol/ap-patrol.sh flush    # buffer 追加到 eMMC
/root/ap-patrol/ap-patrol.sh run      # sample + flush
```

落盘在每 6 小时的 **05 分**（00:05/06:05/12:05/18:05），错开 00:00
采样；两者仍共用 `flock`，flush 等待，sample 跳过。

## 关机 flush（共享钩子）

正常 `reboot` / `shutdown` 时，共享的 `restart-flush` K02 会调用：

```text
/etc/init.d/restart-flush stop
  → /root/restart-flush/flush-all.sh
      → /root/ap-patrol/ap-patrol.sh flush
```

`.150` / `.151` 都已启用 `K02restart-flush`。这样正常重启不会丢
`/tmp/ap-patrol/buffer.tsv`；断电、`reboot -f`、内核崩溃仍会丢，最多
6 小时，这是 tmpfs 缓冲的设计上限。

`restart-flush` 是另一个共享项目，本目录只依赖它，不修改它。
交接文档（只读）：
`<local-notes>/ax6600-emmc-restart-flush-hookup.md`。

## 当前部署

| 宿主 | sample | flush | 说明 |
|---|---|---|---|
| `.150` AX6600-P1 | `*/5`（整 5 分） | `5 */6` | 主巡检；eMMC UUID `<eMMC-UUID-P1>…` |
| `.151` AX6600-P2 | `3,8,13,…`（错开 3 分） | `15 */6` | 也有一份 active 巡检；eMMC UUID `<eMMC-UUID-P2>…` |

P2 这份是完整复制（2026-11-22 验收）：脚本/targets/README 与 P1 同哈希，
`config.env` 用 P2 自己的 UUID；sysupgrade 已显式包含 `/root/ap-patrol/`。
它是冗余/双写；如果不需要，禁用 P2 的两条 ap-patrol cron 即可，不影响 P1。
两份都只读，不会改 AP 配置。

## 落盘

```text
/mnt/emmc/ap-patrol/
├── data/ap-patrol-YYYYMMDD.tsv       # 每行一个 AP 一次采样
├── logs/ap-patrol-YYYYMMDD.log       # 每次 flush 的摘要
├── latest-data.tsv / latest.log      # 最新文件软链
├── last-summary
├── failures.log
└── history-legacy-20261121.tsv       # 旧 history 迁移备份
```

tmpfs：`/tmp/ap-patrol/buffer.tsv`。flush 失败不截断 buffer，下个 6 小时重试。

每次请求前清空 body；HTTP 非 200 时丢弃 body，避免把上一台 AP 的数据当成
这一台（2026-11-23 修复）。

## 不负责

- 不采集 mt_wifi 的 `iwpriv stat` / dat；
- 不修改、不重启任何 AP；
- 不写 dashboard 的 SQLite/UI；
- 不是升级后的一次性检查（那是
  `tools/mtwifi-airquality/post_upgrade_check.sh`）。

跨项目边界见 `tools/README.md`。

## 首次结果

2026-11-21 04:08：12 台全部 OK，`.152` 的 5G `5180 MHz` 正常出现。
