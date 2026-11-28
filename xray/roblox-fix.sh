#!/bin/bash
# Roblox fix para sa EXISTING server (hindi kailangan i-reinstall)
# Gamit: bash roblox-fix.sh
CFG=/etc/xray/config.json
[ -f "$CFG" ] || { echo "[!] $CFG not found"; exit 1; }
BAK="$CFG.bak.$(date +%s)"
cp "$CFG" "$BAK"

if ! grep -q '"connIdle"' "$CFG"; then
  sed -i 's/"statsUserUplink": true/"statsUserUplink": true,\n        "connIdle": 600,\n        "handshake": 8,\n        "uplinkOnly": 5,\n        "downlinkOnly": 30/' "$CFG"
  echo "[ok] policy added"
else
  echo "[skip] policy already set"
fi

if ! grep -q 'UseIPv4' "$CFG"; then
  sed -i -z 's/"protocol": "freedom",\n      "settings": {}/"protocol": "freedom",\n      "settings": {"domainStrategy": "UseIPv4"}/' "$CFG"
  echo "[ok] UseIPv4 added"
else
  echo "[skip] UseIPv4 already set"
fi

if ! grep -q "# roblox-tune" /etc/sysctl.conf; then
cat >> /etc/sysctl.conf <<SYS
# roblox-tune
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
net.core.rmem_max=4194304
net.core.wmem_max=4194304
net.ipv4.udp_rmem_min=16384
net.ipv4.udp_wmem_min=16384
SYS
fi
sysctl -p >/dev/null 2>&1

if /usr/local/bin/xray run -test -config "$CFG" >/dev/null 2>&1; then
  systemctl restart xray && echo "[ok] xray restarted"
else
  echo "[!] config test failed, restoring backup"
  cp "$BAK" "$CFG"
  exit 1
fi
echo "BBR: $(sysctl -n net.ipv4.tcp_congestion_control)"
