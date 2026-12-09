#!/usr/bin/env bash

network_retry() {
    local max_attempts="${NETWORK_RETRY_MAX:-5}"
    local delay_seconds="${NETWORK_RETRY_DELAY:-3}"
    local max_delay="${NETWORK_RETRY_MAX_DELAY:-20}"
    local cmd_timeout="${NETWORK_CMD_TIMEOUT:-90}"
    local attempt=1
    local exit_code

    while true; do
        timeout "$cmd_timeout" "$@" && return 0
        exit_code=$?
        if ((attempt >= max_attempts)); then
            return "$exit_code"
        fi

        echo "网络命令失败，${delay_seconds}s 后重试 ($attempt/$max_attempts): $*" >&2
        sleep "$delay_seconds"
        attempt=$((attempt + 1))
        delay_seconds=$((delay_seconds * 2))
        ((delay_seconds > max_delay)) && delay_seconds=$max_delay
    done
}

git_retry() {
    local max_attempts="${NETWORK_RETRY_MAX:-5}"
    local delay_seconds="${NETWORK_RETRY_DELAY:-3}"
    local max_delay="${NETWORK_RETRY_MAX_DELAY:-20}"
    local cmd_timeout="${GIT_CMD_TIMEOUT:-120}"
    local attempt=1
    local exit_code
    local clone_target=""

    if [[ ${1:-} == "clone" ]]; then
        clone_target="${@: -1}"
    fi

    while true; do
        timeout "$cmd_timeout" git -c http.lowSpeedLimit=2000 -c http.lowSpeedTime=20 "$@" && return 0
        exit_code=$?
        if ((attempt >= max_attempts)); then
            return "$exit_code"
        fi

        if [[ -n "$clone_target" && -e "$clone_target" ]]; then
            rm -rf "$clone_target"
        fi

        echo "Git 网络操作失败，${delay_seconds}s 后重试 ($attempt/$max_attempts): git $*" >&2
        sleep "$delay_seconds"
        attempt=$((attempt + 1))
        delay_seconds=$((delay_seconds * 2))
        ((delay_seconds > max_delay)) && delay_seconds=$max_delay
    done
}

curl_retry() {
    network_retry curl --connect-timeout 10 --max-time 90 "$@"
}

wget_retry() {
    network_retry wget --tries=1 --timeout=30 --waitretry=0 "$@"
}
