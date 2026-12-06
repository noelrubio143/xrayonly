#!/bin/bash
###############################################################################
# myscript-update  -  auto-update ng mga file ng MYSCRIPT sa VPS
#
#   myscript-update              i-download at i-install ang BAGO at BINAGONG file
#   myscript-update --dry-run    ipakita lang ang gagawin, walang babaguhin
#
# Kinukuha nito ang listahan ng lahat ng file sa repo (GitHub API), kaya kapag
# may bago kang inilagay sa repo, kusa itong ma-i-install. Walang kailangang
# baguhin sa command o sa script na ito.
#
# Saan ilalagay ang bawat file (convention):
#   menu/*.sh                       -> /usr/bin/<pangalan na walang .sh>
#   xray/add-*, del-*, view-*.sh    -> /usr/bin/<pangalan>
#   slip/ deploy                    -> /usr/local/bin/<pangalan ng tunnel script>
#   install.sh / uninstall.sh / update.sh / apply-now.sh / ghget.sh
#                                   -> myscript-install / myscript-uninstall /
#                                      myscript-update / apply-now / ghget.sh
# Hindi ginagalaw (install-only o config): setup1.sh, swap.sh, ins-*.sh,
# panel-install.sh, server.py, panel.html, index.html, servers.json, base/, README, atbp.
#
# Para sa file na hindi pasok sa convention, gumawa ng `update.map` sa root ng
# repo. Isang linya bawat file:   <path sa repo>  <destination>  [mode]
# Para laktawan ang isang file:   <path sa repo>  -
# (Ang update.map ang nangingibabaw sa convention.)
###############################################################################
Red='\e[1;31m'; Green='\e[1;32m'; Yellow='\e[1;33m'; Blue='\e[1;34m'; NC='\e[0m'

DRY=0
case "${1:-}" in
    --dry-run|-n) DRY=1 ;;
    "" ) ;;
    *) echo "Gamitin: myscript-update [--dry-run]"; exit 1 ;;
esac

# DESTDIR ay para lang sa pagsubok (inilalagay ang mga file sa ilalim ng folder na iyon)
DESTDIR="${DESTDIR:-}"
[ -n "$DESTDIR" ] || [ "$(id -u)" -eq 0 ] || { echo -e "${Red}Run as root${NC}"; exit 1; }

GHGET_LIB="${GHGET_LIB:-/usr/local/lib/ghget.sh}"
# shellcheck disable=SC1090
. "$GHGET_LIB" 2>/dev/null || { echo -e "${Red}Wala ang $GHGET_LIB - gamitin ang install command sa README.${NC}"; exit 1; }

REPO="${GH_REPO:-noelrubio143/xrayonly}"
BRANCH="${MYSCRIPT_BRANCH:-main}"
RAW="https://raw.githubusercontent.com/${REPO}/${BRANCH}"
API="https://api.github.com/repos/${REPO}/git/trees/${BRANCH}?recursive=1"

command -v python3 >/dev/null 2>&1 || apt-get install -y -qq python3 >/dev/null 2>&1
command -v python3 >/dev/null 2>&1 || { echo -e "${Red}Kailangan ng python3.${NC}"; exit 1; }

# ---------------------------------------------------------------- listahan ng file sa repo
echo -e "${Blue}Kinukuha ang listahan ng file sa repo...${NC}"
AUTH=(); [ -n "${GH_TOKEN:-}" ] && AUTH=(-H "Authorization: token ${GH_TOKEN}")
tree_json="$(curl -fsSL "${AUTH[@]}" -H "Accept: application/vnd.github+json" "$API")" \
    || { echo -e "${Red}[!] Hindi makuha ang listahan ng file (walang net, o naubos ang limit ng GitHub API - subukan ulit mamaya).${NC}"; exit 1; }

paths="$(printf '%s' "$tree_json" | python3 -c '
import sys, json
d = json.load(sys.stdin)
if d.get("truncated"):
    sys.stderr.write("TRUNCATED\n")
