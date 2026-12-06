#!/bin/bash
###############################################################################
# myscript-uninstall  -  tanggalin ang na-install ng MYSCRIPT (Xray + gomux + Slipstream + panel)
#
#   myscript-uninstall              (piliin: bawat component o LAHAT)
#   myscript-uninstall xray         (isang component lang: xray gomux slipstream panel)
#   myscript-uninstall all          (LAHAT, may tanong at kumpirmasyon)
#   myscript-uninstall --yes        (walang tanong; packages HINDI buburahin)
#   myscript-uninstall --packages   (burahin din ang chrony/vnstat/etc.)
#   myscript-uninstall --full       (burahin din ang installer, backup, panel secret at panel data)
#   myscript-uninstall --dry-run    (ipakita lang ang gagawin, walang babaguhin)
#
# Pagkatapos: ibalik anumang oras gamit ang  myscript-install
# (basta hindi mo ginamit ang --full; kung --full, gamitin ulit ang README command)
###############################################################################
Red='\e[1;31m'; Green='\e[1;32m'; Yellow='\e[1;33m'; Blue='\e[1;34m'; NC='\e[0m'

DRY=0; YES=0; DEL_PACKAGES=""; FULL=0; COMPS=(); WANT_ALL=0
NOARGS=0; [ $# -eq 0 ] && NOARGS=1
for a in "$@"; do
    case "$a" in
        all)        WANT_ALL=1 ;;
        xray|gomux|slipstream|panel) COMPS+=("$a") ;;
        --dry-run)  DRY=1 ;;
        --yes|-y)   YES=1 ;;
        --packages) DEL_PACKAGES=y ;;
        --full)     FULL=1 ;;
        *) echo "Unknown option: $a"; exit 1 ;;
    esac
done
[ "$YES" = 1 ] && { : "${DEL_PACKAGES:=n}"; }

if [ "$DRY" != 1 ] && [ "$(id -u)" -ne 0 ]; then
    echo -e "${Red}Root lang ang puwedeng mag-run nito.${NC}"; exit 1
fi

BK=/root/myscript-backup
run() { if [ "$DRY" = 1 ]; then echo "  [dry-run] $*"; else "$@" >/dev/null 2>&1; fi; return 0; }
info() { echo -e "${Blue}[*]${NC} $*"; }
ok()   { echo -e "${Green}[ok]${NC} $*"; }
warn() { echo -e "${Yellow}[!]${NC} $*"; }


# =============================================== PER-COMPONENT UNINSTALL ====
confirm() { [ "$YES" = 1 ] || [ "$DRY" = 1 ] && return 0; read -rp "$1 (y/N): " _c; [ "$_c" = "y" ] || [ "$_c" = "Y" ]; }

comp_xray() {
    info "Tinatanggal ang Xray..."
    for s in xray runn; do run systemctl stop $s; run systemctl disable $s; run rm -f /etc/systemd/system/$s.service; done
    run rm -rf /etc/systemd/system/xray.service.d /etc/systemd/system/xray@.service
    run rm -f /usr/local/bin/xray /etc/xray/config.json /etc/xray/config.json.bak*
    run rm -rf /var/log/xray /var/run/xray
    run rm -f /usr/bin/{add-vless,del-vless,add-ws,del-ws,add-tr,del-tr,add-vless-http,add-http,add-trojan-http,view-acc,roblox-fix}
    run systemctl daemon-reload
    ok "Xray tinanggal (naiwan ang /etc/xray/domain at certificate para sa ibang component)"
}
comp_gomux() {
    info "Tinatanggal ang gomux (80/443 edge)..."
    run systemctl stop gomux; run systemctl disable gomux
    run rm -f /etc/systemd/system/gomux.service /usr/local/bin/gomux
    run rm -rf /etc/systemd/system/gomux.service.d
    run systemctl daemon-reload
    ok "gomux tinanggal"
}
comp_panel() {
    info "Tinatanggal ang trial panel..."
    run systemctl stop trial-portal; run systemctl disable trial-portal
    run rm -f /etc/systemd/system/trial-portal.service
    run rm -rf /etc/systemd/system/trial-portal.service.d /opt/trial-portal
    run rm -f /usr/bin/panelsub
    run systemctl daemon-reload
    ok "Trial panel tinanggal (naiwan ang /etc/trial-portal.secret at /var/lib/trial-portal; --full sa full uninstall para burahin)"
}
comp_tunnel() {   # comp_tunnel <script path> <label> <menu option>
    if [ -x "$1" ]; then
        echo -e "${Yellow}Bubuksan ang menu ng $2. Piliin ang option $3 (Uninstall).${NC}"
        [ "$DRY" = 1 ] && { echo "  [dry-run] $1"; return 0; }
        "$1"
    else
        warn "$2 ay hindi naka-install."
    fi
}
do_component() {
    case "$1" in
        xray)       confirm "Tanggalin ang Xray (mawawala ang config at accounts nito)?" && comp_xray ;;
        gomux)      confirm "Tanggalin ang gomux (80/443)?"     && comp_gomux ;;
        slipstream) comp_tunnel /usr/local/bin/slipstream-rust-deploy "Slipstream" 2 ;;
        panel)      confirm "Tanggalin ang trial panel?"        && comp_panel ;;
    esac
}
if [ ${#COMPS[@]} -gt 0 ] && [ "$WANT_ALL" != 1 ]; then
    for c in "${COMPS[@]}"; do do_component "$c"; done
    exit 0
fi
if [ "$NOARGS" = 1 ]; then
    clear
    echo -e "${Red}════════════ MYSCRIPT UNINSTALL ════════════${NC}"
    echo " 1) Xray (vless / vmess / trojan)"
    echo " 2) gomux (80/443 edge)"
    echo " 3) Slipstream (DNS tunnel)"
    echo " 4) Trial panel"
    echo " 5) LAHAT (buong uninstall)"
    echo " 0) Cancel"
    read -rp " Piliin: " pick
    case "$pick" in
        1) do_component xray; exit 0 ;;
        2) do_component gomux; exit 0 ;;
        3) do_component slipstream; exit 0 ;;
        4) do_component panel; exit 0 ;;
        5) ;;
        *) exit 0 ;;
    esac
