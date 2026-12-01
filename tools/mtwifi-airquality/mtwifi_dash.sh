#!/bin/sh
# mtwifi_dash.sh — mt_wifi 空口质量数据采集器（低内存版）
# 每秒更新 /tmp/mtwifi_airquality.dat
#
# 优化点（相对旧版）：
#   - iwpriv stat 用单个 awk 解析，不再为每个字段 fork grep/cut/tr
#   - iwinfo 的 channel/freq/mode/ht 缓存 30s，不每秒调用
#   - 窗口求和用 shell 内建循环，不再每秒 fork awk
#   - 每轮只调用一次 date
#
# 底噪估算（PER = CRC / (OK + CRC)，30s 窗口）：
#   PER <= 1%  -> -110 dBm
#   PER 60%    -> -90 dBm
#   PER >= 99% -> -70 dBm
#   中间线性插值。是空口质量代理，不是仪器底噪。

DAT=/tmp/mtwifi_airquality.dat
META_TTL=30
STA_TTL=30

[ -f /etc/mtwifi_dash.conf ] && . /etc/mtwifi_dash.conf
IV=${INTERVAL:-1}
[ "$IV" -lt 1 ] && IV=1
WIN=${WINDOW:-30}
WINN=$((WIN / IV))
[ "$WINN" -lt 1 ] && WINN=1
PERF_LOG=${PERF_LOG:-1}
PERF_EVERY=${PERF_EVERY:-60}
BGWIN=${BGWIN:-300}
BGN=$((BGWIN / IV))
[ "$BGN" -lt 1 ] && BGN=1

HOST=$(uci -q get system.@system[0].hostname)
[ -z "$HOST" ] && HOST=$(cat /proc/sys/kernel/hostname 2>/dev/null)
[ -z "$HOST" ] && HOST="unknown"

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

quality_of() {
  p=$1
  if [ "$p" -lt 5 ]; then echo "优秀"
  elif [ "$p" -lt 10 ]; then echo "良好"
  elif [ "$p" -lt 30 ]; then echo "一般"
  else echo "差"; fi
}

quality_dbm() {
  n=$1
  if [ "$n" -ge -80 ]; then echo "差"
  elif [ "$n" -ge -95 ]; then echo "一般"
  else echo "好"; fi
}

trim_csv() {
  n=$1
  csv=$2
  IFS=,
  set -- $csv
  unset IFS
  [ $# -gt "$n" ] && shift $(( $# - n ))
  out=""
  for v in "$@"; do
    out="${out:+$out,}$v"
  done
  echo "$out"
}

min_csv() {
  echo "$1" | awk -F, 'NF { m=$1+0; for(i=2;i<=NF;i++) if($i+0<m) m=$i+0; print m }'
}

detect_if() {
  want=$1
  for i in $(iwinfo 2>/dev/null | awk '/ESSID:/{print $1}'); do
    inf=$(iwinfo "$i" info 2>/dev/null)
    echo "$inf" | grep -q "Mode: Master" || continue
    ch=$(echo "$inf" | sed -n 's/.*Channel: \([0-9][0-9]*\).*/\1/p' | head -1)
    [ -n "$ch" ] || continue
    if [ "$want" = "2g" ] && [ "$ch" -le 14 ]; then echo "$i"; return; fi
    if [ "$want" = "5g" ] && [ "$ch" -ge 32 ]; then echo "$i"; return; fi
  done
}

build_vaps() {
  VAPS_2G=""
  VAPS_5G=""
  for i in $(iwinfo 2>/dev/null | awk '/ESSID:/{print $1}'); do
    inf=$(iwinfo "$i" info 2>/dev/null)
    echo "$inf" | grep -q "Mode: Master" || continue
    ch=$(echo "$inf" | sed -n 's/.*Channel: \([0-9][0-9]*\).*/\1/p' | head -1)
    [ -n "$ch" ] || continue
    if [ "$ch" -le 14 ]; then
      VAPS_2G="$VAPS_2G $i"
    elif [ "$ch" -ge 32 ]; then
      VAPS_5G="$VAPS_5G $i"
    fi
  done
  VAPS_2G=$(echo $VAPS_2G)
  VAPS_5G=$(echo $VAPS_5G)
}

state_file() { echo "/tmp/mtwifi_dash_$1.state"; }

# STA 数：对每个 VAP 调用 rpcd-mod-iwinfo 的 assoclist（只读驱动状态，
# 不锁文件、不占 I/O 锁）。优先 ubus，失败再用 iwinfo 文本输出兜底。
# 结果由 STA_TTL 缓存，默认 30s，不跟随 5s 采样。
count_stas() {
  total=0
  for v in $1; do
    out=$(ubus call iwinfo assoclist "{\"device\":\"$v\"}" 2>/dev/null)
    if [ $? -eq 0 ]; then
      n=$(printf '%s\n' "$out" | grep -c '"mac":')
    else
      n=$(iwinfo "$v" assoclist 2>/dev/null | grep -c '^[0-9A-Fa-f][0-9A-Fa-f]:')
    fi
    case "$n" in ''|*[!0-9]*) n=0 ;; esac
    total=$((total + n))
  done
  echo "$total"
}

