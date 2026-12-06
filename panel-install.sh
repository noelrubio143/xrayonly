#!/bin/bash
. /usr/local/lib/ghget.sh 2>/dev/null || { echo "[!] /usr/local/lib/ghget.sh missing - run the install command in README first"; exit 1; }
# Install / UPDATE the public trial panel (Xray only) on an existing xrayonly VPS. Run as root.
# Re-running this script = update (keeps your port). Usage: bash panel-install.sh [port]
RAW="https://raw.githubusercontent.com/noelrubio143/xrayonly/main"
DIR=/opt/trial-portal
SVC=/etc/systemd/system/trial-portal.service
[ "$(id -u)" = 0 ] || { echo "Run as root"; exit 1; }
[ -f /etc/xray/config.json ] || { echo "Install xrayonly first (setup1.sh) - /etc/xray/config.json not found"; exit 1; }
OLD=$(grep -oP 'Environment=PORT=\K[0-9]+' $SVC 2>/dev/null)
PORT="${1:-${OLD:-8090}}"
command -v python3 >/dev/null || apt-get install -y python3
# Per-device leased accounts (POST /api/lease, same as the MYSCRIPT backend) encrypt their reply with ECDH + AES-GCM -> needs python3-cryptography
python3 -c 'import cryptography' 2>/dev/null || apt-get install -y python3-cryptography >/dev/null 2>&1 || pip3 install --break-system-packages cryptography >/dev/null 2>&1
python3 -c 'import cryptography' 2>/dev/null || echo "[!] python3-cryptography missing: leased accounts (dynamic profiles) will not work until it is installed"
SECRET_FILE=/etc/trial-portal.secret
# Subscriber gate: same PANEL_SECRET as the Vercel backend. Usage: PANEL_SECRET=xxxx bash panel-install.sh
if [ -n "$PANEL_SECRET" ]; then
  ( umask 077; echo "PANEL_SECRET=$PANEL_SECRET" > $SECRET_FILE ); chmod 600 $SECRET_FILE
fi
mkdir -p $DIR
gh_get $RAW/server.py $DIR/server.py.new && gh_get $RAW/panel.html $DIR/panel.html.new \
  || { echo "Download failed"; rm -f $DIR/*.new; exit 1; }
sed -i 's/\r$//' $DIR/server.py.new $DIR/panel.html.new
python3 -m py_compile $DIR/server.py.new || { echo "server.py has errors"; exit 1; }
mv $DIR/server.py.new $DIR/server.py; mv $DIR/panel.html.new $DIR/panel.html; rm -f $DIR/index.html
# ---- max logins per account (distinct Xray IPs), default 4. Change: MAX_LOGINS=3 bash panel-install.sh ; off: MAX_LOGINS=0 ----
OLDM=$(grep -oP 'Environment=MAX_LOGINS=\K[0-9]+' $SVC 2>/dev/null)
MAXL="${MAX_LOGINS:-${OLDM:-4}}"
# ---- leased accounts (dynamic profiles): life of one account in hours (default 1) and max devices with a live lease (default 500, 0 = unlimited).
#      Change: LEASE_HOURS=4 LEASE_MAX_ACTIVE=300 bash panel-install.sh
OLDLH=$(grep -oP 'Environment=LEASE_HOURS=\K[0-9.]+' $SVC 2>/dev/null); OLDLM=$(grep -oP 'Environment=LEASE_MAX_ACTIVE=\K[0-9]+' $SVC 2>/dev/null)
LEASEH="${LEASE_HOURS:-${OLDLH:-1}}"; LEASEMAX="${LEASE_MAX_ACTIVE:-${OLDLM:-500}}"
# logins allowed on ONE leased account (default 1: a shared / stolen account gets deleted). Change: LEASE_MAX_LOGINS=2 bash panel-install.sh ; off: LEASE_MAX_LOGINS=0
OLDLL=$(grep -oP 'Environment=LEASE_MAX_LOGINS=\K[0-9]+' $SVC 2>/dev/null)
LEASEL="${LEASE_MAX_LOGINS:-${OLDLL:-1}}"
# Xray: the access log is how the watcher sees which IPs are using an account (it was "none"). Rotated small.
XCFG=/etc/xray/config.json
if grep -q '"access": *"none"' $XCFG; then
  mkdir -p /var/log/xray; touch /var/log/xray/access.log; chown www-data:www-data /var/log/xray/access.log 2>/dev/null
  sed -i 's#"access": *"none"#"access": "/var/log/xray/access.log"#' $XCFG
  systemctl restart xray
fi
mkdir -p /etc/logrotate.d
cat > /etc/logrotate.d/xray-access <<'EOT'
/var/log/xray/access.log {
    size 20M
    rotate 1
    copytruncate
    missingok
    notifempty
}
EOT
cat > $SVC <<EOT
[Unit]
Description=Public trial panel (Xray only)
After=network.target

[Service]
Environment=BIND=0.0.0.0
Environment=PORT=$PORT
Environment=MAX_LOGINS=$MAXL
Environment=LEASE_HOURS=$LEASEH
Environment=LEASE_MAX_ACTIVE=$LEASEMAX
Environment=LEASE_MAX_LOGINS=$LEASEL
EnvironmentFile=-/etc/trial-portal.secret
ExecStart=/usr/bin/python3 $DIR/server.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOT
iptables -C INPUT -p tcp --dport $PORT -j ACCEPT 2>/dev/null || iptables -I INPUT -p tcp --dport $PORT -j ACCEPT 2>/dev/null
systemctl daemon-reload
systemctl enable trial-portal >/dev/null 2>&1
systemctl restart trial-portal
sleep 1
if systemctl is-active --quiet trial-portal; then
  dom=$(cat /etc/xray/domain 2>/dev/null); [ -z "$dom" ] && dom=$(wget -qO- ipv4.icanhazip.com)
  echo "Panel is running."
  echo "Panel link: http://$dom:$PORT"
  echo "Leased accounts: $LEASEH h each, max $LEASEMAX devices, $LEASEL login(s) per account (needs the subscriber gate + python3-cryptography)"
  if [ "$MAXL" != "0" ]; then echo "Max logins per account: $MAXL (Xray)"; else echo "[!] Max logins: OFF"; fi
  if grep -q '^PANEL_SECRET=.\{24,\}' $SECRET_FILE 2>/dev/null; then echo "Subscriber gate: ON (token required)"
  else echo "[!] Subscriber gate: OFF - the panel is open to anyone. Run: PANEL_SECRET=<same as Vercel> bash panel-install.sh"; fi
  echo ""
  echo "Para lumabas sa Pages list mo, idagdag ito sa servers.json (GitHub):"
  echo "  {\"name\": \"$(hostname)\", \"host\": \"$dom\"}"
else
  echo "Panel failed to start:  journalctl -u trial-portal -e"
fi
