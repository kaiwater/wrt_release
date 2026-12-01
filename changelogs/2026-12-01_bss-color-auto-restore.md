# 2026-12-01 — BSS coloring：恢复自动（撤销排查期的临时关闭）

## 结论

排查 `Cannot set beacons during CCA period` 时，曾对两台 hostapd AP 做了
降级配置（一台关闭 2.4G 的 BSS coloring，一台把 5G 颜色固定为 2）。
考虑到现场 AP 密集、关闭自动颜色会加重同信道竞争，已全部恢复为默认的
自动颜色（`he_bss_color=128`），并重建 radio 让运行态立即生效。

## 盘点

```text
hostapd AP（6 台）
  AX6600-P1   默认 128（自动）
  AP8220-P1   默认 128（自动）
  AP8220-P2   默认 128（自动）
  AP8220-P3   默认 128（自动）
  AX6600-P2   曾 he_bss_color_enabled=0   → 已删除覆盖
  XR1710G     曾 he_bss_color=2（固定）    → 已删除覆盖

非 hostapd AP（5 台，mtwifi 驱动）
  RAX3000Me / RAX3000M128 / RAX3000M256 / WR30U / BE12 Pro
  驱动层没有 BSS coloring，不适用
```

结论：偏离默认的只有 **2 处**，其余 4 台 hostapd AP 一直是自动。

## 变更

```text
AX6600-P2   uci delete wireless.radio1.he_bss_color_enabled
XR1710G     uci delete wireless.radio1.he_bss_color
两台均执行 wifi down/up radio1 重建，确保运行态读取新配置
```

## 验证

```text
AX6600-P2  2.4G  6 个 BSS 全部起来，ch10 / HE20，hostapd 配置 he_bss_color=128
XR1710G    5G    ch64 / EHT160，CAC 60 秒完成，AP-ENABLED，配置 he_bss_color=128
```

## 说明

- 恢复自动颜色后，理论上仍可能再次触发颜色切换相关的 CCA 卡死；
  现有证据只证明这是可复现的故障路径，未证明被攻击。
- 如果复发，优先考虑「固定一个邻居未使用的颜色」或「检测到报错自动重建该 radio」，
  而不是整体关闭自动。
- 详细机制、上游状态与安全面分析见 `docs/bss-color-cca-stuck.md`。
