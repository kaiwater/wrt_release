#!/usr/bin/env bash
# 对比五条固件线的上游新增提交。
#
# 用法:
#   ./tools/upstream-check.sh            # 只输出摘要和每条线的新提交
#   MAX_COMMITS=60 ./tools/upstream-check.sh
#
# 依赖: gh（已登录）、curl 不需要
#
# 五条线:
#   1) LibWrt         LiBwrt/LibWrt 25.12-nss        （AX6600 / JD CS-02，含 AX3600 / AP8220）
#   2) AP8220         跟随最近一次 AP8220 release 正文里声明的上游
#                     （2026-11-28 起为 LibWrt 25.12-nss；更早为 VIKINGYFY main）
#   3) chasey wifi7   chasey-dev/immortalwrt-mt798x-rebase 25.12-dev-wifi7（BE12 Pro）
#   4) chasey 25.12   chasey-dev/immortalwrt-mt798x-rebase 25.12（RAX3000M）
#   5) NSS-EDMA       kuncy7/openwrt-nss-edma c3po-tag-8021q（Xiaomi AX6000 轻合并）
#
# 基线取自各自最近一次 release：
#   1-3: release 正文里的 "Upstream: ... @ <rev>" 或 "Source: ... @ <rev>"
#   4:   tools/release-baseline.tsv 里记录的、该 release 使用的 chasey commit
#   5:   auto/xiaomi_ax6000_nss_edma/.last_sync_commit
# 取不到时回退为 release 日期之前的最后一个上游提交；
# release 不存在（例如仓库重建后）时回退到 tools/upstream-baseline.tsv。
#
# 1) 之后会额外列出 LibWrt 线内各设备（AX6600 / AX3600 / AP8220）各自落后 HEAD 多少，
#    因为同一条上游线里，每台设备最近一次 release 的基线可能不同。

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
GH=${GH:-gh}
REL_REPO=${REL_REPO:-kaiwater/wrt_release}
BUILD_REPO=${BUILD_REPO:-kaiwater/immortalwrt-mt798x-build}
LEGACY_REPO=${LEGACY_REPO:-kaiwater/immortalwrt-mt798x-25.12}
BASELINE_FILE=${BASELINE_FILE:-$SCRIPT_DIR/release-baseline.tsv}
CHASEY_REPO=${CHASEY_REPO:-chasey-dev/immortalwrt-mt798x-rebase}
MAX_COMMITS=${MAX_COMMITS:-30}
LIBWRT_DEVICES=${LIBWRT_DEVICES:-"jdcloud_ipq60xx_libwrt xiaomi_ax3600_libwrt aliyun_ap8220_libwrt"}
BASELINE_FALLBACK=${BASELINE_FALLBACK:-$SCRIPT_DIR/upstream-baseline.tsv}

die() { echo "$*" >&2; exit 1; }

command -v "$GH" >/dev/null 2>&1 || die "需要 gh CLI"
"$GH" auth status >/dev/null 2>&1 || die "gh 未登录，先执行 gh auth login"

latest_release_for() { # model-substring
	# 按 publishedAt 排序：多个 tag 可能指向同一个构建仓库 commit，
	# 此时 createdAt 相同，不能用来判断哪次 release 更新。
	"$GH" release list -R "$REL_REPO" --limit 100 --json tagName,isDraft,publishedAt,createdAt \
		--jq '.[] | select(.isDraft|not) | [.tagName, (.publishedAt // .createdAt)] | @tsv' |
		sort -t "$(printf '\t')" -k2,2r |
		awk -v m="$1" 'index($1, m) { print $1; exit }'
}

release_source_rev() { # tag
	"$GH" release view "$1" -R "$REL_REPO" --json body --jq '.body' 2>/dev/null |
		sed -n 's/.*@[[:space:]]*`\{0,1\}\([0-9a-f]\{7,40\}\)`\{0,1\}.*/\1/p' | head -n1
}

