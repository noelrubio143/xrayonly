#!/bin/bash
# Install aaa-main

# Colors
Red='\e[1;31m'
Green='\e[1;32m'
Yellow='\e[1;33m'
Blue='\e[1;34m'
NC='\e[0m'

# Locale
export LANG=C.UTF-8

# ===== PUBLIC REPO: walang token na kailangan =====
# (Kung may GH_TOKEN o /etc/myscript.token pa rin, gagamitin ito; hindi required.)
mkdir -p /usr/local/lib
if ! curl -fsSL https://raw.githubusercontent.com/noelrubio143/xrayonly/main/ghget.sh -o /usr/local/lib/ghget.sh; then
    echo -e "${Red}[!] Hindi ma-access ang repo (walang internet o mali ang repo name).${NC}"
    exit 1
fi
. /usr/local/lib/ghget.sh
# ======================================

# ===== BACKUP ng orihinal na system files (isang beses lang) =====
# Ginagamit ng myscript-uninstall para ibalik ang timezone at iptables
# sa estado bago ang install.
BK=/root/myscript-backup
if [ ! -f "$BK/.done" ]; then
    mkdir -p "$BK"; chmod 700 "$BK"
    for f in /etc/fstab; do
        n="$BK/$(echo "$f" | tr / _)"
        if [ -e "$f" ] || [ -L "$f" ]; then cp -a "$f" "$n"; else touch "$n.absent"; fi
    done
    readlink -f /etc/localtime > "$BK/localtime.target" 2>/dev/null
    if command -v iptables-save >/dev/null 2>&1 && iptables-save > "$BK/iptables.rules.tmp" 2>/dev/null && [ -s "$BK/iptables.rules.tmp" ]; then
        mv "$BK/iptables.rules.tmp" "$BK/iptables.rules"
    else
        rm -f "$BK/iptables.rules.tmp"
        # walang iptables dati: ang "orihinal" ay accept-all
        printf '*filter\n:INPUT ACCEPT [0:0]\n:FORWARD ACCEPT [0:0]\n:OUTPUT ACCEPT [0:0]\nCOMMIT\n*nat\n:PREROUTING ACCEPT [0:0]\n:INPUT ACCEPT [0:0]\n:OUTPUT ACCEPT [0:0]\n:POSTROUTING ACCEPT [0:0]\nCOMMIT\n' > "$BK/iptables.rules"
    fi
    dpkg-query -W -f='${Package}\n' 2>/dev/null | sort > "$BK/packages.before"
    touch "$BK/.done"
fi

# ===== Mga command:  myscript-uninstall  /  myscript-install =====
gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/uninstall.sh /usr/local/bin/myscript-uninstall \
    && sed -i 's/\r$//' /usr/local/bin/myscript-uninstall && chmod +x /usr/local/bin/myscript-uninstall
gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/install.sh /usr/local/bin/myscript-install \
    && sed -i 's/\r$//' /usr/local/bin/myscript-install && chmod +x /usr/local/bin/myscript-install
gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/update.sh /usr/local/bin/myscript-update \
    && sed -i 's/\r$//' /usr/local/bin/myscript-update && chmod +x /usr/local/bin/myscript-update
# ======================================
export LC_ALL=C.UTF-8

# Ensure the script is run as root
if [ "${EUID}" -ne 0 ]; then
    echo -e "${Red}You need to run this script as root${NC}"
    sleep 5
    exit 1
fi

# Check virtualization -- OpenVZ containers are missing capabilities
# (TUN/TAP, some netfilter modules) that this stack depends on.
if [ "$(systemd-detect-virt)" == "openvz" ]; then
    echo -e "${Red}OpenVZ is not supported${NC}"
    sleep 5
    exit 1
fi

# ===== PANEL_SECRET (subscriber gate ng trial panel) =====
# Itatanong dito sa simula para tuloy-tuloy na ang install pagkatapos. Pwede ring ilagay na sa command:
#   export PANEL_SECRET=...  -> hindi na magtatanong.
if [ -z "${PANEL_SECRET:-}" ] && [ -t 0 ]; then
    read -rp "PANEL_SECRET (kapareho ng sa Vercel, Enter = laktawan): " PANEL_SECRET
