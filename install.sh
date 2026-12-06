#!/bin/bash
###############################################################################
# myscript-install  -  i-install / ibalik ang buong MYSCRIPT o isang component
#
#   myscript-install               (piliin sa listahan)
#   myscript-install full          (buong install = setup1.sh)
#   myscript-install xray          (isang component: xray gomux slipstream panel)
#
# Public repo: walang token na kailangan. Tanggalin: myscript-uninstall [component]
###############################################################################
Red='\e[1;31m'; Green='\e[1;32m'; Yellow='\e[1;33m'; Blue='\e[1;34m'; NC='\e[0m'
[ "$(id -u)" -eq 0 ] || { echo -e "${Red}Run as root${NC}"; exit 1; }
. /usr/local/lib/ghget.sh 2>/dev/null || { echo -e "${Red}Wala ang /usr/local/lib/ghget.sh - gamitin ang install command sa README.${NC}"; exit 1; }

RAW=https://raw.githubusercontent.com/noelrubio143/xrayonly/main

fetch() {   # fetch <path-in-repo> <local file>
    gh_get "$RAW/$1" "$2" || { echo -e "${Red}[!] Hindi ma-download: $1 (walang internet?)${NC}"; return 1; }
    sed -i 's/\r$//' "$2"
}
run_script() {   # run_script <path-in-repo> [args]
    local p="$1"; shift
    local tmp="/root/$(basename "$p")"
    fetch "$p" "$tmp" || return 1
    bash "$tmp" "$@"; local rc=$?
    rm -f "$tmp"
    return $rc
}
tunnel() {   # tunnel <repo path> <install path> <label>
    if [ ! -x "$2" ]; then
        fetch "$1" "$2" && chmod +x "$2" || return 1
    fi
    echo -e "${Yellow}Bubuksan ang menu ng $3. Piliin ang option 1 para mag-install / mag-reconfigure.${NC}"
    "$2"
}
need_base() {
    [ -f /etc/xray/domain ] || { echo -e "${Red}[!] Wala pang base install (/etc/xray/domain). Gamitin muna: myscript-install full${NC}"; return 1; }
}

install_comp() {
    case "$1" in
        full)       fetch setup1.sh /root/setup1.sh && exec bash /root/setup1.sh ;;
        xray)       need_base && run_script xray/ins-xray.sh ;;
        gomux)      need_base || return 1
                    if [ ! -f /etc/xray/xray.crt ] || [ ! -f /etc/xray/xray.key ]; then
                        run_script xray/get-ssl.sh "$(cat /etc/xray/domain)" || return 1
                    fi
                    run_script xray/ins-gomux.sh ;;
        slipstream) tunnel slip/slipstream-rust-deploy.sh /usr/local/bin/slipstream-rust-deploy "Slipstream" ;;
        panel)      need_base || return 1
                    fetch menu/panelsub.sh /usr/bin/panelsub && chmod +x /usr/bin/panelsub
                    run_script panel-install.sh ;;
        *) echo "Unknown component: $1"; return 1 ;;
    esac
}

if [ $# -ge 1 ]; then
    for c in "$@"; do install_comp "$c"; done
    exit 0
fi

clear
echo -e "${Blue}════════════ MYSCRIPT INSTALL ════════════${NC}"
echo " 1) Xray (vless / vmess / trojan)"
echo " 2) gomux (80/443 edge)"
echo " 3) Slipstream (DNS tunnel -> Xray)"
echo " 4) Trial panel (Xray only) + backend API"
echo " 5) FULL install / update (lahat)"
echo " 0) Cancel"
read -rp " Piliin: " pick
case "$pick" in
    1) install_comp xray ;;
    2) install_comp gomux ;;
    3) install_comp slipstream ;;
    4) install_comp panel ;;
    5) install_comp full ;;
    *) exit 0 ;;
esac
