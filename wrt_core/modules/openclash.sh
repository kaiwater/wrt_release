#!/usr/bin/env bash
# OpenClash 相关：注入 meta core 和 gfwlist。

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
    for path in "$BUILD_DIR"/package/feeds/*/luci-app-passwall/root/usr/share/passwall/rules/gfwlist; do
        [ -f "$path" ] || continue
        cp -f "$path" "$rules_dir/gfwlist"
        break
    done

    echo "已注入 OpenClash meta core（clash_meta）。"
}