for e in d.get("tree", []):
    if e.get("type") == "blob":
        print(e["path"])
' 2>/tmp/myscript-update.err)" || { echo -e "${Red}[!] Hindi mabasa ang sagot ng GitHub.${NC}"; rm -f /tmp/myscript-update.err; exit 1; }
if grep -q TRUNCATED /tmp/myscript-update.err 2>/dev/null; then
    echo -e "${Yellow}[!] Masyadong malaki ang repo; hindi buo ang listahan.${NC}"
fi
rm -f /tmp/myscript-update.err
[ -n "$paths" ] || { echo -e "${Red}[!] Walang nakuhang file sa repo.${NC}"; exit 1; }

# ---------------------------------------------------------------- update.map (opsyonal)
declare -A MAP_DEST MAP_MODE
map_tmp="$(mktemp)"
if printf '%s\n' "$paths" | grep -qx 'update.map' && gh_get "$RAW/update.map" "$map_tmp" 2>/dev/null; then
    sed -i 's/\r$//' "$map_tmp"
    while read -r m_src m_dest m_mode _; do
        case "$m_src" in ""|\#*) continue ;; esac
        [ -n "$m_dest" ] || continue
        MAP_DEST["$m_src"]="$m_dest"
        MAP_MODE["$m_src"]="${m_mode:-}"
    done < "$map_tmp"
fi
rm -f "$map_tmp"

