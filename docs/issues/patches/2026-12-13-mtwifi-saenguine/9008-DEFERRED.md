# 9008 草案已暂缓，不要合入本轮镜像

`9008-mtwifi-cross-bss-auth-no-delete.patch` 只是“不要删除”的草案，未通过漫游回归评估。

问题：

- 跨 band / BSSID 的 Authentication 帧在正常双频切换、跨 BSSID roaming、FT/MBO 中也会出现；
- 当前草案在这些情况下直接 `goto auth_failure`，可能让合法客户端无法重新关联；
- 正确修复需要 SA Query 和“正常漫游 vs 异常 auth”的状态区分。

保留此文件仅用于下一轮设计参考，不进入 `patches-7673` 构建。
