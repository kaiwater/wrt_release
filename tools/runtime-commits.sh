#!/usr/bin/env bash
# 采集设备 runtime commit，增量更新 tools/runtime-commits.txt（保留旧记录）。
# 设备清单：tools/ap-list.txt（本地忽略，每行一个 IP；模板见 ap-list.txt-example）。
# 每台依次通过 root@<ip> 读取；SSH 连接超时 3 秒。
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
AP_LIST_FILE=${AP_LIST_FILE:-$SCRIPT_DIR/ap-list.txt}
OUT_FILE=${1:-${OUT_FILE:-$SCRIPT_DIR/runtime-commits.txt}}
GH=${GH:-gh}
SSH=${SSH:-ssh}
CHASEY_FORK_REPO=${CHASEY_FORK_REPO:-kaiwater/immortalwrt-mt798x-rebase}
CHASEY_FORK_BRANCH=${CHASEY_FORK_BRANCH:-25.12-accept-v1.2-rc1}
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=3 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)

[ -f "$AP_LIST_FILE" ] || {
	echo "缺少设备清单: $AP_LIST_FILE（复制 tools/ap-list.txt-example 为 tools/ap-list.txt 后填入 IP）" >&2
	exit 1
}

TMPDIR_RUN=$(mktemp -d)
trap 'rm -rf "$TMPDIR_RUN"' EXIT
RAW="$TMPDIR_RUN/raw.tsv"
NORM="$TMPDIR_RUN/norm.tsv"
CACHE="$TMPDIR_RUN/sha-cache.tsv"
NEW_LIB="$TMPDIR_RUN/new-lib.tsv"
OLD_LIB="$TMPDIR_RUN/old-lib.tsv"
MERGED_LIB="$TMPDIR_RUN/merged-lib.tsv"
STALE_DEVICES="$TMPDIR_RUN/stale-devices.txt"
OLD_DETAIL="$TMPDIR_RUN/old-detail.txt"
NEW_DETAIL="$TMPDIR_RUN/new-detail.txt"
MERGED_DETAIL="$TMPDIR_RUN/merged-detail.txt"
: >"$RAW"; : >"$NORM"; : >"$CACHE"; : >"$NEW_LIB"; : >"$OLD_LIB"; : >"$STALE_DEVICES"; : >"$NEW_DETAIL"; : >"$MERGED_DETAIL"

collect() { # ip
	local ip=$1 out
	out=$("$SSH" "${SSH_OPTS[@]}" "root@$ip" 'sh -s' 2>/dev/null <<'REMOTE'
getvar() { sed -n "s/^$1='\([^']*\)'.*/\1/p" "$2" 2>/dev/null | head -n1; }
host=$(cat /proc/sys/kernel/hostname 2>/dev/null)
[ -n "$host" ] || host=$(getvar DISTRIB_DESCRIPTION /etc/openwrt_release)
repo=$(getvar SOURCE_REPO /etc/wrt_release)
branch=$(getvar SOURCE_BRANCH /etc/wrt_release)
rev=$(getvar SOURCE_REV /etc/wrt_release)
build=$(getvar RELEASE_ID /etc/wrt_release)
profile=$(getvar BUILD_MODEL /etc/wrt_release)
bbranch=$(getvar BUILD_BRANCH /etc/wrt_release)
stamp=$(getvar BUILD_STAMP /etc/wrt_release)
if [ -z "$rev" ]; then
	rev=$(getvar DISTRIB_REVISION /etc/openwrt_release)
fi
desc=$(getvar DISTRIB_DESCRIPTION /etc/openwrt_release)
printf '%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$host" "$repo" "$branch" "$rev" "$build" "$profile" "$bbranch" "$stamp" "$desc"
REMOTE
	)
	if [ -z "$out" ]; then
		echo "获取失败 $ip（保留旧记录）" >&2
		return 0
	fi
	printf '%s|%s\n' "$ip" "$out" >>"$RAW"
}

normalize_repo() {
	printf '%s' "$1" | sed -E 's#^https?://github\.com/##; s#\.git$##'
}