perf_log() {
  ticks=$(awk '{print $14+$15}' /proc/$$/stat 2>/dev/null)
  [ -n "$ticks" ] || return
  last=$(cat /tmp/mtwifi_dash_perf.last 2>/dev/null)
  [ -n "$last" ] || last=$ticks
  [ "$ticks" -ge "$last" ] || last=0
  hz=$(getconf CLK_TCK 2>/dev/null)
  [ -n "$hz" ] || hz=100
  cpu=$(( (ticks - last) * 100 / (hz * PERF_EVERY) ))
  mem=$(awk '/MemAvailable/{print $2}' /proc/meminfo)
  load=$(cut -d' ' -f1-3 /proc/loadavg)
  rss=$(awk '/VmRSS/{print $2}' /proc/$$/status 2>/dev/null)
  echo "$(date '+%F %T') cpu=${cpu}% mem_avail=${mem}kB rss=${rss}kB load=$load" \
    >> /tmp/mtwifi_dash_perf.log
  echo "$ticks" > /tmp/mtwifi_dash_perf.last
  if [ "$(wc -l < /tmp/mtwifi_dash_perf.log)" -gt 1000 ]; then
    tail -500 /tmp/mtwifi_dash_perf.log > /tmp/mtwifi_dash_perf.log.tmp && \
      mv /tmp/mtwifi_dash_perf.log.tmp /tmp/mtwifi_dash_perf.log
  fi
}

