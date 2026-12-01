#!/bin/sh
# mt_wifi 升级后检查（只读）
# 用法：
#   ssh root@192.0.2.149 'sh -s' < post_upgrade_check.sh
#   或者在路由器上： sh post_upgrade_check.sh
#
# 检查：型号/固件、WiFi、工具文件、权限、sysupgrade、rc.local、S99、
#      服务进程、dat 新鲜度、per_hist、getDbm、rax0_dash。
# 全部 PASS 退出 0；有 FAIL 退出 1。

PASS=0
FAIL=0

ok()  { echo "[PASS] $1"; PASS=$((PASS + 1)); }
bad() { echo "[FAIL] $1"; FAIL=$((FAIL + 1)); }

echo "===== mt_wifi post-upgrade check ====="
echo "host: $(cat /proc/sys/kernel/hostname 2>/dev/null)"
echo "model: $(cat /tmp/sysinfo/model 2>/dev/null)"
echo "fw: $(grep -E '^DISTRIB_(ID|RELEASE|TARGET)=' /etc/openwrt_release 2>/dev/null | tr '\n' ' ')"
echo "date: $(date '+%F %T')"
echo

# 1. WiFi / mt_wifi
if command -v iwpriv >/dev/null 2>&1; then
  ok "iwpriv 存在（mt_wifi）"
else
  bad "iwpriv 不存在（不是 mt_wifi，或固件缺包）"
fi

V2=""
V5=""
for i in $(iwinfo 2>/dev/null | awk '/ESSID:/{print $1}'); do
  inf=$(iwinfo "$i" info 2>/dev/null)
  echo "$inf" | grep -q "Mode: Master" || continue
  ch=$(echo "$inf" | sed -n 's/.*Channel: \([0-9][0-9]*\).*/\1/p' | head -1)
  [ -n "$ch" ] || continue
  if [ "$ch" -le 14 ]; then
    V2="$V2 $i"
  elif [ "$ch" -ge 32 ]; then
    V5="$V5 $i"
  fi
done
V2=$(echo $V2)
V5=$(echo $V5)
if [ -n "$V2" ]; then ok "2.4G VAP: $V2"; else bad "2.4G VAP 未找到"; fi
if [ -n "$V5" ]; then ok "5G VAP: $V5"; else bad "5G VAP 未找到"; fi

# 2. 文件与权限
for f in /root/mtwifi_dash.sh /root/rax0_dash.sh /root/getDbm_mtwifi.sh /etc/init.d/mtwifi_dash; do
  if [ -x "$f" ]; then ok "可执行: $f"; else bad "缺失或不可执行: $f"; fi
done
if [ -f /etc/mtwifi_dash.conf ]; then
  ok "配置: /etc/mtwifi_dash.conf"
else
  bad "缺少 /etc/mtwifi_dash.conf"
fi

# 3. sysupgrade.conf
for line in \
  /root/mtwifi_dash.sh \
  /root/rax0_dash.sh \
  /root/getDbm_mtwifi.sh \
  /etc/init.d/mtwifi_dash \
  /etc/mtwifi_dash.conf
do
  if grep -qxF "$line" /etc/sysupgrade.conf 2>/dev/null; then
    ok "sysupgrade: $line"
  else
    bad "sysupgrade 缺失: $line"
  fi
done

# 4. rc.local / rc.d
if grep -q 'mtwifi_dash enable' /etc/rc.local 2>/dev/null; then
  ok "rc.local 含 mtwifi_dash enable"
else
  bad "rc.local 缺少 mtwifi_dash enable"
fi
if [ -L /etc/rc.d/S99mtwifi_dash ] || [ -x /etc/rc.d/S99mtwifi_dash ]; then
  ok "S99mtwifi_dash 存在"
else
  bad "S99mtwifi_dash 缺失（rc.local 未执行或 enable 失败）"
fi
if [ -L /etc/rc.d/S95done ] || [ -x /etc/rc.d/S95done ]; then
  ok "S95done 存在（rc.local 会执行）"
else
  bad "S95done 缺失（rc.local 可能不执行）"
fi

# 5. 服务进程
n=$(ps w 2>/dev/null | grep '[m]twifi_dash' | wc -l)
if [ "$n" -ge 1 ]; then
  ok "mtwifi_dash 进程: $n"
else
  bad "mtwifi_dash 未运行"
fi

# 6. dat
DAT=/tmp/mtwifi_airquality.dat
if [ -f "$DAT" ]; then
  ok "dat 存在: $DAT"
  ep=$(grep '^epoch=' "$DAT" | cut -d= -f2)
  now=$(date +%s)
  if [ -n "$ep" ] && [ $((now - ep)) -le 10 ]; then
    ok "dat 新鲜: age=$((now - ep))s"
  else
    bad "dat 不新鲜: epoch=${ep:-?} now=$now"
  fi
  grep -q '^\[2g\]' "$DAT" && ok "dat 含 [2g]" || bad "dat 缺 [2g]"
  grep -q '^\[5g\]' "$DAT" && ok "dat 含 [5g]" || bad "dat 缺 [5g]"
  hist=$(grep '^per_hist=' "$DAT" | head -1 | cut -d= -f2)
  hn=$(echo "$hist" | tr ',' '\n' | wc -l)
  if [ "$hn" -ge 1 ] && [ "$hn" -le 30 ]; then
    ok "per_hist 样本数: $hn"
  else
    bad "per_hist 样本数异常: $hn"
  fi
  for k in freq frequency noise_dbm per_30s; do
    grep -q "^$k=" "$DAT" && ok "dat 字段: $k" || bad "dat 缺字段: $k"
  done
else
  bad "dat 不存在: $DAT"
fi

# 7. getDbm
if [ -x /root/getDbm_mtwifi.sh ]; then
  out=$(/root/getDbm_mtwifi.sh 2>/dev/null)
  nf=$(echo "$out" | grep -c "frequency:")
  if [ "$nf" -eq 2 ]; then
    ok "getDbm 输出 2 组 frequency/noise"
    echo "$out" | sed 's/^/       /'
  else
    bad "getDbm frequency 组数=$nf"
  fi
else
  bad "getDbm_mtwifi.sh 不可执行"
fi

# 8. rax0_dash
if [ -x /root/rax0_dash.sh ]; then
  out=$(/root/rax0_dash.sh -1 1 30 2>/dev/null)
  if echo "$out" | grep -q "2.4G" && echo "$out" | grep -q "5G"; then
    ok "rax0_dash 输出含 2.4G + 5G"
  else
    bad "rax0_dash 输出异常"
  fi
else
  bad "rax0_dash.sh 不可执行"
fi

echo
echo "===== SUMMARY: PASS $PASS / FAIL $FAIL ====="
if [ "$FAIL" -ne 0 ]; then
  echo "提示：缺文件时用恢复包："
  echo "  cd /tmp/mtwifi-airquality && sh restore.sh"
  exit 1
fi
exit 0
