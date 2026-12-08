#!/usr/bin/env bash
# 上游源码拉取、清理和复位。

clone_repo() {
    if [[ ! -d $BUILD_DIR ]]; then
        echo "克隆仓库: $REPO_URL 分支: $REPO_BRANCH"
        if ! git_retry clone --depth 1 -b "$REPO_BRANCH" "$REPO_URL" "$BUILD_DIR"; then
            echo "错误：克隆仓库 $REPO_URL 失败" >&2
            exit 1
        fi
    fi
}


clean_up() {
    if [[ ! -d "$BUILD_DIR" ]]; then
        echo "Build directory $BUILD_DIR does not exist"
        return
    fi
    cd "$BUILD_DIR"
    if [[ -f ".config" ]]; then
        \rm -f ".config"
    fi
    if [[ -d "tmp" ]]; then
        \rm -rf "tmp"
    fi
    if [[ -d "logs" ]]; then
        \rm -rf "logs/*"
    fi
    if [[ -d "feeds" ]]; then
        ./scripts/feeds clean
    fi
    mkdir -p "tmp"
    echo "1" >"tmp/.build"
}


reset_feeds_conf() {
    # 先取远端再对齐。上游可能 force-push / rebase（chasey 的 wifi7 分支
    # 就发生过），旧的“reset 后 pull”在本地与远端分叉时会要求配置
    # pull.rebase / pull.ff，直接以 128 失败。
    git_retry fetch origin
    git_retry reset --hard "origin/$REPO_BRANCH"
    git_retry clean -f -d
    if [[ $COMMIT_HASH != "none" ]]; then
        git_retry checkout "$COMMIT_HASH"
    fi
}