model_of_label() { # 设备名/标签 -> 机型（同机型可对应多个 commit/分支）
	local name
	name=$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')
	case "$name" in
		AX6600*) echo "AX6600" ;;
		AP8220*) echo "AP8220" ;;
		AX3600*) echo "AX3600" ;;
		AX6000*) echo "AX6000" ;;
		BE12PRO*) echo "BE12Pro" ;;
		RAX3000ME*) echo "RAX3000Me" ;;
		RAX3000M*) echo "RAX3000M" ;;
		WR30U*) echo "WR30U" ;;
		XR1710G*) echo "XR1710G" ;;
		*) echo "$1" ;;
	esac
}

resolve_sha() { # repo sha
	local repo=$1 sha=$2 full cached
	cached=$(awk -F'\t' -v r="$repo" -v s="$sha" '$1 == r && $2 == s { print $3; exit }' "$CACHE")
	if [ -n "$cached" ]; then
		printf '%s' "$cached"
		return 0
	fi
	full=""
	if [ "${#sha}" -lt 40 ] && [ "${#sha}" -ge 7 ] && command -v "$GH" >/dev/null 2>&1; then
		full=$("$GH" api "repos/$repo/commits/$sha" --jq '.sha' 2>/dev/null | head -n1)
		[ -n "$full" ] || full=""
	fi
	if [ -n "$full" ]; then
		printf '%s\t%s\t%s\n' "$repo" "$sha" "$full" >>"$CACHE"
		printf '%s' "$full"
	else
		printf '%s\t%s\t%s\n' "$repo" "$sha" "$sha" >>"$CACHE"
		printf '%s' "$sha"
	fi
}

while IFS= read -r line || [ -n "$line" ]; do
	ip=$(printf '%s' "$line" | sed -E 's/#.*$//; s/^[[:space:]]+|[[:space:]]+$//g')
	[ -n "$ip" ] || continue
	collect "$ip"
done <"$AP_LIST_FILE"

while IFS='|' read -r ip label repo branch rev build profile bbranch stamp desc; do
	[ -n "${ip:-}" ] || continue
	[ -n "${label:-}" ] || continue
	repo=$(normalize_repo "${repo:-}")
	if [ "${bbranch:-}" = "chasey" ]; then
		case "$label" in
			RAX3000* | WR30U*)
				if [ -z "$repo" ] || { [ "$repo" = "chasey-dev/immortalwrt-mt798x-rebase" ] && { [ -z "${branch:-}" ] || [ "$branch" = "25.12" ]; }; }; then
					repo="$CHASEY_FORK_REPO"
					branch="$CHASEY_FORK_BRANCH"
				fi
				;;
			BE12Pro)
				if [ -z "$repo" ]; then
					repo="chasey-dev/immortalwrt-mt798x-rebase"
					branch="25.12-dev-wifi7"
				fi
				;;
		esac
	fi
	if [ -n "$repo" ] && [ -n "${rev:-}" ]; then
		if [ "${#rev}" -ge 7 ] && [ "${#rev}" -le 40 ]; then
			rev=$(resolve_sha "$repo" "$rev")
		fi
	fi
	hwmodel=$(model_of_label "$label")
	printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
		"$label" "$ip" "$repo" "${branch:-}" "${rev:-}" "${build:-}" "${profile:-}" "${bbranch:-}" "${stamp:-}" "${desc:-}" "$hwmodel" >>"$NORM"
done <"$RAW"

# 本次采集到的 model -> (repo, branch, commit) -> devices
awk -F'\t' '
	$3 != "" && $4 != "" && $5 != "" {
		key = $11 "\t" $3 "\t" $4 "\t" $5
		if (!(key in seen)) { order[++n] = key; seen[key] = 1 }
		devs[key] = devs[key] ? devs[key] "," $1 : $1
	}
	END {
		for (i = 1; i <= n; i++) {
			split(order[i], a, "\t")
			print a[1] "\t" a[2] "\t" a[3] "\t" a[4] "\t" devs[order[i]]
		}
	}
' "$NORM" >"$NEW_LIB"

awk -F'\t' '$3 != "" && $5 != "" { print "# " $0 }' "$NORM" >"$NEW_DETAIL"

# 读取旧快照，保留旧 ID 与旧设备记录
if [ -f "$OUT_FILE" ]; then
	grep -v '^#' "$OUT_FILE" >"$OLD_LIB" 2>/dev/null || : >"$OLD_LIB"
	grep '^# ' "$OUT_FILE" |
		grep -Ev '^# (runtime commit snapshot|model<TAB>|device<TAB>|key<TAB>|updated|snapshot|---)' >"$OLD_DETAIL" 2>/dev/null || : >"$OLD_DETAIL"
