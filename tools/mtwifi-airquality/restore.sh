#!/bin/sh
# 在路由器上运行：sh restore.sh
# 恢复 mt_wifi 空口评估工具，并写入 sysupgrade.conf / rc.local。
set -e

DIR=$(cd "$(dirname "$0")" && pwd)

cp "$DIR/mtwifi_dash.sh" /root/mtwifi_dash.sh
cp "$DIR/rax0_dash.sh" /root/rax0_dash.sh
cp "$DIR/getDbm_mtwifi.sh" /root/getDbm_mtwifi.sh
cp "$DIR/mtwifi_dash" /etc/init.d/mtwifi_dash
cp "$DIR/mtwifi_dash.conf" /etc/mtwifi_dash.conf

chmod +x /root/mtwifi_dash.sh /root/rax0_dash.sh /root/getDbm_mtwifi.sh \
  /etc/init.d/mtwifi_dash /etc/rc.local 2>/dev/null || true

# 1. sysupgrade.conf
grep -q '^# mt_wifi air-quality tools$' /etc/sysupgrade.conf 2>/dev/null || \
  echo '# mt_wifi air-quality tools' >> /etc/sysupgrade.conf
for line in \
  /root/mtwifi_dash.sh \
  /root/rax0_dash.sh \
  /root/getDbm_mtwifi.sh \
  /etc/init.d/mtwifi_dash \
  /etc/mtwifi_dash.conf
do
  grep -qxF "$line" /etc/sysupgrade.conf 2>/dev/null || echo "$line" >> /etc/sysupgrade.conf
done

# 2. rc.local（幂等）
if ! grep -q 'mtwifi_dash enable' /etc/rc.local 2>/dev/null; then
  if grep -q '^[[:space:]]*exit 0' /etc/rc.local 2>/dev/null; then
    awk '
      /^[[:space:]]*exit 0/ && !done {
        print "# mt_wifi air-quality tools: permissions + autostart";
        print "chmod +x /etc/init.d/mtwifi_dash /root/mtwifi_dash.sh /root/rax0_dash.sh /root/getDbm_mtwifi.sh 2>/dev/null";
        print "/etc/init.d/mtwifi_dash enable";
        print "/etc/init.d/mtwifi_dash restart";
        done=1
      }
      { print }
    ' /etc/rc.local > /tmp/rc.local.new && mv /tmp/rc.local.new /etc/rc.local
  else
    cat >> /etc/rc.local <<'EOF'
# mt_wifi air-quality tools: permissions + autostart
chmod +x /etc/init.d/mtwifi_dash /root/mtwifi_dash.sh /root/rax0_dash.sh /root/getDbm_mtwifi.sh 2>/dev/null
/etc/init.d/mtwifi_dash enable
/etc/init.d/mtwifi_dash restart
EOF
  fi
fi

# 3. enable/start
/etc/init.d/mtwifi_dash enable >/dev/null 2>&1 || true
/etc/init.d/mtwifi_dash restart >/dev/null 2>&1 || \
  /etc/init.d/mtwifi_dash start >/dev/null 2>&1 || true

echo "== restored =="
grep -E 'mtwifi|rax0|getDbm' /etc/sysupgrade.conf
ls -l /etc/rc.d/S99mtwifi_dash 2>/dev/null || true
ps w | grep '[m]twifi_dash' || true
