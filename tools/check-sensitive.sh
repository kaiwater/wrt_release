#!/usr/bin/env bash
# check-sensitive.sh — 提交前扫描现场信息（私网地址 / MAC / UUID / 本机路径 / 私钥）。
#
# 用法:
#   ./tools/check-sensitive.sh            # 扫描工作树里会被提交的内容
#   ./tools/check-sensitive.sh --staged   # 只扫暂存区（pre-commit 用）
#
# 退出码: 0 = 干净，1 = 有命中。
#
# 允许的公开值（见 sensitive/README.md）:
#   - 固件默认 LAN 192.168.50.1、默认 WiFi key kaiwater/wrt_release
#   - RFC 5737 文档地址 192.0.2.x / 198.51.100.x / 203.0.113.x
#   - 本地管理 MAC 02:00:00:00:00:xx、全零 UUID
#   - sensitive/ 目录（已被 .gitignore 排除，不会出现在扫描列表里）

set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2

MODE=worktree
[ "${1:-}" = "--staged" ] && MODE=staged

PATTERN='([[:<:]](10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.[0-9]{1,3}\.[0-9]{1,3})[[:>:]]|([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|/Users/[A-Za-z0-9._-]+|/mnt/qnap|qnap-test|BEGIN [A-Z ]*PRIVATE KEY)'

ALLOW='(192\.168\.50\.1|192\.168\.1\.1|192\.168\.5\.[0-9]{1,3}|192\.0\.2\.[0-9]{1,3}|198\.51\.100\.[0-9]{1,3}|203\.0\.113\.[0-9]{1,3}|02:00:00:00:00:[0-9a-fA-F]{2}|00000000-0000-0000-0000-00000000000[0-9]|kaiwater/wrt_release)'

if [ "$MODE" = staged ]; then
	FILES=$(git diff --cached --name-only --diff-filter=ACM)
else
	FILES=$(git ls-files -co --exclude-standard)
fi

[ -z "$FILES" ] && { echo "check-sensitive: 没有待检查的文件"; exit 0; }

hits=0
while IFS= read -r f; do
	[ -f "$f" ] || continue
	# 脚本自身包含检测用正则，不参与扫描
	[ "$f" = "tools/check-sensitive.sh" ] && continue
	# 跳过二进制
	LC_ALL=C grep -Iq . "$f" 2>/dev/null || continue
	while IFS= read -r line; do
		[ -z "$line" ] && continue
		printf '%s' "$line" | grep -Eq "$ALLOW" && continue
		printf '%s\n' "$line"
		hits=$((hits + 1))
	done <<EOF
$(grep -nE "$PATTERN" "$f" 2>/dev/null)
EOF
done <<EOF
$FILES
EOF

if [ "$hits" -gt 0 ]; then
	echo
	echo "发现 $hits 处可能的现场信息。"
	echo "处理方式: 改成占位符（见 sensitive/README.md），或把真实值放进 sensitive/ 后重新检查。"
	exit 1
fi

# 型号/关键词黑名单（可选，文件本身不入库）
DENY_FILE=${DENY_FILE:-$ROOT/sensitive/deny-models.txt}
if [ -f "$DENY_FILE" ]; then
	dhits=0
	while IFS= read -r tok; do
		case "$tok" in '' | '#'*) continue ;; esac
		while IFS= read -r f; do
			[ -f "$f" ] || continue
			[ "$f" = "tools/check-sensitive.sh" ] && continue
			LC_ALL=C grep -Iq . "$f" 2>/dev/null || continue
			while IFS= read -r line; do
				[ -z "$line" ] && continue
				printf '%s\n' "$line"
				dhits=$((dhits + 1))
			done <<EOF
$(grep -inF -- "$tok" "$f" 2>/dev/null)
EOF
		done <<EOF
$FILES
EOF
	done <"$DENY_FILE"
	if [ "$dhits" -gt 0 ]; then
		echo
		echo "发现 $dhits 处黑名单型号/关键词（$DENY_FILE）。"
		exit 1
	fi
fi

echo "check-sensitive: 干净（$MODE）"
exit 0