sample() {
  IF=$1
  BAND=$2
  LABEL=$3
  OUT=$4
  [ -n "$IF" ] || return 0
  [ -d "/sys/class/net/$IF" ] || return 0

  st=$(iwpriv "$IF" stat 2>/dev/null)
  [ -z "$st" ] && return 0

  line=$(printf '%s\n' "$st" | awk '
    /^Rx success/      { ok=$4 }
    /^Rx with CRC/     { crc=$5; sub(/,/,"",crc); per_driver=$6; sub(/PER=/,"",per_driver); sub(/%/,"",per_driver) }
    /^Tx success/      { tx=$4 }
    /^Tx fail count/   { txf=$5; sub(/,/,"",txf); txper=$6; sub(/PER=/,"",txper); sub(/%/,"",txper) }
    /^Rssi:/           { rssi=$0; sub(/^Rssi:[ \t]*/,"",rssi); sub(/[ \t]+$/,"",rssi) }
    /Last RX Rate/     { lr=$0; sub(/^.*= /,"",lr); sub(/[ \t]+$/,"",lr) }
    /Last TX Rate/     { lt=$0; sub(/^.*= /,"",lt); sub(/[ \t]+$/,"",lt) }
    END { printf "%s|%s|%s|%s|%s|%s|%s|%s|%s\n", ok, crc, per_driver, tx, txf, txper, rssi, lr, lt }
  ')

  IFS='|' read ok crc per_driver tx txf txper rssi lr lt <<EOF
$line
EOF
  [ -n "$ok" ] || return 0
  [ -n "$crc" ] || crc=0
  [ -n "$per_driver" ] || per_driver=0
  [ -n "$txper" ] || txper=0

  tot_cum=$((ok + crc))
  if [ "$tot_cum" -gt 0 ]; then
    per_cum=$((crc * 100 / tot_cum))
  else
    per_cum=0
  fi

  # 静态信息缓存 30s，避免每秒 iwinfo
  meta="/tmp/mtwifi_dash_${IF}.meta"
  mts=0; mode=""; ht=""; chan=""; freq=""
  if [ -f "$meta" ]; then
    IFS='|' read mts mode ht chan freq < "$meta"
  fi
  if [ -z "$chan" ] || [ $((NOW - mts)) -ge "$META_TTL" ]; then
    info=$(iwinfo "$IF" info 2>/dev/null)
    mode=$(echo "$info" | sed -n 's/^[[:space:]]*Mode: \([A-Za-z]*\).*/\1/p' | head -1)
    ht=$(echo "$info" | sed -n 's/.*HT Mode: \([A-Za-z0-9]*\).*/\1/p' | head -1)
    chan=$(echo "$info" | sed -n 's/.*Channel: \([0-9][0-9]*\).*/\1/p' | head -1)
    ghz=$(echo "$info" | sed -n 's/.*(\([0-9][0-9.]*\) GHz).*/\1/p' | head -1)
    if [ -z "$ghz" ]; then
      ghz=$(iwconfig "$IF" 2>/dev/null | sed -n 's/.*Frequency:\([0-9][0-9.]*\) GHz.*/\1/p' | head -1)
    fi
    freq=$(awk -v g="$ghz" 'BEGIN { if (g == "") print ""; else printf "%.0f", g * 1000 }')
    echo "$NOW|$mode|$ht|$chan|$freq" > "$meta"
  fi

  VAPS=$VAPS_5G
  [ "$BAND" = "2g" ] && VAPS=$VAPS_2G
  VAPS_CSV=$(echo "$VAPS" | tr ' ' ',')

  # STA 数缓存：默认 30s 刷新一次，避免每 5s 扫所有 VAP
  staf="/tmp/mtwifi_dash_${IF}.sta"
  sts=0; stas=""
  [ -f "$staf" ] && IFS='|' read sts stas < "$staf"
  if [ -z "$stas" ] || [ $((NOW - sts)) -ge "$STA_TTL" ]; then
    stas=$(count_stas "$VAPS")
    [ -n "$stas" ] || stas="n/a"
    echo "$NOW|$stas" > "$staf"
  fi

  sf=$(state_file "$IF")
  p_ok=""; p_crc=""; HOK=""; HCRC=""; HIST=""; BGHIST=""
  if [ -f "$sf" ]; then
    read p_ok p_crc HOK HCRC HIST BGHIST < "$sf" 2>/dev/null
  fi

  if [ -z "$p_ok" ] || [ "$ok" -lt "$p_ok" ] || [ "$crc" -lt "$p_crc" ]; then
    dok=0; dcrc=0; HOK=""; HCRC=""; HIST=""
  else
    dok=$((ok - p_ok))
    dcrc=$((crc - p_crc))
  fi

  t1=$((dok + dcrc))
  if [ "$t1" -gt 0 ]; then per1s=$((dcrc * 100 / t1)); else per1s=0; fi

  HOK=$(trim_csv "$WINN" "$HOK,$dok")
  HCRC=$(trim_csv "$WINN" "$HCRC,$dcrc")
  HIST=$(trim_csv "$WINN" "$HIST,$per1s")
  # 背景低包络只统计“确实收到帧”的采样；t1=0 的空窗没有 CRC 意义
  if [ "$t1" -gt 0 ]; then
    BGHIST=$(trim_csv "$BGN" "$BGHIST,$per1s")
  fi
  per_bg=$(min_csv "$BGHIST")
  if [ -n "$per_bg" ]; then
    noise_bg=$(per_to_dbm "$per_bg")
  else
    per_bg="n/a"
    noise_bg="n/a"
  fi
  bg_n=$(echo "$BGHIST" | awk -F, 'NF {print NF}')
  [ -n "$bg_n" ] || bg_n=0

  sok=0; scrc=0
  IFS=,
  for v in $HOK; do sok=$((sok + v)); done
  for v in $HCRC; do scrc=$((scrc + v)); done
  unset IFS

  stot=$((sok + scrc))
  if [ "$stot" -gt 0 ]; then per30=$((scrc * 100 / stot)); else per30=0; fi

  noise_raw=$(per_to_dbm "$per30")

  # 客户端 RSSI：0 表示无客户端；-109 是无效链
  max_rssi=""
  for v in $rssi; do
    case "$v" in ''|0|-109) continue ;; esac
    if [ -z "$max_rssi" ] || [ "$v" -gt "$max_rssi" ]; then max_rssi=$v; fi
  done

  if [ -z "$max_rssi" ]; then
    clients=0
    noise="n/a"
    noise_scope="none"
    quality="空闲"
  else
    clients=1
    noise_scope="client"
    clamp=$((max_rssi - 15))
    if [ "$noise_raw" -lt "$clamp" ]; then
      noise=$noise_raw
    else
      noise=$clamp
    fi
    quality=$(quality_of "$per30")
  fi

  {
    echo ""
    echo "[$BAND]"
    echo "label=$LABEL"
    echo "iface=$IF"
    echo "vaps=$VAPS_CSV"
    echo "mode=$mode"
    echo "ht=$ht"
    echo "channel=$chan"
    echo "freq=$freq"
    echo "frequency=$freq MHz [in use]"
    if [ "$noise" = "n/a" ]; then
      echo "noise=n/a"
    else
      echo "noise=$noise dBm"
    fi
    echo "noise_dbm=$noise"
    echo "noise_scope=$noise_scope"
    echo "clients=$clients"
    echo "client_rssi=$max_rssi"
    if [ "$noise_bg" = "n/a" ]; then
      echo "noise_bg=n/a"
    else
      echo "noise_bg=$noise_bg dBm"
    fi
    echo "noise_bg_dbm=$noise_bg"
    echo "per_bg=$per_bg"
    echo "bg_samples=$bg_n"
    echo "sta_count=$stas"
    echo "per_1s=$per1s"
    echo "per_30s=$per30"
    echo "per_cum=$per_cum"
    echo "per_driver=$per_driver"
    echo "quality=$quality"
    echo "tx_fail_per=$txper"
    echo "rssi=$rssi"
    echo "rx_rate=$lr"
    echo "tx_rate=$lt"
    echo "per_hist=$HIST"
  } >> "$OUT"

  echo "$ok $crc $HOK $HCRC $HIST $BGHIST" > "$sf"
}

