# patrol-report

AX6600-P1 `.150` 上的巡检日报生成器。只读原始数据，生成 Markdown，
不参与采集/落盘。

## 数据源

```text
/mnt/emmc/ap-patrol/data/ap-patrol-YYYYMMDD.tsv
/mnt/emmc/sta-patrol/data/YYYY-MM-DD.tsv
/mnt/emmc/sta-patrol/lease-audit/summary-YYYY-MM-DD.tsv
```

## 输出

```text
/mnt/emmc/patrol-reports/patrol-report-YYYYMMDD.md
/mnt/emmc/patrol-reports/latest.md -> 最新日报
```

日报内容：

- ap-patrol：总样本、OK/WARN/FAIL、每台 AP 的 5G 缺失和 2.4G/5G noise 范围；
- sta-patrol：每台 AP 的 unreachable、files/keep、rc、iot/leases/seen/kicks；
- lease-audit：非 ok 数量；
- 异常样本列表（最多 20 条）。

## Cron

```cron
10 7 * * * nice -n 10 /root/patrol-report/build-daily-report.sh \
  >>/mnt/emmc/patrol-reports/cron.log 2>&1
```

默认生成**昨天**的日报。此时 ap-patrol（06:05）和 sta-patrol（06:17）
当天的落盘已经完成。

## 手动生成

```sh
/root/patrol-report/build-daily-report.sh 2026-11-29
/root/patrol-report/build-daily-report.sh 20261129
```

## 持久化

- 脚本：`/root/patrol-report/`，在 sysupgrade 保留范围；
- 日报：`/mnt/emmc/patrol-reports/`，eMMC 独立数据分区；
- cron：`/etc/crontabs/root`；
- `/mnt/emmc` 由 `/etc/rc.local` 按 UUID 挂载。

日报是纯 Markdown；后续会话直接读 `latest.md` 或按日期读对应文件。
