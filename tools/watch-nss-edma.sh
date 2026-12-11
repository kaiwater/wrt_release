#!/usr/bin/env bash
# Watch kuncy7/openwrt-nss-edma for the Xiaomi AX6000 light-merge build.
#
# Local use:
#   ./tools/watch-nss-edma.sh
#
# GitHub Actions use (open/update an issue):
#   OPEN_ISSUE=1 ./tools/watch-nss-edma.sh
#
# The baseline is auto/xiaomi_ax6000_nss_edma/.last_sync_commit.  It is
# updated by the build script only after a successful build (UPDATE_PIN=1).

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)

UPSTREAM_REPO=${UPSTREAM_REPO:-kuncy7/openwrt-nss-edma}
UPSTREAM_BRANCH=${UPSTREAM_BRANCH:-c3po-tag-8021q}
PIN_FILE=${PIN_FILE:-$REPO_ROOT/auto/xiaomi_ax6000_nss_edma/.last_sync_commit}
ISSUE_REPO=${ISSUE_REPO:-${GITHUB_REPOSITORY:-kaiwater/wrt_release}}
OPEN_ISSUE=${OPEN_ISSUE:-0}
MAX_COMMITS=${MAX_COMMITS:-40}

die() { echo "$*" >&2; exit 1; }

command -v gh >/dev/null 2>&1 || die "需要 gh CLI"
command -v jq >/dev/null 2>&1 || die "需要 jq"
gh auth status >/dev/null 2>&1 || die "gh 未登录，先执行 gh auth login"
[ -f "$PIN_FILE" ] || die "找不到 pin 文件: $PIN_FILE"

pin=$(tr -d '[:space:]' <"$PIN_FILE")
head=$(git ls-remote "https://github.com/$UPSTREAM_REPO.git" \
	"refs/heads/$UPSTREAM_BRANCH" 2>/dev/null | awk '{print $1}') || true
[ -n "$head" ] || die "读取上游 HEAD 失败（网络/代理？）"

title="[upstream] $UPSTREAM_REPO ($UPSTREAM_BRANCH)"

issue_json() {
	gh issue list --repo "$ISSUE_REPO" --state open --limit 100 \
		--json number,title,body 2>/dev/null || true
}

issue_number() {
	issue_json | jq -r --arg t "$title" \
		'first(.[] | select(.title == $t) | .number) // empty'
}

issue_body() {
	issue_json | jq -r --arg t "$title" \
		'first(.[] | select(.title == $t) | .body) // empty'
}

close_if_caught_up() {
	local num
	[ "$OPEN_ISSUE" = 1 ] || return 0
	num=$(issue_number)
	[ -n "$num" ] || return 0
	gh issue comment "$num" --repo "$ISSUE_REPO" \
		--body "已追平上游 \`$head\`（pin: \`$pin\`）。" >/dev/null
	gh issue close "$num" --repo "$ISSUE_REPO" >/dev/null
	echo "关闭 issue #$num（已追平）"
}

if [ "$pin" = "$head" ]; then
	echo "NSS-EDMA 上游无更新：$head"
	close_if_caught_up
	exit 0
fi

echo "NSS-EDMA 上游有更新"
echo "  repo: $UPSTREAM_REPO @ $UPSTREAM_BRANCH"
echo "  pin : $pin"
echo "  HEAD: $head"

ahead=""
commits=""
compare_json=$(gh api "repos/$UPSTREAM_REPO/compare/$pin...$head" 2>/dev/null) || compare_json=""
if [ -n "$compare_json" ]; then
	ahead=$(printf '%s' "$compare_json" | jq -r '.ahead_by')
	commits=$(printf '%s' "$compare_json" | jq -r \
		".commits[:$MAX_COMMITS][] | \"- \`\(.sha[0:8])\` \(.commit.message | split(\"\\n\")[0])\"")
else
	ahead="?"
	commits="- （compare API 失败：pin 可能不可达，按需要改为直接对比分支）"
fi

echo "  新增: ${ahead} commits"
printf '%s\n' "$commits"

[ "$OPEN_ISSUE" = 1 ] || exit 0

body=$(cat <<EOF
## 上游 NSS-EDMA 有更新

- 仓库：\`$UPSTREAM_REPO\`
- 分支：\`$UPSTREAM_BRANCH\`
- 当前 pin：\`$pin\`
- 上游 HEAD：\`$head\`
- 新增：\`$ahead\` 个提交
- Compare：https://github.com/$UPSTREAM_REPO/compare/$pin...$head

### 新增提交（最多 $MAX_COMMITS 条）

$commits

### 下一步

- [ ] 评估是否需要为 Xiaomi AX6000 重编（优先看 SECURITY / KERNEL / WIFI / DRIVER）
- [ ] \`REF=$head ./auto/xiaomi_ax6000_nss_edma/scripts/build.sh\`
- [ ] 真机刷机验证
- [ ] 验证通过后更新 \`auto/xiaomi_ax6000_nss_edma/.last_sync_commit\`
EOF
)

num=$(issue_number)
if [ -n "$num" ]; then
	current_body=$(issue_body)
	case "$current_body" in
	*"$head"*)
		echo "issue #$num 已记录 $head，跳过重复评论"
		exit 0
		;;
	esac
	gh issue comment "$num" --repo "$ISSUE_REPO" --body "$body" >/dev/null
	echo "已评论 issue #$num"
else
	gh issue create --repo "$ISSUE_REPO" --title "$title" --body "$body" >/dev/null
	echo "已创建 issue：$title"
fi