build_vaps
IF2=$(detect_if 2g)
IF5=$(detect_if 5g)
PERF_CNT=0
# 启动时写 CPU ticks 基线，第一次 perf_log 就有真实 CPU%
awk '{print $14+$15}' /proc/$$/stat > /tmp/mtwifi_dash_perf.last 2>/dev/null

while :; do
  if [ -z "$IF2" ] || [ -z "$IF5" ]; then
    IF2=$(detect_if 2g)
    IF5=$(detect_if 5g)
    build_vaps
  fi
  if [ -z "$IF2" ] && [ -z "$IF5" ]; then
    sleep 5
    continue
  fi

  read NOW UPD <<EOF
$(date '+%s %F %T')
EOF

  PERF_CNT=$((PERF_CNT + IV))
  if [ "$PERF_LOG" = "1" ] && [ "$PERF_CNT" -ge "$PERF_EVERY" ]; then
    PERF_CNT=0
    perf_log
  fi

  TMP="$DAT.$$"
  {
    echo "# mtwifi air quality (auto-generated)"
    echo "host=$HOST"
    echo "epoch=$NOW"
    echo "updated=$UPD"
    echo "interval=$IV"
    echo "window=$WIN"
  } > "$TMP"

  sample "$IF2" 2g "2.4G" "$TMP"
  sample "$IF5" 5g "5G" "$TMP"

  mv "$TMP" "$DAT"
  sleep "$IV"
done