fi
PANEL_SECRET=$(printf '%s' "${PANEL_SECRET:-}" | tr -d '[:space:]')
if [ -n "$PANEL_SECRET" ] && ! printf '%s' "$PANEL_SECRET" | grep -qE '^[A-Za-z0-9._-]{24,}$'; then
    echo -e "${Yellow}[!] Maling PANEL_SECRET (24+ characters, letters/numbers/. _ - lang). Nilaktawan - i-type ang panelsub pagkatapos.${NC}"
    PANEL_SECRET=""
fi
export PANEL_SECRET
# =========================================================

# Swap muna bago ang lahat ng install (pinakauna) -- para may swap na habang
# nagko-compile ng gomux sa maliit na RAM (hal. 700 MB). Permanente (naka-fstab).
# Nasa ilalim ito ng BACKUP block kaya buo pa ang orihinal na fstab sa backup.
echo -e "${Blue}Setting up swap...${NC}"
gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/swap.sh /root/swap.sh \
    && sed -i 's/\r$//' /root/swap.sh && bash /root/swap.sh \
    || echo -e "${Yellow}[!] Hindi nagawa ang swap, itutuloy pa rin ang install.${NC}"
rm -f /root/swap.sh

# Prevent apt/dpkg from ever popping an interactive prompt (tzdata,
# config-file conflicts, needrestart's "which services to restart?"
# checklist, etc.) - without this, installs can silently hang forever
# waiting for input that never comes, since output is redirected away.
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
export NEEDRESTART_SUSPEND=1
echo 'APT::Get::Assume-Yes "true";' > /etc/apt/apt.conf.d/90assumeyes
if [ -d /etc/needrestart ]; then
    mkdir -p /etc/needrestart/conf.d
    echo "\$nrconf{restart} = 'a';" > /etc/needrestart/conf.d/99-noninteractive.conf
fi

# Create the domain/scdomain files up front -- some of the scripts called
# later (ins-xray.sh, add-ws.sh, add-vless.sh, add-tr.sh) read or check
# for these on startup, so they need to exist (even empty) before those
# scripts run, not just by the time the domain is actually known.
mkdir -p /etc/xray /etc/v2ray
touch /etc/xray/domain /etc/v2ray/domain /etc/xray/scdomain /etc/v2ray/scdomain

# Install dependencies
echo -e "${Blue}Installing dependencies...${NC}"
apt-get update
apt-get install -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" software-properties-common wget curl git dos2unix

