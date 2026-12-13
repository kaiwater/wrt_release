# 9008 采用 PMF-only 版本

`9008v2-mtwifi-cross-bss-auth-pmf-only.patch` 已合入 R3：

- 只有 `PMF + PortSecured` 的客户端，跨 band / BSSID 不匹配的 Authentication 才拒绝，不删除条目；
- 非 PMF 客户端保留原来的删除语义，正常双频切换不受影响；
- 失败分支设置 `status_code = MLME_UNSPECIFY_FAIL`。

这意味着 PMF 客户端跨 BSS/band 时需要 deauth 后重新 4-way，不做无缝漫游。用户已确认双频切换不是刚需，安全优先。

旧的“所有跨 BSS auth 一律不删”草案已删除；它会影响正常漫游，不再保留。

完整 SA Query / FT / MBO 语义仍留到后续版本。
