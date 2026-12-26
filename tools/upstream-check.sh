#!/usr/bin/env bash
# 按设备实际 runtime 快照对比各上游的新增提交。
#
# 用法:
#   ./tools/upstream-check.sh            # 只输出摘要和每条线的新提交
#   MAX_COMMITS=60 ./tools/upstream-check.sh
#
# 依赖: gh（已登录）
#
# 数据源: tools/runtime-commits.txt（由 tools/runtime-commits.sh 采集，本地忽略）
#   - 每个非 ignore、且 devices 非空的 repo/branch/commit 组合生成一条线；
#   - 基线即该组合记录的 runtime commit；
#   - 没有设备指向的仓库/分支不会出现；文件不存在时直接报错，不回退固定线名。

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
GH=${GH:-gh}
MAX_COMMITS=${MAX_COMMITS:-30}
SNAPSHOT_FILE=${SNAPSHOT_FILE:-$SCRIPT_DIR/runtime-commits.txt}

die() { echo "$*" >&2; exit 1; }

command -v "$GH" >/dev/null 2>&1 || die "需要 gh CLI"
"$GH" auth status >/dev/null 2>&1 || die "gh 未登录，先执行 gh auth login"

classify() {
	local s
	s=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
	case "$s" in
		*openssl* | *ca-certificates* | *firewall* | *cve* | *security* | *hostapd*)
			echo "SECURITY" ;;
		*ath11k* | *ath12k* | *mt76* | *mtwifi* | *mac80211* | *wifi* | *dfs* | *mlo*)
			echo "WIFI" ;;
		*"kernel:"* | *"bump 6."*)
			echo "KERNEL" ;;
		*nss* | *ppe* | *dsa* | *ethernet* | *"phy"*)
			echo "DRIVER" ;;
		*)
			echo "OTHER" ;;
	esac
}

TRACK_N=0
declare -a SUM_NAME SUM_DELTA SUM_NOTE

track() { # name repo branch base note
	local name=$1 repo=$2 branch=$3 base=$4 note=$5
	local head ahead status
	TRACK_N=$((TRACK_N + 1))

	echo
	echo "=== ${TRACK_N}) ${name}"
	echo "  上游: ${repo} @ ${branch}"

	if [ -z "$base" ]; then
		echo "  基线: 未找到（跳过）"
		SUM_NAME+=("$name"); SUM_DELTA+=("?"); SUM_NOTE+=("baseline-missing")
		return
	fi

	echo "  基线: ${base:0:12}  (${note})"
	head=$("$GH" api "repos/$repo/commits/$branch" --jq '.sha' 2>/dev/null)
	if ! printf '%s' "$head" | grep -Eq '^[0-9a-f]{40}$'; then
		echo "  读取上游 HEAD 失败（repo/branch 解析异常）"
		SUM_NAME+=("$name"); SUM_DELTA+=("?"); SUM_NOTE+=("head-error")
		return
	fi
	echo "  HEAD: ${head:0:12}"

	local cmp
	cmp=$("$GH" api "repos/$repo/compare/${base}...${branch}" --jq '[.status, (.ahead_by|tostring)] | @tsv' 2>/dev/null)
	if [ -z "$cmp" ]; then
		echo "  compare 失败（基线可能不可达）"
		SUM_NAME+=("$name"); SUM_DELTA+=("?"); SUM_NOTE+=("compare-error")
		return
	fi

	status=$(printf '%s' "$cmp" | cut -f1)
	ahead=$(printf '%s' "$cmp" | cut -f2)
	if ! printf '%s' "$status" | grep -Eq '^(identical|ahead|behind|diverged)$' ||
		! printf '%s' "$ahead" | grep -Eq '^[0-9]+$'; then
		echo "  compare 失败（返回内容异常）"
		SUM_NAME+=("$name"); SUM_DELTA+=("?"); SUM_NOTE+=("compare-error")
		return
	fi

	if [ "${ahead:-0}" = "0" ]; then
		echo "  新增: 0（${status}）"
		SUM_NAME+=("$name"); SUM_DELTA+=("0"); SUM_NOTE+=("none")
		return
	fi

	echo "  新增: ${ahead} 个提交（${status}）"
	local list
	list=$("$GH" api "repos/$repo/compare/${base}...${branch}" \
		--jq '.commits[] | "\(.commit.committer.date[0:10])\t\(.sha[0:8])\t\(.commit.message|split("\n")[0])"' 2>/dev/null)
	local i=0 sec=0 ker=0 wifi=0
	while IFS=$'\t' read -r date sha subj; do
		[ -n "${subj:-}" ] || continue
		i=$((i + 1))
		[ "$i" -gt "$MAX_COMMITS" ] && { echo "  ...（其余 $((ahead - MAX_COMMITS)) 条省略）"; break; }
		local cat
		cat=$(classify "$subj")
		case "$cat" in SECURITY) sec=$((sec + 1)) ;; KERNEL) ker=$((ker + 1)) ;; WIFI) wifi=$((wifi + 1)) ;; esac
		printf '    %s  %s  [%-8s] %s\n' "$date" "$sha" "$cat" "$subj"
	done <<<"$list"

	local note_rec="optional"
	if [ $((sec + ker + wifi)) -gt 0 ]; then note_rec="review"; fi
	SUM_NAME+=("$name"); SUM_DELTA+=("+$ahead"); SUM_NOTE+=("$note_rec")
}

snapshot_tracks() {
	local rows r b c models devs
	# 严格按实际生效（非 ignore、设备非空）的 repo/branch/commit 分组。
	rows=$(awk -F'\t' '
		$0 ~ /^#/ || NF < 5 { next }
		$2 == "" || $3 == "" || $4 == "" || $5 == "" { next }
		{
			ignored = 0
			for (i = 6; i <= NF; i++) if (tolower($i) == "ignore") ignored = 1
			if (ignored) next
			key = $2 FS $3 FS $4
			if (!(key in seen)) { order[++cnt] = key; seen[key] = 1 }
			devs[key] = devs[key] ? devs[key] "," $5 : $5
			if (index("," models[key] ",", "," $1 ",") == 0)
				models[key] = models[key] ? models[key] "," $1 : $1
		}
		END {
			for (i = 1; i <= cnt; i++) {
				split(order[i], a, FS)
				print a[1] FS a[2] FS a[3] FS models[order[i]] FS devs[order[i]]
			}
		}
	' "$SNAPSHOT_FILE")
	if [ -z "$rows" ]; then
		echo "（runtime snapshot 没有有效的跟踪行：检查 ignore 或设备列表）"
		return 0
	fi
	while IFS=$'\t' read -r r b c models devs; do
		[ -n "${r:-}" ] || continue
		track "$r @ $b [$models: $devs]" "$r" "$b" "$c" "runtime snapshot ($models: $devs)"
	done <<<"$rows"
}

[ -f "$SNAPSHOT_FILE" ] || die "缺少 runtime snapshot: $SNAPSHOT_FILE（先运行 ./tools/runtime-commits.sh）"
snapshot_tracks

# 摘要
echo
echo "================ SUMMARY ================"
for i in "${!SUM_NAME[@]}"; do
	printf '  %-38s %-4s %s\n' "${SUM_NAME[$i]}" "${SUM_DELTA[$i]}" "${SUM_NOTE[$i]}"
done
echo "========================================="
echo "提示: review = 有安全/内核/无线相关提交，建议评估重编；optional = 仅有其他改动；0 = 无需处理"
