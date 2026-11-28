#!/bin/bash
. /usr/local/lib/ghget.sh 2>/dev/null || { echo "[!] /usr/local/lib/ghget.sh missing - run the install command in README first"; exit 1; }
###############################################################################
# base.sh - base na kailangan ng Xray + gomux + Slipstream
#   - packages, iptables, menu commands, slipstream script, cron reboot 4AM
#   - HINDI ginagalaw ang sshd_config / pam / shells (admin SSH mo ay hindi apektado)
###############################################################################
export DEBIAN_FRONTEND=noninteractive

apt-get remove --purge ufw firewalld -y
apt-get remove --purge exim4 -y
apt update -y
apt install -y netfilter-persistent iptables iptables-persistent
apt install -y screen curl jq bzip2 gzip vnstat coreutils rsyslog unzip git apt-transport-https wget sed gnupg nano dos2unix cron

# set time GMT +7
ln -fs /usr/share/zoneinfo/Asia/Jakarta /etc/localtime

mkdir -p /home/vps/public_html

# blokir torrent
iptables -A FORWARD -m string --string "get_peers" --algo bm -j DROP
iptables -A FORWARD -m string --string "announce_peer" --algo bm -j DROP
iptables -A FORWARD -m string --string "find_node" --algo bm -j DROP
iptables -A FORWARD -m string --algo bm --string "BitTorrent" -j DROP
iptables -A FORWARD -m string --algo bm --string "BitTorrent protocol" -j DROP
iptables -A FORWARD -m string --algo bm --string "peer_id=" -j DROP
iptables -A FORWARD -m string --algo bm --string ".torrent" -j DROP
iptables -A FORWARD -m string --algo bm --string "announce.php?passkey=" -j DROP
iptables -A FORWARD -m string --algo bm --string "torrent" -j DROP
iptables -A FORWARD -m string --algo bm --string "announce" -j DROP
iptables -A FORWARD -m string --algo bm --string "info_hash" -j DROP
iptables-save > /etc/iptables.up.rules
iptables-restore -t < /etc/iptables.up.rules
netfilter-persistent save
netfilter-persistent reload

# ---- menu commands ----
cd /usr/bin
RAW=https://raw.githubusercontent.com/noelrubio143/xrayonly/main
gh_get "$RAW/menu/menu.sh"      menu
gh_get "$RAW/menu/m-vless.sh"   m-vless
gh_get "$RAW/menu/m-vmess.sh"   m-vmess
gh_get "$RAW/menu/m-trojan.sh"  m-trojan
gh_get "$RAW/menu/running.sh"   running
gh_get "$RAW/menu/m-system.sh"  m-system
gh_get "$RAW/menu/m-domain.sh"  m-domain
gh_get "$RAW/xray/get-ssl.sh"   m-ssl
chmod +x menu m-vless m-vmess m-trojan running m-system m-domain m-ssl

# Slipstream (DNS tunnel -> gomux:80 -> Xray ws). Kailangan nito sa /usr/local/bin
# (tinitingnan ng script ang $0 para malaman kung first install o menu run).
gh_get "$RAW/slip/slipstream-rust-deploy.sh" /usr/local/bin/slipstream-rust-deploy
chmod +x /usr/local/bin/slipstream-rust-deploy
cd

# reboot 4AM araw-araw
cat > /etc/cron.d/re_otm <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
0 4 * * * root /sbin/reboot
END
service cron restart >/dev/null 2>&1

# cron & vnstat: auto-restart always
for s in cron vnstat; do
  mkdir -p /etc/systemd/system/$s.service.d
  printf "[Service]\nRestart=always\nRestartSec=5\n" > /etc/systemd/system/$s.service.d/restart.conf
done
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
systemctl daemon-reload >/dev/null 2>&1
systemctl enable --now keepalive-svc.timer >/dev/null 2>&1
systemctl enable cron vnstat >/dev/null 2>&1
systemctl restart cron >/dev/null 2>&1
systemctl restart vnstat >/dev/null 2>&1 || /etc/init.d/vnstat restart >/dev/null 2>&1

# linisin ang hindi kailangan
apt autoclean -y >/dev/null 2>&1
if dpkg -s unscd >/dev/null 2>&1; then apt -y remove --purge unscd >/dev/null 2>&1; fi
apt-get -y --purge remove samba* >/dev/null 2>&1
apt-get -y --purge remove apache2* >/dev/null 2>&1
apt-get -y --purge remove bind9* >/dev/null 2>&1
apt-get -y remove sendmail* >/dev/null 2>&1
apt autoremove -y >/dev/null 2>&1

chown -R www-data:www-data /home/vps/public_html
rm -f /root/base.sh
