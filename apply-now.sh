#!/bin/bash
# Apply sa VPS na tumatakbo na: auto-restart lahat + reboot 4AM
[ "$(id -u)" = 0 ] || { echo "Run as root"; exit 1; }

dropin() { # service  oomadj  [extra lines...]
  local svc=$1 oom=$2; shift 2
  mkdir -p /etc/systemd/system/$svc.service.d
  { echo "[Service]"; echo "Restart=always"; echo "RestartSec=5"
    echo "OOMScoreAdjust=$oom"; for l in "$@"; do echo "$l"; done
  } > /etc/systemd/system/$svc.service.d/restart.conf
}

# ssh = admin access mo lang (hindi VPN)
dropin ssh 0 ; sed -i 's/OOMScoreAdjust=0/OOMScoreAdjust=-800/' /etc/systemd/system/ssh.service.d/restart.conf
dropin xray -500
dropin gomux -500
dropin trial-portal 0
dropin cron 0
dropin vnstat 0

# keepalive: ibalik ang cron/vnstat kahit sinadyang i-systemctl stop (check kada 15s)
cat > /etc/systemd/system/keepalive-svc.service <<'E2'
[Unit]
Description=Keep cron and vnstat running

[Service]
Type=oneshot
ExecStart=/bin/systemctl start cron.service vnstat.service
E2
cat > /etc/systemd/system/keepalive-svc.timer <<'E2'
[Unit]
Description=Check cron and vnstat every 15 seconds

[Timer]
OnBootSec=30s
OnUnitActiveSec=15s
AccuracySec=1s

[Install]
WantedBy=timers.target
E2

systemctl daemon-reload

# enable lahat
for s in ssh xray gomux cron vnstat; do
  systemctl enable $s >/dev/null 2>&1
done

systemctl enable --now keepalive-svc.timer >/dev/null 2>&1

# reboot 4AM
if [ -f /etc/cron.d/re_otm ]; then sed -i 's/^0 2 /0 4 /' /etc/cron.d/re_otm
else printf 'SHELL=/bin/sh\nPATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin\n0 4 * * * root /sbin/reboot\n' > /etc/cron.d/re_otm; fi
systemctl restart cron vnstat 2>/dev/null

# i-apply ang mga ligtas i-restart (HINDI ang ssh, para hindi ka maputol)
systemctl restart xray gomux

# marker: ito ang binabasa ng menu > Running para ipakitang naka-apply na
date '+%Y-%m-%d %H:%M:%S' > /etc/myscript-apply-now

echo; echo "=== Status ==="
for s in ssh xray gomux cron vnstat; do
  printf '%-24s %-8s enabled=%-8s %s\n' $s "$(systemctl is-active $s)" "$(systemctl is-enabled $s 2>/dev/null)" "$(systemctl show $s -p Restart --value)"
done
echo "keepalive timer (cron/vnstat 15s): $(systemctl is-active keepalive-svc.timer)"
echo "Cron: $(grep reboot /etc/cron.d/re_otm)"
echo "Para sa ssh drop-in: ma-apply sa susunod na reboot (o 'systemctl restart ssh' kung may console access)."
