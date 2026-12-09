# 2026-12-09 upstream-check 第 2 条线 404 修复

## 现象

`tools/upstream-check.sh` 的第 2 条线（AP8220，跟随最近一次 release 的
`Upstream:` 声明）连续报 404：

```text
上游: `LiBwrt/LibWrt` @ 25.12-nss
HEAD: {"message":"...
新增: {"message":"Not Found",...} 个提交
```

## 原因

release 正文里 repo 带反引号：

```text
- Upstream: `LiBwrt/LibWrt` 25.12-nss @ `4923bfe4d1a6`
```

`release_upstream()` 的 `Source:` 分支会去掉反引号、URL 前缀和 `.git`
后缀，但 `Upstream:` 分支没有，导致拼出
`repos/`LiBwrt/LibWrt`/compare/...`，GitHub 返回 404。

## 修改

- `release_upstream()` 的 `Upstream:` 分支与 `Source:` 对齐：
  - 去掉 repo 两端反引号
  - 去掉 branch 两端反引号
  - 去掉 `https://github.com/` 前缀与 `.git` 后缀
- `track()` 增加返回值校验：
  - HEAD 必须是 40 位十六进制 sha，否则报 `读取上游 HEAD 失败`
  - compare 必须是 `identical/ahead/behind/diverged` + 数字，否则报
    `compare 失败（返回内容异常）`
  - 避免把 GitHub 的错误 JSON 当成提交数打印

## 验证

重新执行 `MAX_COMMITS=25 ./tools/upstream-check.sh`：

- 第 2 条线正确解析为 `LiBwrt/LibWrt @ 25.12-nss`
- HEAD `5bf20833`，新增 54，与第 1 条线一致
- 不再出现 404 或原始 JSON