fi

# 设备改名（同 IP 的主机名变化）：旧标签已不在本次采集中时，视为同设备迁移。
if [ -f "$OUT_FILE" ]; then
	awk -F'\t' '
		NR == FNR {
			split($0, r, "|")
			if (r[1] != "" && r[2] != "") { ip2new[r[1]] = r[2]; newlab[r[2]] = 1 }
			next
		}
		/^# / && $2 != "" {
			lab = $1; sub(/^# /, "", lab)
			ip = $2
			if (ip in ip2new && ip2new[ip] != lab && !(lab in newlab)) print lab
		}
	' "$RAW" "$OUT_FILE" | sort -u >"$STALE_DEVICES"
fi

# 合并：旧行优先保留，同 key 的 devices 合并去重，旧 ID 与 ignore 标记不删除；
# 若设备本次采集已迁移到新的 repo/branch/commit（或改名），则从旧的非 ignore 行移除该设备。
awk -F'\t' -v newfile="$NEW_LIB" -v stalefile="$STALE_DEVICES" '
	function add_devs(key, list,    arr, n2, i, d) {
		n2 = split(list, arr, ",")
		for (i = 1; i <= n2; i++) {
			d = arr[i]
			gsub(/^[ \t]+|[ \t]+$/, "", d)
			if (d == "" || index("," devs[key] ",", "," d ",")) continue
			devs[key] = devs[key] == "" ? d : devs[key] "," d
		}
	}
	BEGIN {
		while ((getline line < newfile) > 0) {
			split(line, a, FS)
			if (a[1] == "" || a[4] == "") continue
			k = a[1] FS a[2] FS a[3] FS a[4]
			nd = split(a[5], da, ",")
			for (i = 1; i <= nd; i++) if (da[i] != "") newdev[da[i]] = k
		}
		close(newfile)
		while ((getline line < stalefile) > 0) if (line != "") stale[line] = 1
		close(stalefile)
	}
	function filter_moved(key, list, ignored,    arr, n2, i, d, out) {
		if (ignored != "") return list
		n2 = split(list, arr, ",")
		out = ""
		for (i = 1; i <= n2; i++) {
			d = arr[i]
			gsub(/^[ \t]+|[ \t]+$/, "", d)
			if (d == "" || (d in stale) || (d in newdev && newdev[d] != key)) continue
			out = out == "" ? d : out "," d
		}
		return out
	}
	$0 ~ /^#/ || NF < 5 { next }
	{
		key = $1 FS $2 FS $3 FS $4
		if (!(key in seen)) {
			order[++n] = key
			seen[key] = 1
			if (NF >= 6 && $6 != "") flags[key] = $6
		}
		add_devs(key, filter_moved(key, $5, (NF >= 6 ? $6 : "")))
	}
	END {
		for (i = 1; i <= n; i++) {
			split(order[i], a, FS)
			line = a[1] FS a[2] FS a[3] FS a[4] FS devs[order[i]]
			if (flags[order[i]] != "") line = line FS flags[order[i]]
			print line
		}
	}
' "$OLD_LIB" "$NEW_LIB" >"$MERGED_LIB"

cat "$OLD_DETAIL" "$NEW_DETAIL" | awk 'NF && !seen[$0]++' >"$MERGED_DETAIL"

TMPOUT="$TMPDIR_RUN/out.txt"
{
	echo "# runtime commit snapshot updated $(date '+%Y-%m-%d %H:%M:%S %z')"
	echo "# model<TAB>repo<TAB>branch<TAB>commit<TAB>devices<TAB>ignore(optional)"
	cat "$MERGED_LIB"
	echo "#"
	echo "# device<TAB>ip<TAB>repo<TAB>branch<TAB>commit<TAB>build_id<TAB>profile<TAB>build_branch<TAB>stamp<TAB>description<TAB>model"
	cat "$MERGED_DETAIL"
} >"$TMPOUT"

mv "$TMPOUT" "$OUT_FILE"
new_dev=$(grep -c . "$RAW" 2>/dev/null || true)
new_count=$(grep -c . "$NEW_LIB" 2>/dev/null || true)
lib_count=$(grep -c . "$MERGED_LIB" 2>/dev/null || true)
echo "已更新 $OUT_FILE（本次采集 ${new_dev} 台 / ${new_count} 个 ID，ID 库共 ${lib_count} 条，保留旧记录）"
