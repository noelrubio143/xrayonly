# ghget.sh - downloader para sa repo noelrubio143/xrayonly (public; ang token ay optional)
# Gamitin:  . /usr/local/lib/ghget.sh ; gh_get URL [OUTPUT_FILE]
# - raw.githubusercontent.com/noelrubio143/xrayonly/...  -> may token
# - github.com/noelrubio143/xrayonly/releases/download/.. -> sa API (may token)
# - ibang URL (hal. public repo ng iba) -> walang token (hindi nilalabas ang token)
# Ang token ay galing sa $GH_TOKEN o sa /etc/myscript.token

GH_REPO="noelrubio143/xrayonly"
if [ -z "${GH_TOKEN:-}" ] && [ -r /etc/myscript.token ]; then
    GH_TOKEN="$(tr -d ' \r\n' < /etc/myscript.token)"
fi
export GH_TOKEN

gh_get() {
    local url="$1" out="${2:-}"
    local rawp="https://raw.githubusercontent.com/${GH_REPO}/"
    local relp="https://github.com/${GH_REPO}/releases/download/"
    local auth=()
    [ -n "${GH_TOKEN:-}" ] && auth=(-H "Authorization: token ${GH_TOKEN}")

    if [ -n "${GH_TOKEN:-}" ] && [[ "$url" == "$rawp"* ]]; then
        curl -fsSL "${auth[@]}" "$url" ${out:+-o "$out"}
        return $?
    fi

    if [ -n "${GH_TOKEN:-}" ] && [[ "$url" == "$relp"* ]]; then
        command -v python3 >/dev/null 2>&1 || apt-get install -y -qq python3 >/dev/null 2>&1
        local rest="${url#$relp}" tag name id
        tag="${rest%%/*}"; name="${rest#*/}"
        id="$(curl -fsSL "${auth[@]}" -H "Accept: application/vnd.github+json" \
              "https://api.github.com/repos/${GH_REPO}/releases/tags/${tag}" \
              | python3 -c 'import sys,json
n=sys.argv[1]
d=json.load(sys.stdin)
print(next((str(a["id"]) for a in d.get("assets",[]) if a.get("name")==n),""))' "$name")" || return 1
        [ -n "$id" ] || return 1
        curl -fsSL "${auth[@]}" -H "Accept: application/octet-stream" \
            "https://api.github.com/repos/${GH_REPO}/releases/assets/${id}" ${out:+-o "$out"}
        return $?
    fi

    curl -fsSL "$url" ${out:+-o "$out"}
}
