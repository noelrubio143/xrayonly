#!/bin/bash
GREEN='\033[0;32m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
BGreen='\e[1;32m'
BYellow='\e[1;33m'
BBlue='\e[1;34m'
BPurple='\e[1;35m'
NC='\033[0m'
yl='\e[32;1m'
bl='\e[36;1m'
gl='\e[32;1m'
rd='\e[31;1m'
mg='\e[0;95m'
blu='\e[34m'
op='\e[35m'
or='\033[1;33m'
bd='\e[1m'
color1='\e[031;1m'
color2='\e[34;1m'
color3='\e[0m'
# Getting
# IP Validation
dateFromServer=$(curl -v --insecure --silent https://google.com/ 2>&1 | grep Date | sed -e 's/< Date: //')
biji=`date +"%Y-%m-%d" -d "$dateFromServer"`
#########################

red='\e[1;31m'
green='\e[1;32m'
NC='\e[0m'
green() { echo -e "\\033[32;1m${*}\\033[0m"; }
red() { echo -e "\\033[31;1m${*}\\033[0m"; }
clear

# GETTING OS INFORMATION
source /etc/os-release
Versi_OS=$VERSION
ver=$VERSION_ID
Tipe=$NAME
URL_SUPPORT=$HOME_URL
basedong=$ID

# VPS ISP INFORMATION
MYIP=$(curl -s ifconfig.me )

# COLOR VALIDATION
RED='\033[0;31m'
NC='\033[0m'
GREEN='\033[0;32m'
ORANGE='\033[0;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
LIGHT='\033[0;37m'
clear

# CHECK STATUS - systemctl is-active ang pinaka-tamang basehan
DOWN=0
svc_line() {   # $1 = label, $2 = systemd unit
    local label="$1" unit="$2" st rs stat
    st=$(systemctl is-active "$unit" 2>/dev/null)
    rs=$(systemctl show "$unit" -p Restart --value 2>/dev/null)
    case "$st" in
        active)     stat="${GREEN}Running${NC}      " ;;
        activating) stat="${ORANGE}Restarting${NC}   "; DOWN=$((DOWN+1)) ;;
        *)          stat="${RED}NOT RUNNING${NC}  "; DOWN=$((DOWN+1)) ;;
    esac
    printf " \e[1;32m%-23s\e[0m: " "$label"
    echo -e "${stat}[auto-restart: ${rs:-no}]"
}
opt_line() {   # lalabas lang kung naka-install ang unit
    [ -f "/etc/systemd/system/$2.service" ] && svc_line "$1" "$2"
}
apply_line() {   # Apply Now: auto-restart drop-ins + reboot cron
    local s miss="" ok_rs="✘" ok_cr="✘"
    for s in ssh xray gomux cron vnstat; do
        if [ -f "/etc/systemd/system/$s.service.d/restart.conf" ] || \
           [ -f "/etc/systemd/system/$s.service.d/override.conf" ]; then :; else miss="$miss $s"; fi
    done
    [ -z "$miss" ] && systemctl is-active --quiet keepalive-svc.timer && ok_rs="✔"
    grep -q '^0 4 .*reboot' /etc/cron.d/re_otm 2>/dev/null && ok_cr="✔"
    printf " \e[1;32m%-23s\e[0m: " "Apply Now"
    if [ -f /etc/myscript-apply-now ] && [ "$ok_rs$ok_cr" = "✔✔" ]; then
        echo -e "${GREEN}✔ APPLIED${NC}      [auto-restart ✔ | reboot 04:00 ✔]"
    else
        echo -e "${ORANGE}✘ HINDI pa buo${NC} [auto-restart $ok_rs | reboot 04:00 $ok_cr]"
        echo -e "                          ${ORANGE}i-run: apply-now${NC}"
    fi
}
RB=$(awk '/\/sbin\/reboot/ {printf "%02d:%02d", $2, $1}' /etc/cron.d/re_otm 2>/dev/null)

# TOTAL RAM
total_ram=` grep "MemTotal: " /proc/meminfo | awk '{ print $2}'`
totalram=$(($total_ram/1024))

# KERNEL TERBARU
kernelku=$(uname -r)

# DNS PATCH
#tipeos2=$(uname -m)
Name=$"AMBER VPN "
Exp=$"LIFETIME FREE"
# GETTING DOMAIN NAME
Domen="$(cat /etc/xray/domain)"
echo -e ""
echo -e "\e[1;33m -------------------------------------------------\e[0m"
echo -e "\e[1;34m                SENSI SYSTEM INFORMATION               \e[0m"
echo -e "\e[1;33m -------------------------------------------------\e[0m"
echo -e "\e[1;32m Hostname  \e[0m: $HOSTNAME"
echo -e "\e[1;32m OS Name   \e[0m: $Tipe"
echo -e "\e[1;32m Total RAM \e[0m: ${totalram} MB"
echo -e "\e[1;32m Public IP \e[0m: $MYIP"
echo -e "\e[1;32m Domain    \e[0m: $Domen"
echo -e "\e[1;33m -------------------------------------------------\e[0m"
echo -e "\e[1;34m             SENSI SUBSCRIPTION INFORMATION            \e[0m"
echo -e "\e[1;33m -------------------------------------------------\e[0m"
echo -e "\e[1;32m Client Name \e[0m: $Name"
echo -e "\e[1;32m Exp Script  \e[0m: $Exp"
echo -e "\e[1;32m Version     \e[0m: 1.0"
echo -e "\e[1;33m -------------------------------------------------\e[0m"
echo -e "\e[1;34m               SENSI SERVICE INFORMATION               \e[0m"
echo -e "\e[1;33m -------------------------------------------------\e[0m"
svc_line "XRAY (Vless/Vmess/Tr)" xray
svc_line "gomux (80/443 edge)"  gomux
opt_line "Slipstream (all)"     slipstream-rust-all
opt_line "Trial portal"         trial-portal
svc_line "Crons"                cron
svc_line "Vnstat"               vnstat
apply_line
echo -e "\e[1;33m -------------------------------------------------\e[0m"
if [ "$DOWN" -eq 0 ]; then
    echo -e " ${GREEN}LAHAT NG SERBISYO AY TUMATAKBO${NC}"
else
    echo -e " ${RED}$DOWN serbisyo ang HINDI tumatakbo${NC}"
    echo -e " Tingnan: journalctl -u <service> -e"
fi
echo -e " Auto reboot : ${RB:-wala} (araw-araw)"
echo -e " Uptime      : $(uptime -p)"
echo -e "\e[1;33m -------------------------------------------------\e[0m"
echo -e "\e[1;34m                  https://t.me/AMBER1432                 \e[0m"
echo -e "\e[1;33m -------------------------------------------------\e[0m"
echo ""
read -n 1 -s -r -p "Press any key to back on menu"
menu

