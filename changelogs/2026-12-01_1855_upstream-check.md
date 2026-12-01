# 2026-12-01 18:55 — 上游四线检查

`MAX_COMMITS=25 ./tools/upstream-check.sh` 一次跑完的结果。

## 结果

```text
线                  结果        分类
LibWrt 25.12-nss    +1          review（无线）
AP8220 当前上游     +3          review（无线 / ipq60xx 目标）
chasey 25.12-dev-wifi7   0       none
chasey 25.12 (MT798x)    0       none
```

LibWrt 基线：`82007b7e`（`26.11.30_22.15.26_jdcloud_ipq60xx_libwrt`）
LibWrt HEAD：`7c3dc56a`

AP8220 的基线是它自己最近一次 release 的 `54a6920b`
（`26.11.30_20.05.51_aliyun_ap8220_libwrt`），所以比 LibWrt 线多 2 个提交。

## 新增提交明细

```text
2026-11-30  92a61653  [WIFI ] ipq-wifi: add BDFs for Philips LY1800 and SY Y6010
2026-11-30  82007b7e  [OTHER] qualcommax: ipq60xx: add support for Philips LY1800 and SY Y6010
2026-12-01  7c3dc56a  [WIFI ] Update ath11k firmware version and source details
```

## 线内设备基线（相对 HEAD 7c3dc56a）

```text
jdcloud_ipq60xx_libwrt (AX6600 / CS-02)  82007b7e  +1
xiaomi_ax3600_libwrt   (AX3600)          54a6920b  +3
aliyun_ap8220_libwrt   (AP8220)          54a6920b  +3
```

## 影响判断

- `92a61653`：只新增 Philips LY1800 / SY Y6010 两个 BDF，没有改已有板子的
  BDF；CS-02 用的 `ipq-wifi-jdcloud_re-cs-02` 不受影响。
- `82007b7e`：ipq60xx 目标里全是**新增**设备（`ipq60xx.mk` 加
  `philips_ly1800` / `sy_y6010`，`02_network`、`11-ath11k-caldata`、
  `platform.sh` 只加这两个 board 的 case）。CS-02 是 ipq60xx，但改动都是
  条件分支新增，不影响现有设备。AX3600 / AP8220 是 ipq807x，完全不涉及。
- `7c3dc56a`：只改 `ath11k-firmware/Makefile` 的 `PKG_SOURCE_*`（2026-11-07
  → 2026-11-25）。我们的构建由 `wrt_core/patches/ath11k_fw.mk` 覆盖成
  VIKINGYFY ddwrt 固件（2026-08-21），CS-02 用的还是
  `ath11k-firmware-qcn9074-ddwrt`，所以不受影响。

结论：**三条线都没有必须重编的改动**。下次按计划重编时会自动带上这些提交；
不需要为它们单独发版。

## 脚本修正

`aliyun_ap8220` 从 2026-11-28 起已经从 VIKINGYFY main 切到 LibWrt
25.12-nss，但 `tools/upstream-check.sh` 第 2 条线还固定比
`VIKINGYFY/immortalwrt main`，基线停在 11-12 的 `f9b0ce76`，会一直报 0。

改动：

- 第 2 条线改为跟随该 release 正文 `Upstream:` 行声明的仓库/分支/提交
  （解析失败时回退到 VIKINGYFY main + 按 release 日期取提交）。
- 第 1 条线后新增「线内设备基线」，列出 AX6600 / AX3600 / AP8220 各自最近
  一次 release 落后 LibWrt HEAD 多少，方便判断谁该重编。
- 摘要仍是四行，编号和每日 09:00 巡检的规则不变。

## 备注

- AX3600 的 `26.12.01_00.00.45` 未发布构建在 `82007b7e`，只差
  `7c3dc56a` 这一个被覆盖的固件提交，无需因此重编。
- RAX3000M / Me（chasey 25.12）与 BE12 Pro 线均与各自 release 基线一致。