# ---------------------------------------------------------------- saan ilalagay ang file
# Output: "<dest> <mode>"  (walang output = laktawan)
dest_for() {
    local p="$1" base name
    base="$(basename "$p")"; name="${base%.sh}"

    if [ -n "${MAP_DEST[$p]+x}" ]; then
        [ "${MAP_DEST[$p]}" = "-" ] && return 0
        echo "${MAP_DEST[$p]} ${MAP_MODE[$p]:-755}"
        return 0
    fi

    case "$p" in
        ghget.sh)                        echo "/usr/local/lib/ghget.sh 644"; return ;;
        install.sh)                      echo "/usr/local/bin/myscript-install 755"; return ;;
        uninstall.sh)                    echo "/usr/local/bin/myscript-uninstall 755"; return ;;
        update.sh)                       echo "/usr/local/bin/myscript-update 755"; return ;;
        apply-now.sh)                    echo "/usr/local/bin/apply-now 755"; return ;;
        slip/slipstream-rust-deploy.sh)  echo "/usr/local/bin/slipstream-rust-deploy 755"; return ;;
        xray/get-ssl.sh)                 echo "/usr/bin/m-ssl 755"; return ;;
        base/base.sh)                    return ;;
    esac

    # mga file na install-only: huwag i-install bilang command
    case "$base" in
        ins-*|setup*|*-install.sh|swap.sh|get-ssl.sh) return ;;
    esac

    # convention para sa mga bagong command
    case "$p" in
        menu/*.sh)
            [ "$(dirname "$p")" = "menu" ] || return
            echo "/usr/bin/$name 755" ;;
        xray/add-*.sh|xray/del-*.sh|xray/view-*.sh)
            [ "$(dirname "$p")" = "xray" ] || return
            echo "/usr/bin/$name 755" ;;
    esac
    return 0
}

# ---------------------------------------------------------------- i-install ang isang file
n_new=0; n_upd=0; n_same=0; n_fail=0; n_skip=0
CHANGED=()

process() {
    local src="$1" dest="$2" mode="$3" tmp real
    case "$dest" in /*) ;; *) echo -e "${Yellow}[skip] $src: hindi absolute ang destination ($dest)${NC}"; n_skip=$((n_skip+1)); return ;; esac
    case "$dest" in *..*) echo -e "${Yellow}[skip] $src: maling destination ($dest)${NC}"; n_skip=$((n_skip+1)); return ;; esac
    real="${DESTDIR}${dest}"

    # huwag galawin ang file na pag-aari ng isang system package (hal. may sariling `menu` ang distro)
    if [ -z "$DESTDIR" ] && [ -e "$dest" ] && command -v dpkg >/dev/null 2>&1 && dpkg -S "$dest" >/dev/null 2>&1; then
        echo -e "${Yellow}[skip] $src: ang $dest ay galing sa system package, hindi ginalaw${NC}"
        n_skip=$((n_skip+1)); return
    fi

    tmp="$(mktemp)"
    if ! gh_get "$RAW/$src" "$tmp"; then
        echo -e "${Red}[fail] $src: hindi ma-download${NC}"
        rm -f "$tmp"; n_fail=$((n_fail+1)); return
    fi
    sed -i 's/\r$//' "$tmp"
    if [ ! -s "$tmp" ]; then
        echo -e "${Red}[fail] $src: walang laman${NC}"
        rm -f "$tmp"; n_fail=$((n_fail+1)); return
    fi
    case "$src" in
        *.sh) if ! bash -n "$tmp" 2>/dev/null; then
                  echo -e "${Red}[fail] $src: may syntax error, hindi ini-install${NC}"
                  rm -f "$tmp"; n_fail=$((n_fail+1)); return
              fi ;;
    esac

    if [ -f "$real" ] && cmp -s "$tmp" "$real"; then
        rm -f "$tmp"; n_same=$((n_same+1)); return
    fi

    local label="UPD"; [ -e "$real" ] || label="NEW"
    if [ "$DRY" = 1 ]; then
        echo -e "${Yellow}[$label] $src -> $dest (dry-run)${NC}"
    else
        if install -D -m "$mode" "$tmp" "$real"; then
            echo -e "${Green}[$label] $src -> $dest${NC}"
        else
            echo -e "${Red}[fail] $src: hindi mailagay sa $dest${NC}"
            rm -f "$tmp"; n_fail=$((n_fail+1)); return
        fi
    fi
    rm -f "$tmp"
    [ "$label" = "NEW" ] && n_new=$((n_new+1)) || n_upd=$((n_upd+1))
    CHANGED+=("$src")
}

# ---------------------------------------------------------------- takbo
echo -e "${Blue}Sinusuri ang mga file...${NC}"
self=""
while IFS= read -r p; do
    [ -n "$p" ] || continue
    out="$(dest_for "$p")"
    if [ -z "$out" ]; then n_skip=$((n_skip+1)); continue; fi
    dest="${out% *}"; mode="${out##* }"
    # ang update.sh mismo ang huli, para hindi maputol ang tumatakbo
    if [ "$p" = "update.sh" ]; then self="$dest $mode"; continue; fi
    process "$p" "$dest" "$mode"
done <<< "$paths"
if [ -n "$self" ]; then process "update.sh" "${self% *}" "${self##* }"; fi

[ "$DRY" = 1 ] || { [ -z "$DESTDIR" ] && systemctl daemon-reload >/dev/null 2>&1; true; }

echo
echo -e "${Blue}Tapos na:${NC} bago=${n_new} binago=${n_upd} walang pagbabago=${n_same} hindi ginalaw=${n_skip} pumalya=${n_fail}"

# ---------------------------------------------------------------- mga paalala
hint=0
for f in "${CHANGED[@]}"; do
    case "$f" in
        slip/*) hint=1 ;;
    esac
done
if [ "$hint" = 1 ] && [ "$DRY" = 0 ]; then
    echo -e "${Yellow}Nabago ang tunnel script. Para ma-apply sa naka-install nang instance, buksan ang menu at piliin ulit ang instance (Install/Reconfigure):${NC}"
    echo "  slipstream-rust-deploy"
fi
for f in "${CHANGED[@]}"; do
    [ "$f" = "apply-now.sh" ] && [ "$DRY" = 0 ] && echo -e "${Yellow}Nabago ang apply-now. I-run kung gusto mong ma-apply: apply-now${NC}"
done
[ "$n_fail" -eq 0 ] || exit 1
exit 0
