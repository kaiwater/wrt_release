#!/bin/sh
# mt_wifi 空口质量看板
# 用法: ./rax0_dash.sh [-1] [interval_sec] [window_sec]
#   无参数: 2.4G block 在上，5G block 在下
#   -1        只打印一帧后退出
#   interval  刷新间隔，默认 5 秒（1s 采样会干扰 MT7981 吞吐）
#   window    底噪估算窗口，默认 30 秒
#
# 自动识别所有 Master VAP，按 2.4G / 5G 分组；每组的 VAP 名字列在标题行。
# 统计取每组第一个 VAP（mt_wifi 的 stat 计数是按 radio 的）。
#
# 底噪估算（以 -110 dBm 为基准，PER = 窗口内 CRC / (OK + CRC)）:
#   PER <= 1%  -> -110 dBm
#   PER 60%    -> -90 dBm
#   PER >= 99% -> -70 dBm
#   中间线性插值，仅作空口质量参考，不是真实 noise floor。

ONCE=0
[ "$1" = "-1" ] && { ONCE=1; shift; }
IV=${1:-5}
WIN=${2:-30}
[ "$IV" -lt 1 ] && IV=1
WINN=$((WIN / IV))
[ "$WINN" -lt 1 ] && WINN=1

HOST=$(uci -q get system.@system[0].hostname)
[ -z "$HOST" ] && HOST=$(cat /proc/sys/kernel/hostname 2>/dev/null)
[ -z "$HOST" ] && HOST="unknown"

# ---- 自动识别 VAP ----
VAPS_2G=""
VAPS_5G=""
IF2=""
IF5=""
for i in $(iwinfo 2>/dev/null | awk '/ESSID:/{print $1}'); do
  inf=$(iwinfo "$i" info 2>/dev/null)
  echo "$inf" | grep -q "Mode: Master" || continue
  ch=$(echo "$inf" | sed -n 's/.*Channel: \([0-9][0-9]*\).*/\1/p' | head -1)
  [ -n "$ch" ] || continue
  if [ "$ch" -le 14 ]; then
    VAPS_2G="$VAPS_2G $i"
    [ -z "$IF2" ] && IF2=$i
  elif [ "$ch" -ge 32 ]; then
    VAPS_5G="$VAPS_5G $i"
    [ -z "$IF5" ] && IF5=$i
  fi
done
VAPS_2G=$(echo $VAPS_2G)
VAPS_5G=$(echo $VAPS_5G)

state_file() { echo "/tmp/rax0_dash_$1.state"; }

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

