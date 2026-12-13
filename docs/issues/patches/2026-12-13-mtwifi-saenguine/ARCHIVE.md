# R2/R3 本地安全补丁系列归档

状态：**已归档，不再部署**。四台设备已切到 chasey 上游 042–056 基线，
本目录与 fork 分支仅作为审计/对照记录保留。

## 线上记录

- fork 分支：`kaiwater/immortalwrt-mt798x-rebase` `25.12-R2` @ `0ee21a342019`
- annotated tag：`r2-r3-v5-archive` → `0ee21a34`
- v3 审计 tag：`r3-v3-audited-20261213` → `eafa14ee`
- v5 镜像构建源码：`rax-src` `3304ab5cca`

## 完整性

`25.12-R2` 里的全部 900x patch blob 与 v5 构建提交 `3304ab5cca` 中的
对应文件逐字节一致：

```text
9001 ... 9014, 9008v2, 9009v2, 9016-9021   ALL MATCH
```

唯一不在归档内的是本地 `042-add-temperature-proc.patch`（非安全问题，
新基线已重编号为 `8001-add-temperature-proc.patch`）。

## 整体 diff

- `r2-r3-overall-v3.patch`：v3 状态（GPT 审计版）
- `r2-r3-overall-v4.patch`：v5 之前的中间状态
- `r2-r3-overall-v5.patch`：最终 v5 状态
  `sha256 d1e60e23740aeab6faa1f8d7ba02a7d7c04bae69305d5a360e52a27a25dc73eb`

v5 镜像没有刷入任何设备，仅做过 `.148` 编译与静态审计。

归档核验完成后，Lima 里的实验 build 目录已删除：
`/tmp/mtwifi-r2`、`/tmp/mtwifi-check`、`/tmp/mtwifi-fork-test`、
`/tmp/mtwifi-regen2`、`/tmp/mtwifi-test2`、`/tmp/r2patches`。