fi
# =================================================== LAHAT (buong uninstall) ====
# ---------------------------------------------------------------- tanong
if [ "$YES" != 1 ] && [ "$DRY" != 1 ]; then
    clear
    echo -e "${Red}════════════ MYSCRIPT UNINSTALL ════════════${NC}"
    echo "Tatanggalin ang: xray, gomux, slipstream, trial panel, lahat ng menu command,"
    echo "domain/cert, at ang araw-araw na 4AM reboot (cron)."
    echo "Ibabalik: timezone at iptables sa estado BAGO ang install."
    echo
    read -rp "I-type ang YES para magpatuloy: " c
    [ "$c" = "YES" ] || { echo "Kinansela."; exit 0; }
    if [ -z "$DEL_PACKAGES" ]; then
        read -rp "Burahin din ang mga package (chrony, vnstat, iptables-persistent, dos2unix)? (y/N): " DEL_PACKAGES
    fi
    if [ "$FULL" != 1 ]; then
        read -rp "Burahin din ang token, installer at backup (hindi mo na maibabalik gamit ang myscript-install)? (y/N): " f
        [ "$f" = "y" ] || [ "$f" = "Y" ] && FULL=1
    fi
fi
echo

# ------------------------------------------------------------ 1. services
# Kasama ang mga pangalan ng lumang component (ssh/ovpn/vaydns/soar/panel) para malinis
# din ang VPS na na-install gamit ang lumang bersyon.
info "Pinapatay ang mga service..."
SERVICES="xray runn gomux slipstream-rust-all slipstream-restore-iptables
ws-dropbear ws-stunnel trial-portal openvpn-server@server
vaydns-all vaydns-restore-iptables soar-all soar-restore-iptables"
for s in $SERVICES; do
    run systemctl stop "$s"
    run systemctl disable "$s"
done
for p in 7100 7200 7300 7400 7500 7600 7700 7800 7900; do
    run systemctl stop "badvpn@$p"
    run systemctl disable "badvpn@$p"
done
run rm -f /etc/systemd/system/badvpn@.service
run pkill -f badvpn-udpgw
for s in $SERVICES; do run rm -f "/etc/systemd/system/$s.service"; done
for s in $SERVICES; do
    run systemctl stop "$s-watchdog.timer"
    run systemctl disable "$s-watchdog.timer"
    run rm -f "/etc/systemd/system/$s-watchdog.timer" "/etc/systemd/system/$s-watchdog.service"
done
run rm -rf /etc/systemd/system/xray.service.d /etc/systemd/system/xray@.service \
           /etc/systemd/system/openvpn-server@server.service.d \
           /etc/systemd/system/ssh.service.d/restart.conf \
           /etc/systemd/system/gomux.service.d /etc/systemd/system/ws-dropbear.service.d \
           /etc/systemd/system/ws-stunnel.service.d /etc/systemd/system/trial-portal.service.d
run systemctl disable --now keepalive-svc.timer
run rm -f /etc/systemd/system/keepalive-svc.timer /etc/systemd/system/keepalive-svc.service
run rm -rf /etc/systemd/system/cron.service.d /etc/systemd/system/vnstat.service.d
run rm -f /etc/myscript-apply-now /usr/local/bin/apply-now
run systemctl daemon-reload
ok "Services tinanggal"

# ------------------------------------------------- 2. iptables / sysctl / cron
info "Ibinabalik ang iptables..."
if [ -f "$BK/iptables.rules" ]; then
    run iptables-restore "$BK/iptables.rules"
    command -v netfilter-persistent >/dev/null 2>&1 && run netfilter-persistent save
    ok "iptables ibinalik sa dati"
else
    warn "Walang backup ng iptables - hindi ginalaw (tingnan: iptables -S)"
