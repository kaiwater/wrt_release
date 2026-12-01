# Git 历史脱敏（一次性操作手册）

> 用途：已经 push 出去的现场信息（私网地址、主机名、产品名、型号词等）需要从
> **历史提交**里抹掉时使用。普通新提交用 `tools/check-sensitive.sh` 拦截即可，
> 不需要重写历史。
>
> 本文只写流程，不写具体替换值。真实替换表放 `sensitive/rewrite-map.txt`
> （已被 `.gitignore` 排除）。

## 0. 先判断值不值得

重写历史会改变**所有**相关提交的 SHA，连带影响：

```text
- 所有提交链接、书签、文档里引用的短 SHA 失效
- 所有 tag 指向新对象；GitHub Release 依赖 tag 名，通常能保留，但要验证
- 所有本地克隆、VM 里的克隆都要重新 clone
- 与上游共享的历史分叉，之后不能再直接 merge 上游
- commit 的 GPG 签名丢失（GitHub 的 Verified 标记消失）
- 旧提交在 GitHub 上仍可按 SHA 访问一段时间，直到 GC 或官方清理
```

如果暴露的只是低风险信息、且没有凭据，可以只清理当前树，不重写历史。

## 1. 冻结和备份

```sh
# 1) 所有人停止 push；记录当前远端 SHA
git ls-remote origin main

# 2) 完整镜像备份（放到仓库外，至少保留到确认无误）
git clone --mirror https://github.com/<owner>/<repo>.git /path/to/backup-$(date +%Y%m%d).git

# 3) 确认工作树干净，或有单独的提交/stash
git status
```

## 2. 准备替换表

`git filter-repo --replace-text` 的格式：

```text
旧文本==>新文本
regex:正则==>替换
```

示例（**不要**把真实值提交进仓库；真实表在 `sensitive/rewrite-map.txt`）：

```text
<LAN>/24==>192.0.2.0/24
regex:<LAN-prefix>\.(\d{1,3})==>192.0.2.\1
<build-host>==>lima-build
<build-mnt>==>/mnt/build
/Users/<user>==>$HOME
regex:(?i)<nas-vendor>==>NAS
regex:(?i)<model-token>==>switch
```

顺序有讲究：先替换更长的字符串（`<build-host>`、`<build-mnt>`），再用
`regex:(?i)<nas-vendor>` 收尾，避免变成 `NAS-test`、`/mnt/NAS`。

## 3. 在干净副本上重写

```sh
# 只带 main + tags 的干净源，避免把 upstream/其他 remote 一起改写
git init --bare /tmp/src.git
git push /tmp/src.git main --tags
git clone --mirror /tmp/src.git /tmp/rewrite.git
cd /tmp/rewrite.git
git filter-repo --replace-text /path/to/rewrite-map.txt --force
```

> `filter-repo` 会移除 `origin`，这是正常的。

## 4. 验证（必须全过）

```sh
# 所有提交、所有文件里都不再命中
git rev-list --all | while read c; do
  git grep -I -n -E '<旧值的正则>' "$c" -- .
done

# tag / 分支数量与重写前一致
git for-each-ref refs/tags | wc -l
git for-each-ref refs/heads | wc -l
```

再抽查几篇代表性文档，确认替换后的语义仍然可读。

## 5. 推送

```sh
git remote add origin https://github.com/<owner>/<repo>.git
git push --force origin main
git push --force origin 'refs/tags/*:refs/tags/*'

# 如果还有别的分支（例如 dev），确认它不含敏感内容后决定是否一起推
```

推送后：

```text
- 打开 2–3 个 Release，确认 tag 仍能对应、正文/资产正常
- 用旧 SHA 打开一个提交，确认已不可达（或稍后消失）
- 通知所有克隆方重新 clone
```

## 6. 收尾

```text
1. Release 正文里的旧值用 gh release edit 单独更新（不在 git 历史里）
2. GitHub 仍可能按旧 SHA 提供对象；要立即清除需要联系 GitHub Support
3. fork 和第三方缓存不受控制；有 fork 时先评估
4. 在本仓库记一篇 changelog（不写具体值），说明重写日期与范围
```

## 7. 子项目

`immortalwrt-mt798x-build` 是独立仓库，流程相同，替换表可以复用
（去掉只属于主仓库的规则）。它只有一个 `main` 和少数 tag，影响面更小。

## 8. 重写之后

```text
- 本地和 VM 里的旧克隆全部作废，重新 clone
- 文档里引用旧短 SHA 的地方会失效；能改的改成“重写前 SHA”或删掉
- 新提交继续由 pre-commit 的 check-sensitive.sh 拦截
```
