#!/bin/bash
# panelsub - ilagay / palitan / patayin ang PANEL_SECRET ng subscriber gate ng trial panel. Run as root.
F="${SECRET_FILE:-/etc/trial-portal.secret}"
SVC="${SVC_FILE:-/etc/systemd/system/trial-portal.service}"
[ "$(id -u)" = 0 ] || { echo "Run as root"; exit 1; }
[ -f "$SVC" ] || { echo "Wala pang panel. I-install muna: myscript-install panel"; exit 1; }

cur=$(grep -oP '^PANEL_SECRET=\K.*' "$F" 2>/dev/null)
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo " SUBSCRIBER GATE (trial panel)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
if [ -n "$cur" ]; then echo " Status : ON  (secret ends with ...${cur: -4})"; else echo " Status : OFF (walang secret)"; fi
echo ""
echo " Ilagay ang PANEL_SECRET (kapareho ng sa Vercel)."
echo " Enter lang = walang babaguhin | 0 = patayin ang gate"
read -rp " PANEL_SECRET: " s
s=$(printf '%s' "$s" | tr -d '[:space:]')
[ -z "$s" ] && { echo "Walang binago."; exit 0; }

if [ "$s" = "0" ]; then
  rm -f "$F"
elif ! printf '%s' "$s" | grep -qE '^[A-Za-z0-9._-]{24,}$'; then
  echo "[!] Mali: 24+ characters, letters/numbers/. _ - lang."; exit 1
else
  ( umask 077; echo "PANEL_SECRET=$s" > "$F" ); chmod 600 "$F"
fi

# siguraduhing binabasa ng service ang secret file
grep -q '^EnvironmentFile=' "$SVC" || sed -i '/^\[Service\]/a EnvironmentFile=-/etc/trial-portal.secret' "$SVC"
systemctl daemon-reload
grep -q PANEL_SECRET /opt/trial-portal/server.py 2>/dev/null || echo "[!] Lumang server.py pa ang naka-install. Patakbuhin: myscript-install panel"
systemctl restart trial-portal
sleep 1

if grep -q '^PANEL_SECRET=' "$F" 2>/dev/null; then echo " Gate: ON"; else echo " Gate: OFF - bukas ang panel sa lahat"; fi
port=$(grep -oP 'Environment=PORT=\K[0-9]+' "$SVC" 2>/dev/null); port=${port:-8090}
if command -v curl >/dev/null; then
  code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/")
  echo " Test   : http://127.0.0.1:$port/ -> $code  (403 = protektado, 200 = bukas)"
fi
