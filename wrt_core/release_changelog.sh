#!/usr/bin/env bash
# 生成 Release Note 中的“本次变更”段落。
# 优先使用 GitHub Release 列表找到上一次发布，然后只输出该时间之后
# 提交过的 changelogs/*.md；没有历史或 API 不可用时回退到最近文件。
#
# 设备过滤：BUILD_MODEL 给定时，只保留正文提到该机型的 changelog。
# 完全没有提到任何已知机型的 changelog 视为通用变更，仍然保留。
# 这样可以避免 BE12 的 release note 里混进 AX3600/AP8220 的内容。

set -euo pipefail

BUILD_DATE="${BUILD_DATE:-}"
BUILD_MODEL="${BUILD_MODEL:-}"
REPO="${GITHUB_REPOSITORY:-kaiwater/wrt_release}"
PREV_TAG=""
PREV_DATE=""

# BUILD_ID 形如 26.12.09_00.06.03_tenda_be12_pro_immwrt，第三段起是机型。
if [ -z "$BUILD_MODEL" ] && [ -n "${BUILD_ID:-}" ]; then
    BUILD_MODEL=$(printf '%s' "$BUILD_ID" | cut -d_ -f3-)
fi

if command -v gh >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && [ -n "$BUILD_DATE" ]; then
    releases_json=$(gh release list -R "$REPO" --limit 100 --json tagName,createdAt 2>/dev/null || true)
    if [ -n "$releases_json" ]; then
        PREV_TAG=$(printf '%s' "$releases_json" | jq -r --arg cur "$BUILD_DATE" '
            [.[] | select((.tagName | startswith($cur)) | not)]
            | sort_by(.createdAt)
            | last
            | .tagName // empty
        ' 2>/dev/null || true)
        PREV_DATE=$(printf '%s' "$releases_json" | jq -r --arg cur "$BUILD_DATE" '
            [.[] | select((.tagName | startswith($cur)) | not)]
            | sort_by(.createdAt)
            | last
            | .createdAt // empty
        ' 2>/dev/null || true)
    fi
fi

FILES=()
if [ -n "$PREV_DATE" ] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    while IFS= read -r file; do
        [ -n "$file" ] && FILES+=("$file")
    done < <(
        git log --since="$PREV_DATE" --name-only --pretty=format: -- changelogs 2>/dev/null \
            | sed '/^[[:space:]]*$/d' \
            | sort -u
    )
fi

# 没有上一次 Release 或拿不到历史时，回退到最近三个 changelog 文件。
if [ ${#FILES[@]} -eq 0 ]; then
    while IFS= read -r file; do
        FILES+=("$file")
    done < <(find changelogs -maxdepth 1 -type f -name '*.md' ! -name 'README.md' 2>/dev/null | sort | tail -n 3)
fi

# ---- 按机型过滤 ----
# 机型名拆成有区分度的 token（tenda_be12_pro_immwrt -> tenda, be12）；
# changelog 提到本机型 token 就保留；没提到任何已知机型则视为通用变更。
MODEL_STOPWORDS_RE='^(immwrt|libwrt|openclash|xray|stock|ubootmod|pro|plus|mini|max|wrt|imm|nss|2g|1g|v1|v2|link)$'

model_tokens() {
    printf '%s\n' "$1" | tr '_' '\n' | tr '[:upper:]' '[:lower:]' \
        | grep -vE "$MODEL_STOPWORDS_RE" || true
}

changelog_mentions() { # <file> <token>
    grep -Eqi "(^|[^[:alnum:]])$2([^[:alnum:]]|$)" "$1"
}

collect_model_tokens() { # stdin: model keys
    while IFS= read -r model; do
        [ -n "$model" ] || continue
        model_tokens "$model"
    done | awk 'length($0) >= 2' | sort -u
}

if [ -n "$BUILD_MODEL" ] && [ ${#FILES[@]} -gt 0 ]; then
    CUR_TOKENS=()
    while IFS= read -r t; do
        if [ -n "$t" ]; then CUR_TOKENS+=("$t"); fi
    done < <(printf '%s\n' "$BUILD_MODEL" | collect_model_tokens)

    ALL_TOKENS=()
    if [ -d wrt_core/compilecfg ]; then
        while IFS= read -r t; do
            if [ -n "$t" ]; then ALL_TOKENS+=("$t"); fi
        done < <(
            for ini in wrt_core/compilecfg/*.ini; do
                [ -f "$ini" ] || continue
                model="${ini##*/}"
                printf '%s\n' "${model%.ini}"
            done | collect_model_tokens
        )
    fi

    FILTERED=()
    for file in "${FILES[@]}"; do
        [ -f "$file" ] || continue
        matched=0
        if [ ${#CUR_TOKENS[@]} -gt 0 ]; then
            for t in "${CUR_TOKENS[@]}"; do
                if changelog_mentions "$file" "$t"; then matched=1; break; fi
            done
        fi
        if [ "$matched" -eq 0 ] && [ ${#ALL_TOKENS[@]} -gt 0 ]; then
            other=0
            for t in "${ALL_TOKENS[@]}"; do
                if changelog_mentions "$file" "$t"; then other=1; break; fi
            done
            if [ "$other" -eq 0 ]; then matched=1; fi
        fi
        if [ "$matched" -eq 1 ]; then FILTERED+=("$file"); fi
    done

    FILES=()
    if [ ${#FILTERED[@]} -gt 0 ]; then
        FILES=("${FILTERED[@]}")
    fi
fi

echo
if [ -n "$PREV_TAG" ]; then
    echo "## 本次变更（自 \`$PREV_TAG\` 以来）"
else
    echo "## 本次变更"
fi
echo

if [ ${#FILES[@]} -eq 0 ]; then
    echo "没有找到可用的 changelog。"
    exit 0
fi

for file in "${FILES[@]}"; do
    [ -f "$file" ] || continue
    echo "### ${file#changelogs/}"
    echo
    sed -n '1,200p' "$file"
    echo
done
