#!/usr/bin/env bash
# 将 mod fork 分支干净地追平上游（GitHub "Sync fork -> Update branch"）。
#
# 用法:
#   ./tools/update-branch.sh
#
# 只在 fork 落后上游时调用 GitHub merge-upstream；上游领先且可无冲突合并时
# 自动更新，遇到冲突/失败立即停止，不做 force、不改本地工作树。

set -uo pipefail

export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}

GH=${GH:-gh}
FORK_REPO=${FORK_REPO:-kaiwater/immortalwrt-mt798x-rebase}
FORK_BRANCH=${FORK_BRANCH:-25.12-accept-v1.2-rc1}
UPSTREAM_REPO=${UPSTREAM_REPO:-chasey-dev/immortalwrt-mt798x-rebase}
UPSTREAM_BRANCH=${UPSTREAM_BRANCH:-25.12}

die() { echo "$*" >&2; exit 1; }

command -v "$GH" >/dev/null 2>&1 || die "需要 gh CLI"
"$GH" auth status >/dev/null 2>&1 || die "gh 未登录，先执行 gh auth login"

UPSTREAM_OWNER=${UPSTREAM_REPO%%/*}
cmp=$("$GH" api "repos/$FORK_REPO/compare/${UPSTREAM_OWNER}:${UPSTREAM_BRANCH}...${FORK_BRANCH}" \
	--jq '[.status, (.ahead_by|tostring), (.behind_by|tostring), .merge_base_commit.sha] | @tsv' 2>/dev/null) ||
	die "读取 fork/上游 compare 失败（$FORK_REPO $FORK_BRANCH ← $UPSTREAM_REPO $UPSTREAM_BRANCH）"

IFS=$'\t' read -r status ahead behind merge_base <<<"$cmp"
[ -n "${behind:-}" ] && printf '%s' "$behind" | grep -Eq '^[0-9]+$' ||
	die "compare 返回异常: ${cmp:-空}"

if [ "$behind" = "0" ]; then
	echo "已是最新：$FORK_REPO@$FORK_BRANCH 已包含 $UPSTREAM_REPO@$UPSTREAM_BRANCH（fork 自身领先 $ahead 个提交）"
	exit 0
fi

echo "上游领先：$UPSTREAM_REPO@$UPSTREAM_BRANCH 相对 fork 已有 $behind 个新提交，尝试无冲突同步..."

set +e
out=$("$GH" api --method POST "repos/$FORK_REPO/merge-upstream" \
	-f branch="$FORK_BRANCH" 2>&1)
rc=$?
set -e

if [ "$rc" -ne 0 ]; then
	echo "同步停止：存在冲突或 GitHub 拒绝更新（未强制改动分支）" >&2
	printf '%s\n' "$out" >&2
	exit 1
fi

echo "已更新：$FORK_REPO@$FORK_BRANCH"
printf '%s\n' "$out"
