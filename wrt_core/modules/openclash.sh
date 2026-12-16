#!/usr/bin/env bash
# OpenClash 相关：注入 meta core、lite geo 数据（geoip.metadb + 全量 geosite.dat）
# 和 gfwlist。

# MetaCubeX 的 latest release 会原地更新，静态哈希会过期；
# 每次构建读取官方 release 元数据的 asset digest 校验下载内容。
META_RULES_RELEASE_API="https://api.github.com/repos/MetaCubeX/meta-rules-dat/releases/latest"
META_RULES_RELEASE_BASE="https://github.com/MetaCubeX/meta-rules-dat/releases/download"

fetch_meta_rules_asset() { # asset_name out
    local asset="$1"
    local out="$2"
    local meta expected got attempt

    for attempt in 1 2 3; do
        meta=$(curl_retry -fsSL "$META_RULES_RELEASE_API" 2>/dev/null) || continue
        expected=$(printf '%s' "$meta" | python3 -c '
import json, sys
name = sys.argv[1]
release = json.load(sys.stdin)
for item in release.get("assets", []):
    if item.get("name") == name:
        print(item.get("digest", ""))
        break
' "$asset" 2>/dev/null) || continue
        expected=${expected#sha256:}
        [ "${#expected}" -eq 64 ] || continue

        if [ -s "$out" ] && [ "$(sha256sum "$out" | awk '{print $1}')" = "$expected" ]; then
            return 0
        fi

        rm -f "$out"
        if ! wget_retry -O "$out" "$META_RULES_RELEASE_BASE/latest/$asset"; then
            rm -f "$out"
            continue
        fi
        got=$(sha256sum "$out" | awk '{print $1}')
        if [ "$got" = "$expected" ]; then
            return 0
        fi
        echo "提示：$asset 哈希与最新 release 元数据不一致，可能上游正在滚动，重试..." >&2
        rm -f "$out"
    done
    return 1
}

update_openclash_core() {
    local oc_pkg=""
    local path
    local core_dir
    local cache
    local rules_dir
    local core_url="https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz"

    for path in "$BUILD_DIR"/package/feeds/*/luci-app-openclash; do
        [ -e "$path" ] || continue
        oc_pkg=$(readlink -f "$path")
        break
    done

    [ -n "$oc_pkg" ] || return 0

    core_dir="$oc_pkg/root/etc/openclash/core"
    cache="$BUILD_DIR/dl/openclash-core-meta-arm64.tar.gz"

    mkdir -p "$core_dir" "$BUILD_DIR/dl"

    if [ ! -s "$cache" ]; then
        if ! wget_retry -O "$cache" "$core_url"; then
            echo "警告：OpenClash meta core 下载失败，保留运行期下载。" >&2
            rm -f "$cache"
            return 0
        fi
    fi

    rm -rf "$core_dir/.extract"
    mkdir -p "$core_dir/.extract"
    if ! tar -xzf "$cache" -C "$core_dir/.extract" || [ ! -f "$core_dir/.extract/clash" ]; then
        echo "警告：OpenClash meta core 解压失败，保留运行期下载。" >&2
        rm -rf "$core_dir/.extract"
        return 0
    fi
    mv "$core_dir/.extract/clash" "$core_dir/clash_meta"
    rm -rf "$core_dir/.extract"
    chmod 0755 "$core_dir/clash_meta"

    rules_dir="$oc_pkg/root/etc/openclash"
    mkdir -p "$rules_dir"

    # 只发布 lite geoip.metadb + 全量 geosite.dat。Country.mmdb 会优先于
    # geoip.metadb 被 mihomo 加载，且只有中国 IP、没有服务分类，必须清掉。
    rm -f "$rules_dir"/Country.mmdb "$rules_dir"/country*.mmdb \
          "$rules_dir"/GeoIP.dat "$rules_dir"/GeoSite.dat \
          "$rules_dir"/geosite-lite.dat "$rules_dir"/geoip.dat

    if ! fetch_meta_rules_asset geoip-lite.metadb "$BUILD_DIR/dl/openclash-geoip-lite.metadb"; then
        echo "错误：OpenClash geoip-lite.metadb 下载或校验失败" >&2
        exit 1
    fi
    if ! fetch_meta_rules_asset geosite.dat "$BUILD_DIR/dl/openclash-geosite.dat"; then
        echo "错误：OpenClash geosite.dat 下载或校验失败" >&2
        exit 1
    fi
    cp -f "$BUILD_DIR/dl/openclash-geoip-lite.metadb" "$rules_dir/geoip.metadb"
    cp -f "$BUILD_DIR/dl/openclash-geosite.dat" "$rules_dir/geosite.dat"
    # OpenClash 的运行时仍按大写 GeoSite.dat 加载；用相对 symlink 兼容，
    # 不额外复制 4.37 MiB 数据。
    ln -sf geosite.dat "$rules_dir/GeoSite.dat"

    mkdir -p "$oc_pkg/root/etc/uci-defaults"
    cat > "$oc_pkg/root/etc/uci-defaults/99-openclash-geo" <<'EOF'
#!/bin/sh
uci -q set openclash.config.geo_auto_update='0'
uci -q set openclash.config.geoip_auto_update='0'
uci -q set openclash.config.geosite_auto_update='0'
uci -q set openclash.config.geoasn_auto_update='0'
uci -q commit openclash
exit 0
EOF
    chmod 0755 "$oc_pkg/root/etc/uci-defaults/99-openclash-geo"

    for path in "$BUILD_DIR"/package/feeds/*/luci-app-passwall/root/usr/share/passwall/rules/gfwlist; do
        [ -f "$path" ] || continue
        cp -f "$path" "$rules_dir/gfwlist"
        break
    done

    echo "已注入 OpenClash meta core 和 lite geo 数据。"
}
