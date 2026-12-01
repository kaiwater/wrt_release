#!/bin/sh
# mt_wifi 版 getDbm：输出与高通 getDbm.sh 相同的格式
#
# 数据源：/tmp/mtwifi_airquality.dat（mtwifi_dash.sh 服务维护）
# 正常路径只做 1 次 awk + 1 次 date，不调用 iwinfo/iwpriv，内存友好。
# dat 不存在或超过 10s 未更新时，才回退到 iwinfo + 累计 PER 估算。
#
# noise 是 CRC 补偿估算，不是真实 noise floor：
#   PER <= 1% -> -110, 60% -> -90, >= 99% -> -70 dBm，中间线性。

DAT=/tmp/mtwifi_airquality.dat
# auto   = 有客户端用 client，否则用 bg（默认，保证始终有 dBm）
# client = 客户端链路估计（无客户端 n/a）
# bg     = 背景噪声低包络（始终有值）
DBM_SOURCE=${DBM_SOURCE:-auto}

HOST=$(uci -q get system.@system[0].hostname)
[ -z "$HOST" ] && HOST=$(cat /proc/sys/kernel/hostname 2>/dev/null)
[ -z "$HOST" ] && HOST="unknown"
echo "$HOST"

per_to_dbm() {
    p=$1
    [ "$p" -lt 1 ] && { echo -110; return; }
    [ "$p" -gt 99 ] && { echo -70; return; }
    if [ "$p" -le 60 ]; then
        echo $(( -110 + (p - 1) * 20 / 59 ))
    else
        echo $(( -90 + (p - 60) * 20 / 39 ))
    fi
}

cumulative_per() {
    ifn=$1
    s=$(iwpriv "$ifn" stat 2>/dev/null)
    [ -n "$s" ] || { echo 0; return; }
    ok=$(echo "$s" | grep "Rx success" | cut -d= -f2 | tr -d ' ')
    crc=$(echo "$s" | grep "Rx with CRC" | cut -d= -f2 | cut -d, -f1 | tr -d ' ')
    [ -n "$ok" ] || { echo 0; return; }
    tot=$((ok + crc))
    [ "$tot" -le 0 ] && { echo 0; return; }
    echo $((crc * 100 / tot))
}

pick_noise() {
    c=$1
    b=$2
    case "$DBM_SOURCE" in
        bg)   echo "$b" ;;
        auto) if [ -n "$c" ] && [ "$c" != "n/a" ]; then echo "$c"; else echo "$b"; fi ;;
        *)    echo "$c" ;;
    esac
}

# 一次 awk 读出 dat 里的 2g/5g freq + noise + noise_bg + sta_count + epoch
IFS='|' read ep f2 n2 b2 s2 f5 n5 b5 s5 <<EOF
$(awk -F= '
  /^epoch=/ { ep=$2 }
  /^\[/ { sec=$0; gsub(/[^a-z0-9]/,"",sec) }
  sec=="2g" && $1=="freq" { f2=$2 }
  sec=="2g" && $1=="noise_dbm" { n2=$2 }
  sec=="2g" && $1=="noise_bg_dbm" { b2=$2 }
  sec=="2g" && $1=="sta_count" { s2=$2 }
  sec=="5g" && $1=="freq" { f5=$2 }
  sec=="5g" && $1=="noise_dbm" { n5=$2 }
  sec=="5g" && $1=="noise_bg_dbm" { b5=$2 }
  sec=="5g" && $1=="sta_count" { s5=$2 }
  END { print ep"|"f2"|"n2"|"b2"|"s2"|"f5"|"n5"|"b5"|"s5 }
' "$DAT" 2>/dev/null)
EOF

now=$(date +%s)
fresh=0
[ -n "$ep" ] && [ $((now - ep)) -le 10 ] && fresh=1

print_radio() {
    freq=$1
    client=$2
    bg=$3
    stas=$4

    val=$(pick_noise "$client" "$bg")
    [ -n "$val" ] || val="n/a"

    case "$DBM_SOURCE" in
        bg)   scope="bg" ;;
        auto) if [ -n "$client" ] && [ "$client" != "n/a" ]; then scope="client"; else scope="bg"; fi ;;
        *)    if [ -n "$client" ] && [ "$client" != "n/a" ]; then scope="client"; else scope="none"; fi ;;
    esac
    [ "$val" = "n/a" ] && scope="none"

    printf '\tfrequency:\t\t%s MHz [in use]\n' "$freq"
    if [ "$val" = "n/a" ]; then
        printf '\tnoise:\t\tn/a\n'
    else
        printf '\tnoise:\t\t%s dBm\n' "$val"
    fi
    # 可选元数据：旧解析器只读 frequency/noise，会忽略以下行
    printf '\tnoise_scope:\t\t%s\n' "$scope"
    if [ -n "$bg" ] && [ "$bg" != "n/a" ]; then
        printf '\tnoise_bg:\t\t%s dBm\n' "$bg"
    else
        printf '\tnoise_bg:\t\tn/a\n'
    fi
    [ -n "$stas" ] || stas="n/a"
    printf '\tsta_count:\t\t%s\n' "$stas"
}

if [ "$fresh" = "1" ] && [ -n "$f2" ] && [ -n "$n2" ] && [ -n "$f5" ] && [ -n "$n5" ]; then
    print_radio "$f2" "$n2" "$b2" "$s2"
    print_radio "$f5" "$n5" "$b5" "$s5"
    exit 0
fi

# 回退：dat 不可用时才探测 VAP + iwinfo + 累计 PER
report_fallback() {
    ifname=$1
    [ -n "$ifname" ] || return 1
    [ -d "/sys/class/net/$ifname" ] || return 1

    info=$(iwinfo "$ifname" info 2>/dev/null)
    ghz=$(printf '%s\n' "$info" | sed -n 's/.*(\([0-9][0-9.]*\) GHz).*/\1/p' | head -n1)
    if [ -z "$ghz" ]; then
        ghz=$(iwconfig "$ifname" 2>/dev/null | sed -n 's/.*Frequency:\([0-9][0-9.]*\) GHz.*/\1/p' | head -n1)
    fi
    [ -n "$ghz" ] || return 1
    freq=$(awk -v g="$ghz" 'BEGIN { printf "%.0f", g * 1000 }')
    [ -n "$freq" ] || return 1
    [ "$freq" -ge 2400 ] && [ "$freq" -le 7125 ] || return 1

    per=$(cumulative_per "$ifname")
    noise=$(per_to_dbm "$per")

    printf '\tfrequency:\t\t%s MHz [in use]\n' "$freq"
    printf '\tnoise:\t\t%s dBm\n' "$noise"
    return 0
}

IF2=""
IF5=""
for i in $(iwinfo 2>/dev/null | awk '/ESSID:/{print $1}'); do
    inf=$(iwinfo "$i" info 2>/dev/null)
    echo "$inf" | grep -q "Mode: Master" || continue
    ch=$(echo "$inf" | sed -n 's/.*Channel: \([0-9][0-9]*\).*/\1/p' | head -n1)
    [ -n "$ch" ] || continue
    if [ "$ch" -le 14 ]; then
        [ -z "$IF2" ] && IF2=$i
    elif [ "$ch" -ge 32 ]; then
        [ -z "$IF5" ] && IF5=$i
    fi
done

report_fallback "$IF2"
report_fallback "$IF5"
