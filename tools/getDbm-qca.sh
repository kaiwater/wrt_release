#!/bin/sh
# Report current frequency and noise floor for Qualcomm/nl80211 radios.
# Deploy as /root/getDbm.sh; do not use a getDbm_mtwifi.sh name on non-mt_wifi APs.
#
# Use the authoritative frequency from `iw dev <iface> info`; the survey
# "[in use]" marker can lag a channel switch.
#
# Sanitize noise: ath11k sometimes reports an impossible positive/noise
# value (e.g. +75 dBm) or an out-of-range value.  Only report values in
# the plausible noise-floor window [-120, -70] dBm; otherwise print n/a.
#
# Output is aligned with the mt_wifi getDbm format:
#   frequency / noise / noise_scope / noise_bg / sta_count
# For nl80211 drivers the survey noise is already the background floor, so
# noise_bg copies noise. sta_count is the unique associated STA count on all
# AP VAPs of the same frequency (read-only nl80211 station dump).

hostname=$(uci -q get system.@system[0].hostname)
[ -z "$hostname" ] && hostname=$(cat /proc/sys/kernel/hostname 2>/dev/null)
[ -z "$hostname" ] && hostname="unknown"
echo "$hostname"

# Count unique associated STAs on every AP VAP currently on $freq.
# `iw dev` lists iface -> channel; `station dump` is a read-only nl80211
# dump. No file lock, no dat I/O. Same MAC on multiple VAPs is counted once.
sta_count_for() {
    freq="$1"
    vaps=$(iw dev 2>/dev/null | awk -v f="$freq" '
        /^[[:space:]]*Interface / { iface=$2; ap=0; cf=""; next }
        /^[[:space:]]*type AP/ { ap=1; if (cf == f && iface != "" && !seen[iface]++) print iface; next }
        /^[[:space:]]*channel / {
            cf=$0
            sub(/^.*\(/,"",cf)
            sub(/ MHz.*/,"",cf)
            if (ap && cf == f && iface != "" && !seen[iface]++) print iface
        }
    ')
    [ -n "$vaps" ] || { echo 0; return; }
    {
        for i in $vaps; do
            iw dev "$i" station dump 2>/dev/null | awk '/^Station /{print $2}'
        done
    } | sort -u | grep -c .
}

report_radio() {
    ifname="$1"
    [ -d "/sys/class/net/$ifname" ] || return 1

    info=$(iw dev "$ifname" info 2>/dev/null)
    freq=$(printf '%s\n' "$info" | sed -n 's/.*(\([0-9][0-9]*\) MHz).*/\1/p' | head -n1)
    [ -n "$freq" ] || return 1
    [ "$freq" -ge 2400 ] && [ "$freq" -le 7125 ] || return 1

    noise=$(iw dev "$ifname" survey dump 2>/dev/null | awk -v f="$freq" '
        /frequency:/ { cf = $2 }
        /noise:/ && cf == f { print $2; exit }
    ')
    if [ -z "$noise" ]; then
        noise=$(iw dev "$ifname" survey dump 2>/dev/null | awk '
            /\[in use\]/ { getline; if ($1 == "noise:") { print $2; exit } }
        ')
    fi
    case "$noise" in ''|*[!0-9-]*) noise="" ;; esac
    if [ -n "$noise" ]; then
        if [ "$noise" -ge -70 ] || [ "$noise" -le -120 ]; then
            noise=""
        fi
    fi

    printf '\tfrequency:\t\t%s MHz [in use]\n' "$freq"
    if [ -n "$noise" ]; then
        printf '\tnoise:\t\t%s dBm\n' "$noise"
        # 非 mt_wifi：survey noise 本身就是背景底噪，直接复制到 noise_bg
        printf '\tnoise_scope:\t\tbg\n'
        printf '\tnoise_bg:\t\t%s dBm\n' "$noise"
    else
        printf '\tnoise:\t\tn/a\n'
        printf '\tnoise_scope:\t\tnone\n'
        printf '\tnoise_bg:\t\tn/a\n'
    fi
    stas=$(sta_count_for "$freq")
    [ -n "$stas" ] || stas=0
    printf '\tsta_count:\t\t%s\n' "$stas"
}

report_radio phy0-ap0
report_radio phy1-ap0
report_radio phy2-ap0

exit 0
