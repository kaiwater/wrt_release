#!/usr/bin/env bash
# OpenClash 相关：注入 meta core、lite geo 数据（geoip.metadb + 全量 geosite.dat）
# 和 gfwlist。

GEOIP_LITE_URL="https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip-lite.metadb"
GEOSITE_URL="https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat"
# MetaCubeX/meta-rules-dat latest @ 2026-12-16T10:24:53Z
GEOIP_LITE_SHA="07421302b6603fc24dd14323438043c499762a6210d7a569b6d08aa36c4dc0e3"
GEOSITE_SHA="3f8b92242820a1a3a21c5f6f6b826bbf5164c492120d7eb4555a3e5f06f67401"

fetch_verified() { # url out sha
    local url="$1"
    local out="$2"
    local sha="$3"

    if [ -s "$out" ] && [ "$(sha256sum "$out" | awk '{print $1}')" = "$sha" ]; then
        return 0
    fi

    rm -f "$out"
    if ! wget_retry -O "$out" "$url"; then
        return 1
    fi
    if [ "$(sha256sum "$out" | awk '{print $1}')" != "$sha" ]; then
        rm -f "$out"
        return 1
    fi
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

    if ! fetch_verified "$GEOIP_LITE_URL" "$BUILD_DIR/dl/openclash-geoip-lite.metadb" "$GEOIP_LITE_SHA"; then
        echo "错误：OpenClash geoip-lite.metadb 下载或校验失败" >&2
        exit 1
    fi
    if ! fetch_verified "$GEOSITE_URL" "$BUILD_DIR/dl/openclash-geosite.dat" "$GEOSITE_SHA"; then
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