release_upstream() { # tag -> "<owner/repo>\t<branch>"（从 release 正文的 Upstream/Source 行解析）
	# 注意：release 正文可能把 repo 写成 `owner/repo`（带反引号）。这里必须去掉
	# 反引号、URL 前缀和 .git 后缀，否则会拼出 repos/`owner/repo`/... 并 404。
	"$GH" release view "$1" -R "$REL_REPO" --json body --jq '.body' 2>/dev/null |
		awk '
			/Upstream:/ {
				for (i = 1; i < NF; i++)
					if ($i == "Upstream:") {
						repo = $(i+1)
						branch = $(i+2)
						gsub(/^`|`$/, "", repo)
						gsub(/^`|`$/, "", branch)
						gsub(/^https?:\/\/github\.com\//, "", repo)
						sub(/\.git$/, "", repo)
						print repo "\t" branch; exit
					}
			}
			/Source:/ {
				for (i = 1; i < NF; i++)
					if ($i == "Source:") {
						repo = $(i+1)
						gsub(/^`|`$/, "", repo)
						gsub(/^https?:\/\/github\.com\//, "", repo)
						sub(/\.git$/, "", repo)
						print repo "\t" "main"; exit
					}
			}
		'
}

release_date() { # tag -> YYYY-MM-DD
	"$GH" release view "$1" -R "$REL_REPO" --json publishedAt,createdAt --jq '(.publishedAt // .createdAt)' 2>/dev/null |
		cut -c1-10
}

head_of() { # repo branch
	"$GH" api "repos/$1/commits/$2" --jq '.sha' 2>/dev/null
}

first_commit_before() { # repo branch YYYY-MM-DD
	"$GH" api "repos/$1/commits?sha=$2&until=${3}T23:59:59Z&per_page=1" --jq '.[0].sha' 2>/dev/null
}

release_baseline_sha() { # repo tag -> chasey commit recorded in release-baseline.tsv
	[ -f "$BASELINE_FILE" ] || return 0
	awk -F'\t' -v r="$1" -v t="$2" '$1 == r && $2 == t { print $3; exit }' "$BASELINE_FILE"
}

fallback_row() { # key -> repo<TAB>branch<TAB>sha（release 不存在时使用）
	[ -f "$BASELINE_FALLBACK" ] || return 0
	awk -F'\t' -v k="$1" '$1 == k { print $2 "\t" $3 "\t" $4; exit }' "$BASELINE_FALLBACK"
}

latest_release_any() { # repo <TAB> tag <TAB> publishedAt, newest first
	local repo
	for repo in "$BUILD_REPO" "$LEGACY_REPO"; do
		"$GH" release list -R "$repo" --limit 100 --json tagName,isDraft,publishedAt,createdAt \
			--jq '.[] | select(.isDraft|not) | [.tagName, (.publishedAt // .createdAt)] | @tsv' 2>/dev/null |
			while IFS=$'\t' read -r tag created; do
				[ -n "${tag:-}" ] || continue
				printf '%s\t%s\t%s\n' "$repo" "$tag" "$created"
			done
	done | sort -t "$(printf '\t')" -k3,3r
}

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
	head=$(head_of "$repo" "$branch")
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

# 1) LibWrt
tag=$(latest_release_for "jdcloud_ipq60xx_libwrt")
base=""
if [ -n "$tag" ]; then
	base=$(release_baseline_sha "$REL_REPO" "$tag")
	[ -z "$base" ] && base=$(release_source_rev "$tag")
	[ -z "$base" ] && base=$(first_commit_before "LiBwrt/LibWrt" "25.12-nss" "$(release_date "$tag")")
fi
if [ -z "$base" ]; then
	row=$(fallback_row libwrt)
	[ -n "$row" ] && base=$(printf '%s\n' "$row" | cut -f3)
fi
track "LibWrt 25.12-nss (AX6600 / CS-02)" "LiBwrt/LibWrt" "25.12-nss" "$base" "$([ -n "$tag" ] && echo "release $tag" || echo "baseline-file")"

# 1b) LibWrt 线内各设备：同一条上游线，但每台设备最近一次 release 的基线不同，
#     这里单独列出各自落后 HEAD 多少，决定谁需要重编。
libwrt_device_baselines() {
	local dev tag sha head cmp
	head=$(head_of "LiBwrt/LibWrt" "25.12-nss")
	[ -n "$head" ] || return 0
	echo "  线内设备基线（相对 HEAD ${head:0:8}）:"
	for dev in $LIBWRT_DEVICES; do
		tag=$(latest_release_for "$dev")
		if [ -z "$tag" ]; then
			row=$(fallback_row "dev-$dev")
			if [ -n "$row" ]; then
				sha=$(printf '%s\n' "$row" | cut -f3)
				cmp=$("$GH" api "repos/LiBwrt/LibWrt/compare/${sha}...25.12-nss" --jq '.ahead_by' 2>/dev/null)
				if [ -n "$cmp" ]; then
					printf '    %-26s %s  +%s\n' "$dev" "${sha:0:8}" "$cmp"
				else
					printf '    %-26s %s  ?\n' "$dev" "${sha:0:8}"
				fi
				continue
			fi
			printf '    %-26s %s\n' "$dev" "无 release"
			continue
		fi
		sha=$(release_source_rev "$tag")
		if [ -z "$sha" ]; then
			printf '    %-26s %s\n' "$dev" "取不到基线"
			continue
		fi
		cmp=$("$GH" api "repos/LiBwrt/LibWrt/compare/${sha}...25.12-nss" --jq '.ahead_by' 2>/dev/null)
		if [ -n "$cmp" ]; then
			printf '    %-26s %s  +%s\n' "$dev" "${sha:0:8}" "$cmp"
		else
			printf '    %-26s %s  ?\n' "$dev" "${sha:0:8}"
		fi
	done
	echo "    基线来源: 最近一次 release；缺失时用 tools/upstream-baseline.tsv"
}
libwrt_device_baselines

# 2) AP8220：跟随最近一次 AP8220 release 实际使用的上游
#    （2026-11-28 起已从 VIKINGYFY main 切到 LibWrt 25.12-nss）
tag=$(latest_release_for "aliyun_ap8220")
repo="VIKINGYFY/immortalwrt"
branch="main"
base=""
if [ -n "$tag" ]; then
	up=$(release_upstream "$tag")
	if [ -n "$up" ]; then
		repo=${up%%$'\t'*}
		branch=${up#*$'\t'}
	fi
	base=$(release_source_rev "$tag")
	[ -z "$base" ] && base=$(first_commit_before "$repo" "$branch" "$(release_date "$tag")")
fi
if [ -z "$base" ]; then
	row=$(fallback_row ap8220)
	if [ -n "$row" ]; then
		repo=$(printf '%s\n' "$row" | cut -f1)
		branch=$(printf '%s\n' "$row" | cut -f2)
		base=$(printf '%s\n' "$row" | cut -f3)
	fi
fi
track "AP8220 (release upstream)" "$repo" "$branch" "$base" "$([ -n "$tag" ] && echo "release $tag" || echo "baseline-file")"

# 3) chasey wifi7 (BE12 Pro)
tag=$(latest_release_for "tenda_be12_pro_immwrt")
base=""
if [ -n "$tag" ]; then
	base=$(release_baseline_sha "$REL_REPO" "$tag")
	[ -z "$base" ] && base=$(release_source_rev "$tag")
	[ -z "$base" ] && base=$(first_commit_before "$CHASEY_REPO" "25.12-dev-wifi7" "$(release_date "$tag")")
fi
if [ -z "$base" ]; then
	row=$(fallback_row chasey-wifi7)
	[ -n "$row" ] && base=$(printf '%s\n' "$row" | cut -f3)
fi
track "chasey 25.12-dev-wifi7 (BE12 Pro)" "$CHASEY_REPO" "25.12-dev-wifi7" "$base" "$([ -n "$tag" ] && echo "release $tag" || echo "baseline-file")"

# 4) chasey 25.12 (MT798x build)，基线取最近一次 release 对应的 chasey commit
rax_repo=""
rax_tag=""
rax_created=""
while IFS=$'\t' read -r r t c; do
	[ -n "${t:-}" ] || continue
	rax_repo=$r
	rax_tag=$t
	rax_created=$c
	break
done < <(latest_release_any)

base=""
if [ -n "$rax_tag" ]; then
	base=$(release_baseline_sha "$rax_repo" "$rax_tag")
	# 旧逻辑兜底：构建缓存 key 里的 upstream commit
	if [ -z "$base" ]; then
		cache_date=${rax_created:0:10}
		cache_date=${cache_date//-/}
		cache_key=$("$GH" api "repos/$rax_repo/actions/caches" --jq '.actions_caches[].key' 2>/dev/null |
			grep -m1 -- "-${cache_date}-" || true)
		[ -n "$cache_key" ] && base=$(printf '%s' "$cache_key" | sed -n 's/.*-staging-\([0-9a-f]\{40\}\)-.*/\1/p')
	fi
	# 最后按 release 日期回退
	[ -z "$base" ] && base=$(first_commit_before "$CHASEY_REPO" "25.12" "${rax_created:0:10}")
fi
if [ -z "$base" ]; then
	row=$(fallback_row chasey-25.12)
	[ -n "$row" ] && base=$(printf '%s\n' "$row" | cut -f3)
fi
track "chasey 25.12 (MT798x build)" "$CHASEY_REPO" "25.12" "$base" "release ${rax_tag:-baseline-file} @ ${rax_repo:-baseline-file}"

# 5) NSS-EDMA (Xiaomi AX6000 轻合并)
#    基线是本地构建记录的 .last_sync_commit；没有时回退到
#    tools/upstream-baseline.tsv 的 nss-edma 行。
nss_pin_file="$SCRIPT_DIR/../auto/xiaomi_ax6000_nss_edma/.last_sync_commit"
nss_repo="kuncy7/openwrt-nss-edma"
nss_branch="c3po-tag-8021q"
base=""
if [ -f "$nss_pin_file" ]; then
	base=$(tr -d '[:space:]' <"$nss_pin_file")
fi
if [ -z "$base" ]; then
	row=$(fallback_row nss-edma)
	if [ -n "$row" ]; then
		nss_repo=$(printf '%s\n' "$row" | cut -f1)
		nss_branch=$(printf '%s\n' "$row" | cut -f2)
		base=$(printf '%s\n' "$row" | cut -f3)
	fi
fi
track "NSS-EDMA (Xiaomi AX6000)" "$nss_repo" "$nss_branch" "$base" \
	"$([ -f "$nss_pin_file" ] && echo "local builder pin" || echo "baseline-file")"

# 摘要
echo
echo "================ SUMMARY ================"
for i in "${!SUM_NAME[@]}"; do
	printf '  %-38s %-4s %s\n' "${SUM_NAME[$i]}" "${SUM_DELTA[$i]}" "${SUM_NOTE[$i]}"
done
echo "========================================="
echo "提示: review = 有安全/内核/无线相关提交，建议评估重编；optional = 仅有其他改动；0 = 无需处理"