fi
run rm -f /etc/iptables.up.rules /usr/local/bin/*-restore-iptables.sh
run rm -f /etc/sysctl.d/99-dns-tunnel.conf /etc/sysctl.d/99-swap.conf
run sed -i 's/^#swap.sh# //' /etc/sysctl.conf   # ibalik ang vm.swappiness na kinomento ng swap.sh
run sysctl --system
run rm -f /etc/cron.d/re_otm /home/re_otm
run service cron reload
run chattr -i /etc/resolv.conf          # tinanggal lang ang lock; hindi ginalaw ang laman

# ------------------------------------------------------------ 3. files
info "Binubura ang mga file..."
run rm -f /usr/bin/{menu,m-vless,m-vmess,m-trojan,running,m-system,m-domain,m-ssl,add-vless,del-vless,add-ws,del-ws,add-tr,del-tr,add-vless-http,add-http,add-trojan-http,view-acc,roblox-fix}
# mga command ng lumang bersyon (kung meron pa)
run rm -f /usr/bin/{m-sshovpn,usernew,hapus,member,view-ssh,view-ovpn}
run rm -f /usr/local/bin/{xray,gomux,ws-dropbear,ws-stunnel,check-sshws.sh}
run rm -f /usr/local/bin/slipstream* /usr/local/bin/vaydns* /usr/local/bin/soar*
run rm -rf /etc/xray /etc/v2ray /var/log/xray /var/run/xray /root/domain /root/scdomain
run rm -rf /home/vps
run rm -rf /etc/slipstream-rust /etc/vaydns /etc/soar
run rm -rf /opt/slipstream-rust /opt/vaydns /opt/trial-portal
run rm -f  /root/setup1.sh /root/ins-*.sh /root/base.sh /root/get-ssl.sh /root/panel-install.sh
run rm -f /usr/bin/panelsub /etc/logrotate.d/xray-access
ok "Mga file tinanggal"

# --------------------------------------------------- 4. ibalik ang system files
info "Ibinabalik ang system files..."
if [ -d "$BK" ]; then
    if [ -f "$BK/localtime.target" ]; then
        run ln -fs "$(cat "$BK/localtime.target")" /etc/localtime
    fi
    ok "System files ibinalik"
else
    warn "Walang backup folder ($BK) - hindi naibalik ang timezone"
fi
run sed -i '/^unset HISTFILE$/d' /etc/profile
# swapfile na gawa ng swap.sh (kung wala sa orihinal na fstab)
if grep -q '^/swapfile ' /etc/fstab 2>/dev/null && ! grep -q '^/swapfile ' "$BK/_etc_fstab" 2>/dev/null; then
    run swapoff /swapfile
    run rm -f /swapfile
    run sed -i '\|^/swapfile |d' /etc/fstab
    ok "Swapfile tinanggal"
fi
# zram na gawa ng swap.sh (kung wala sa orihinal na system)
if [ -f /etc/default/zramswap ] && ! grep -qx "zram-tools" "$BK/packages.before" 2>/dev/null; then
    run systemctl disable --now zramswap
    run rm -f /etc/default/zramswap
    run apt-get purge -y zram-tools
    ok "zram tinanggal"
fi

# ----------------------------------------------------------- 5. users
info "Tinatanggal ang service users..."
for u in slipstream vaydns soar-all; do
    id "$u" >/dev/null 2>&1 && run userdel "$u"
done

# ----------------------------------------------------------- 6. packages
if [ "$DEL_PACKAGES" = "y" ] || [ "$DEL_PACKAGES" = "Y" ]; then
    info "Binubura ang mga package na idinagdag ng install..."
    for p in chrony vnstat iptables-persistent netfilter-persistent dos2unix; do
        if dpkg -s "$p" >/dev/null 2>&1 && ! grep -qx "$p" "$BK/packages.before" 2>/dev/null; then
            run apt-get purge -y "$p"
        fi
    done
    run apt-get autoremove -y
fi

# ----------------------------------------------------------- 7. token / installer
if [ "$FULL" = 1 ]; then
    info "Binubura ang token, installer at backup..."
    run rm -f /etc/trial-portal.secret /etc/trial-portal.backend
    run rm -rf /var/lib/trial-portal
    run rm -f /etc/myscript.token /usr/local/lib/ghget.sh /usr/local/bin/myscript-install /usr/local/bin/myscript-update
    run rm -rf "$BK"
    run rm -f /usr/local/bin/myscript-uninstall
fi

echo
ok "TAPOS NA ang uninstall."
echo "Hindi na-restore (inalis ng install, i-install ulit kung kailangan): ufw, firewalld, exim4, samba, apache2, bind9, sendmail."
if [ "$FULL" != 1 ]; then
    echo -e "Para ibalik ang lahat anumang oras:  ${Green}myscript-install${NC}"
else
    echo "Para ibalik: gamitin ang install command sa README."
fi
echo "Mag-reboot ngayon para malinis:  reboot"