# Walang domain: ang public IP ng VPS ang gagamitin at self-signed ang certificate.
# (Hindi trusted -- sa client i-on ang allowInsecure / skip-cert-verify o i-pin ang fingerprint.)
echo -e "${Blue}Getting VPS IP...${NC}"
dom="$(wget -qO- ipv4.icanhazip.com 2>/dev/null | tr -d '[:space:]')"
if ! [[ "$dom" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    dom="$(curl -s4 --max-time 10 ifconfig.me 2>/dev/null | tr -d '[:space:]')"
fi
if ! [[ "$dom" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo -e "${Red}Hindi makuha ang IP ng VPS.${NC}"
    exit 1
fi
echo -e "IP: $dom"
mkdir -p /var/lib
echo "IP=$dom" > /var/lib/ipvps.conf
echo "$dom" > /root/scdomain
echo "$dom" > /etc/xray/scdomain
echo "$dom" > /etc/xray/domain
echo "$dom" > /etc/v2ray/domain
echo "$dom" > /root/domain

# Install base (packages, menu commands, slipstream script, cron)
echo -e "${Blue}Installing base...${NC}"
gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/base/base.sh base.sh
dos2unix base.sh
bash base.sh

# Install Xray
echo -e "${Blue}Installing Xray...${NC}"
gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/xray/ins-xray.sh ins-xray.sh
dos2unix ins-xray.sh
bash ins-xray.sh

# Self-signed certificate para sa IP (/etc/xray/xray.crt + xray.key)
echo -e "${Blue}Creating self-signed certificate for $dom...${NC}"
gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/xray/get-ssl.sh get-ssl.sh
dos2unix get-ssl.sh
if ! bash get-ssl.sh "$dom"; then
    echo -e "${Red}[!] Hindi nakuha ang certificate para sa $dom.${NC}"
    echo -e "${Red}    I-run ulit: bash setup1.sh${NC}"
    exit 1
fi
rm -f get-ssl.sh

# Install gomux edge layer (80/443 multiplexer -> Xray paths)
echo -e "${Blue}Installing gomux edge layer...${NC}"
gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/xray/ins-gomux.sh ins-gomux.sh
dos2unix ins-gomux.sh
bash ins-gomux.sh

# ===== Trial panel + panelsub (Xray only, kasama na sa full install) =====
echo -e "${Blue}Installing trial panel + panelsub...${NC}"
if gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/menu/panelsub.sh /usr/bin/panelsub \
    && sed -i 's/\r$//' /usr/bin/panelsub && chmod +x /usr/bin/panelsub; then
    :
else
    echo -e "${Yellow}[!] Hindi na-download ang panelsub. Mamaya: myscript-update${NC}"
fi
if gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/panel-install.sh /root/panel-install.sh \
    && sed -i 's/\r$//' /root/panel-install.sh; then
    bash /root/panel-install.sh \
        || echo -e "${Yellow}[!] Hindi na-install ang trial panel. Mamaya: myscript-install panel${NC}"
else
    echo -e "${Yellow}[!] Hindi na-download ang panel-install.sh. Mamaya: myscript-install panel${NC}"
fi
rm -f /root/panel-install.sh
# ===============================================================

# ===== APPLY NOW (awtomatiko) =====
# Auto-restart (Restart=always) ng lahat ng service at reboot 4AM. Dito na ito ina-apply kaya hindi na kailangang i-run nang manual.
# Naka-install din bilang `apply-now` para pwedeng i-run ulit kahit kailan.
# Lalabas ang status nito sa menu > Running ("Apply Now").
echo -e "${Blue}Applying auto-restart (apply-now)...${NC}"
if gh_get https://raw.githubusercontent.com/noelrubio143/xrayonly/main/apply-now.sh /usr/local/bin/apply-now \
    && sed -i 's/\r$//' /usr/local/bin/apply-now && chmod +x /usr/local/bin/apply-now; then
    bash /usr/local/bin/apply-now \
        || echo -e "${Yellow}[!] May error ang apply-now. I-run ulit pagkatapos ng reboot: apply-now${NC}"
else
    echo -e "${Yellow}[!] Hindi na-download ang apply-now.sh. I-run ulit mamaya: myscript-install full${NC}"
fi
# ===================================

# Slipstream is intentionally NOT configured here: base.sh already put the script at
# /usr/local/bin/slipstream-rust-deploy. Open it from the menu (Menu > 4) and choose
# option 1 to set the domain (it needs interactive input).

# Setup environment
ln -fs /usr/share/zoneinfo/Asia/Jakarta /etc/localtime

# FINAL VERIFICATION (BEFORE REBOOT)
echo ""
echo "════════════════════════════════════════"
echo "  FINAL SERVICE VERIFICATION"
echo "════════════════════════════════════════"
sleep 2

# Check Xray
systemctl is-active --quiet xray && echo "✓ Xray: OK" || echo "✗ Xray: FAILED"

# Check gomux edge
systemctl is-active --quiet gomux && echo "✓ gomux: OK" || echo "✗ gomux: FAILED"

# Check trial panel + subscriber gate
systemctl is-active --quiet trial-portal && echo "✓ Trial panel: OK" || echo "✗ Trial panel: FAILED (i-run: myscript-install panel)"
grep -q '^PANEL_SECRET=' /etc/trial-portal.secret 2>/dev/null && echo "✓ Subscriber gate: ON" || echo "✗ Subscriber gate: OFF (i-type: panelsub)"

# Check Apply Now (auto-restart / reboot 4AM)
[ -f /etc/myscript-apply-now ] && echo "✓ Apply Now: OK" || echo "✗ Apply Now: HINDI na-apply (i-run: apply-now)"

echo ""
echo -e "${Green}✓ Installation complete!${NC}"
echo ""

# Cleanup and reboot
rm -f /root/panel-install.sh /root/setup1.sh /root/base.sh /root/ins-xray.sh /root/ins-gomux.sh /root/get-ssl.sh
echo "All services configured. Auto reboot in 10 seconds..."
sleep 10
reboot
