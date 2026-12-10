#!/usr/bin/env bash
# OpenClash 相关：注入 meta core、lite geo 数据（geoip.metadb + 全量 geosite.dat）
# 和 gfwlist。

GEOIP_LITE_URL="https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip-lite.metadb"
GEOSITE_URL="https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat"
GEOIP_LITE_SHA="4d0b6ee09fd6ba41972dbd3cfb666ef0d5db511047a98d085b707cab7dee077d"
GEOSITE_SHA="95ff63fe192d2254a53bf7791af55cce7bece1008c4a3b236bbea4c4fed11275"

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

    mkdir -p "$core_dir"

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


install_openclash_geo_data() {
    local src_dir="$BASE_PATH/geo-data/openclash"
    local oc_pkg=""
    local path
    local dst_dir

    for path in "$BUILD_DIR"/package/feeds/*/luci-app-openclash; do
        [ -e "$path" ] || continue
        oc_pkg=$(readlink -f "$path")
        break
    done

    # 没有 OpenClash 的 profile 直接跳过。
    [ -n "$oc_pkg" ] || return 0

    if [ ! -f "$src_dir/geoip.metadb" ] || [ ! -f "$src_dir/geosite.dat" ]; then
        echo "错误：缺少 OpenClash geo 数据：$src_dir" >&2
        return 1
    fi
    if [ "$(stat -c %s "$src_dir/geoip.metadb")" != "408339" ] ||
       [ "$(stat -c %s "$src_dir/geosite.dat")" != "4373454" ]; then
        echo "错误：OpenClash geo 数据大小不符合发布规范" >&2
        return 1
    fi
    if ! (cd "$src_dir" && printf '%s  %s\n' \
            "4d0b6ee09fd6ba41972dbd3cfb666ef0d5db511047a98d085b707cab7dee077d" geoip.metadb \
            "95ff63fe192d2254a53bf7791af55cce7bece1008c4a3b236bbea4c4fed11275" geosite.dat |
            sha256sum -c - >/dev/null); then
        echo "错误：OpenClash geo 数据 sha256 校验失败" >&2
        return 1
    fi

    dst_dir="$oc_pkg/root/etc/openclash"
    mkdir -p "$dst_dir"

    # 只发布两个 geo 文件，其余一律不打包。
    rm -f "$dst_dir/Country.mmdb" "$dst_dir"/country*.mmdb \
          "$dst_dir/geoip.dat" "$dst_dir/geosite-lite.dat" "$dst_dir/GeoSite.dat"

    install -Dm644 "$src_dir/geoip.metadb" "$dst_dir/geoip.metadb"
    install -Dm644 "$src_dir/geosite.dat" "$dst_dir/geosite.dat"
    install -Dm755 "$src_dir/98-openclash-geo" \
        "$oc_pkg/root/etc/uci-defaults/98-openclash-geo"

    echo "已注入 OpenClash geo 数据（lite metadb + full geosite），并关闭自动更新。"
}