trim_csv() {
  n=$1
  csv=$2
  set -- $(echo "$csv" | tr ',' ' ')
  [ $# -gt "$n" ] && shift $(( $# - n ))
  echo "$*" | tr ' ' ','
}

sum_csv() {
  echo "$1" | awk -F, '{for(i=1;i<=NF;i++)s+=$i} END{print s+0}'
}

snapshot() {
  IF=$1
  st=$(iwpriv "$IF" stat 2>/dev/null)
  [ -z "$st" ] && return
  ok=$(echo "$st" | grep "Rx success" | cut -d= -f2 | tr -d ' ')
  crc=$(echo "$st" | grep "Rx with CRC" | cut -d= -f2 | cut -d, -f1 | tr -d ' ')
  tx=$(echo "$st" | grep "Tx success" | cut -d= -f2 | tr -d ' ')
  txf=$(echo "$st" | grep "Tx fail count" | cut -d= -f2 | cut -d, -f1 | tr -d ' ')
  [ -n "$ok" ] || return
  echo "$ok $crc $tx $txf" > "$(state_file "$IF")"
}

render_band() {
  IF=$1
  LABEL=$2
  VAPS=$3
  [ -d "/sys/class/net/$IF" ] || { echo " $LABEL: $IF not found"; return; }

  st=$(iwpriv "$IF" stat 2>/dev/null)
  [ -n "$st" ] || { echo " $LABEL: no stat from $IF"; return; }

  ok=$(echo "$st" | grep "Rx success" | cut -d= -f2 | tr -d ' ')
  crc=$(echo "$st" | grep "Rx with CRC" | cut -d= -f2 | cut -d, -f1 | tr -d ' ')
  per_driver=$(echo "$st" | grep "Rx with CRC" | cut -d= -f3 | tr -d ' %')
  tot_cum=$((ok + crc))
  if [ "$tot_cum" -gt 0 ]; then per_cum=$((crc * 100 / tot_cum)); else per_cum=0; fi
  tx=$(echo "$st" | grep "Tx success" | cut -d= -f2 | tr -d ' ')
  txf=$(echo "$st" | grep "Tx fail count" | cut -d= -f2 | cut -d, -f1 | tr -d ' ')
  txper=$(echo "$st" | grep "Tx fail count" | cut -d= -f3 | tr -d ' %')
  rssi=$(echo "$st" | grep "^Rssi:" | sed 's/^Rssi:[[:space:]]*//')
  lr=$(echo "$st" | grep "Last RX Rate" | cut -d= -f2- | sed 's/^[[:space:]]*//')
  lt=$(echo "$st" | grep "Last TX Rate" | cut -d= -f2- | sed 's/^[[:space:]]*//')

  info=$(iwinfo "$IF" info 2>/dev/null)
  chan=$(echo "$info" | grep "Channel:" | sed 's/^[[:space:]]*//')

  vaps_csv=$(echo "$VAPS" | tr ' ' ',')

  sf=$(state_file "$IF")
  p_ok=""; p_crc=""; p_tx=""; p_txf=""; HIST=""; HOK=""; HCRC=""
  if [ -f "$sf" ]; then
    read p_ok p_crc p_tx p_txf HIST HOK HCRC < "$sf" 2>/dev/null
  fi
  [ -n "$p_ok" ] || p_ok=$ok
  [ -n "$p_crc" ] || p_crc=$crc
  [ -n "$p_tx" ] || p_tx=$tx
  [ -n "$p_txf" ] || p_txf=$txf

  if [ "$ok" -lt "$p_ok" ] || [ "$crc" -lt "$p_crc" ]; then
    dok=0; dcrc=0; dtx=0; dtxf=0; HIST=""; HOK=""; HCRC=""
  else
    dok=$((ok - p_ok))
    dcrc=$((crc - p_crc))
    dtx=$((tx - p_tx))
    dtxf=$((txf - p_txf))
  fi

  tot=$((dok + dcrc))
  if [ "$tot" -gt 0 ]; then
    dper=$((dcrc * 100 / tot))
  else
    dper=0
  fi

  HIST=$(trim_csv 40 "$HIST,$dper")
  HOK=$(trim_csv "$WINN" "$HOK,$dok")
  HCRC=$(trim_csv "$WINN" "$HCRC,$dcrc")

  sok=$(sum_csv "$HOK")
  scrc=$(sum_csv "$HCRC")
  stot=$((sok + scrc))
  if [ "$stot" -gt 0 ]; then
    per30=$((scrc * 100 / stot))
  else
    per30=0
  fi
  noise_raw=$(per_to_dbm "$per30")

  max_rssi=""
  for v in $rssi; do
    case "$v" in ''|0|-109) continue ;; esac
    if [ -z "$max_rssi" ] || [ "$v" -gt "$max_rssi" ]; then max_rssi=$v; fi
  done

  if [ -z "$max_rssi" ]; then
    noise="n/a"; q30="空闲"; col30='\033[32m'
  else
    clamp=$((max_rssi - 15))
    if [ "$noise_raw" -lt "$clamp" ]; then noise=$noise_raw; else noise=$clamp; fi
    if [ "$noise" -ge -80 ]; then
      col30='\033[31m'; q30="差"
    elif [ "$noise" -ge -95 ]; then
      col30='\033[33m'; q30="一般"
    else
      col30='\033[32m'; q30="好"
    fi
  fi

  # 兼容旧文件；getDbm 现在直接读 dat
  echo "$per30 $noise $(date +%s)" > "/tmp/mtwifi_noise_$IF"

  if [ "$dper" -lt 10 ]; then
    col='\033[32m'; quality="优秀"
  elif [ "$dper" -lt 30 ]; then
    col='\033[33m'; quality="一般"
  else
    col='\033[31m'; quality="差"
  fi
  [ "$dper" -ge 5 ] && [ "$dper" -lt 10 ] && quality="良好"

  bar=""
  i=0
  while [ $i -lt 20 ]; do
    if [ $i -lt $((dper / 5)) ]; then bar="${bar}#"; else bar="${bar}."; fi
    i=$((i + 1))
  done

  echo "$ok $crc $tx $txf $HIST $HOK $HCRC" > "$sf"

  echo "------------------------------------------------------------"
  echo " $LABEL  $vaps_csv"
  echo " $chan"
  printf " 窗口 %ss: OK +%-5s CRC +%-5s PER %b%3s%% %s\033[0m [%s]\n" \
    "$IV" "$dok" "$dcrc" "$col" "$dper" "$quality" "$bar"
  if [ "$noise" = "n/a" ]; then
    printf " %ss底噪: PER %3s%%  估算 n/a（无客户端）\n" "$WIN" "$per30"
  else
    printf " %ss底噪: PER %3s%%  估算 %b%s dBm %s\033[0m\n" \
      "$WIN" "$per30" "$col30" "$noise" "$q30"
  fi
  printf " 累计   : OK %-9s CRC %-9s PER %s%%\n" "$ok" "$crc" "$per_cum"
  printf " 驱动PER: %s%%（短周期）\n" "$per_driver"
  printf " 发送   : OK +%-5s FAIL +%-5s PER %s%%\n" "$dtx" "$dtxf" "$txper"
  printf " RSSI   : %s\n" "$rssi"
  printf " RX/TX  : %s | %s\n" "$lr" "$lt"
  printf " PER历史: %s\n" "$HIST"
}

snapshot "$IF2"
snapshot "$IF5"
sleep "$IV"

while :; do
  printf '\033[H\033[2J'
  echo "============================================================"
  echo " $HOST  $(date '+%F %T')  (窗口 ${IV}s, 底噪 ${WIN}s)"
  [ -n "$IF2" ] && render_band "$IF2" "2.4G" "$VAPS_2G"
  [ -n "$IF5" ] && render_band "$IF5" "5G" "$VAPS_5G"
  echo "============================================================"
  echo " Ctrl-C 退出   PER <5% 优秀 / 5-10% 良好 / 10-30% 一般 / >30% 差"
  echo " 底噪为 CRC 估算: PER 1%=-110, 60%=-90, 99%=-70 dBm"

  [ "$ONCE" = "1" ] && exit 0
  sleep "$IV"
done
