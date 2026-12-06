#!/usr/bin/env python3
"""Public trial portal for xrayonly (Xray + gomux + Slipstream). Runs on 0.0.0.0:8090. Run as root.
Same panel / same backend API as the MYSCRIPT portal, but ONLY Xray accounts (VLESS / VMess / Trojan, WS and XHTTP).
Writes accounts in the SAME format as add-ws.sh / add-vless.sh / add-tr.sh (+ the xhttp ones),
so they show up in (and can be deleted from) your menu.

Backend (Vercel) endpoints kept 1:1 with MYSCRIPT:
  GET  /?t=TOKEN        subscriber gate (PANEL_SECRET)       GET  /api/online   public online counter
  POST /api/lease       per-device leased Xray account (ECDH + AES-GCM reply)"""
import base64, hashlib, hmac, json, os, re, secrets, threading, time, uuid as uuidlib
from datetime import datetime
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlsplit, parse_qs

BIND, PORT = os.environ.get("BIND", "127.0.0.1"), int(os.environ.get("PORT", 8090))
# Extra names/IPs a lease token may be issued for (comma separated). Normally not needed: the VPS public IP is auto-detected.
LEASE_HOSTS = [x.strip().lower() for x in os.environ.get("LEASE_HOSTS", "").split(",") if x.strip()]
RELAY_PER_IP_MIN = int(os.environ.get("RELAY_PER_IP_MIN", 30))   # /api/account-token relay: requests per minute per client IP; 0 = off
DB_FILE = os.environ.get("DB_FILE", "/var/lib/trial-portal/db.json")
XRAY_CONF = os.environ.get("XRAY_CONF", "/etc/xray/config.json")
DOMAIN_FILE = os.environ.get("DOMAIN_FILE", "/etc/xray/domain")
TRIAL_HOURS = int(os.environ.get("TRIAL_HOURS", 72))  # 3 days
MAX_ACTIVE = int(os.environ.get("MAX_ACTIVE", 0))            # 0 = unlimited
PER_IP_LIMIT = int(os.environ.get("PER_IP_LIMIT", 0))          # 0 = unlimited; else trials per IP ...
IP_WINDOW_H = int(os.environ.get("IP_WINDOW_H", 72))             # ... per this many hours
IPVPS_FILE = os.environ.get("IPVPS_FILE", "/var/lib/ipvps.conf")
SLIP_CONF = os.environ.get("SLIP_CONF", "/etc/slipstream-rust/slipstream-rust-all.conf")
DRY = os.environ.get("DRY_RUN") == "1"  # test mode: no systemctl
HERE = os.path.dirname(os.path.abspath(__file__))
lock = threading.Lock()
RATE_PER_MIN = int(os.environ.get("RATE_PER_MIN", 20))  # global anti-flood (bots); 0 = off
recent = []
L = "━" * 35

# ---------- Max logins per account (Xray) ----------
# Xray has no way to kick one connection, so if the distinct Xray IPs of an account stay over the limit for
# XRAY_STRIKES checks in a row, the whole account is deleted (same path as expiry/delete).
MAX_LOGINS = int(os.environ.get("MAX_LOGINS", 4))               # 0 = off
LIMIT_EVERY = int(os.environ.get("LIMIT_EVERY", 20))            # seconds between checks
XRAY_ACCESS_LOG = os.environ.get("XRAY_ACCESS_LOG", "/var/log/xray/access.log")
XRAY_WINDOW = int(os.environ.get("XRAY_WINDOW", 180))           # an IP counts as "online" if seen this recently
XRAY_STRIKES = int(os.environ.get("XRAY_STRIKES", 3))

# ---------- Per-device leased accounts (POST /api/lease) ----------
# The app never stores an account. It gets a 5-minute token from the backend (/api/account-token), sends it here,
# and gets back ONE short-lived Xray account (same UUID on every installed inbound) for that device. Renewing replaces the previous one.
# The reply is encrypted for the one-time key of the app (ECDH + AES-GCM), so plain HTTP on this port is fine.
# Needs PANEL_SECRET (same as the backend) and python3-cryptography.
# NOTE: "password" is still returned (random, unused by Xray) so the app / backend contract is the same as MYSCRIPT.
LEASE_HOURS = float(os.environ.get("LEASE_HOURS", 1))                 # life of one account
LEASE_GRACE_MIN = float(os.environ.get("LEASE_GRACE_MIN", 10))        # the previous account stays this long after a renew (app reconnects meanwhile)
LEASE_MIN_GAP = int(os.environ.get("LEASE_MIN_GAP", 30))              # seconds: a repeat request inside this gap gets the SAME account back (lost reply / retry)
LEASE_MAX_ACTIVE = int(os.environ.get("LEASE_MAX_ACTIVE", 500))       # devices with a live lease at once; 0 = unlimited
LEASE_RATE_PER_MIN = int(os.environ.get("LEASE_RATE_PER_MIN", 120))   # global anti-flood for /api/lease; 0 = off
LEASE_MAX_LOGINS = int(os.environ.get("LEASE_MAX_LOGINS", 1))         # logins (distinct Xray IPs) allowed on ONE leased account; 0 = no limit
LEASE_STRIKES = int(os.environ.get("LEASE_STRIKES", 3))               # checks (LIMIT_EVERY s each) in a row over the limit -> the leased account is deleted at once (the app then asks for a new one)
LEASE_PREFIX = "dv"                                                   # account names: dv<10 hex of the device>a|b (a/b alternate on every renew)
lease_recent = []
try:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    from cryptography.hazmat.primitives.kdf.hkdf import HKDF
    HAVE_CRYPTO = True
except Exception:
    HAVE_CRYPTO = False

# ---------- Subscriber gate ----------
# The AMBER app asks the backend for a short-lived one-time token (signed with PANEL_SECRET) and opens
# http://host:PORT/?t=TOKEN. We verify it, set a session cookie and redirect. No valid cookie = 403.
# Empty PANEL_SECRET = gate OFF (old behaviour).
PANEL_SECRET = os.environ.get("PANEL_SECRET", "").strip()
SESS_FILE = os.environ.get("SESS_FILE", "/var/lib/trial-portal/sess.json")
SESSION_MAX_MIN = float(os.environ.get("SESSION_MAX_MIN", 1))   # 1 minute lang ang session
SESSION_MAX_H = SESSION_MAX_MIN / 60.0
# Live subscription re-check: every request with a session cookie is verified against the backend
# (cached 60s). Set BACKEND_URL (env) or put the URL in /etc/trial-portal.backend, e.g. https://xxxx.vercel.app
def _backend_url():
    u = os.environ.get("BACKEND_URL", "").strip()
    if not u:
        try: u = open("/etc/trial-portal.backend").read().strip()
        except Exception: u = ""
    return u.rstrip("/")
BACKEND_URL = _backend_url()
_subcache = {}
def backend_active(uid):
    """True only if the backend says this user's subscription is active RIGHT NOW."""
    if not BACKEND_URL: return True            # no backend configured -> old behaviour
    if not re.fullmatch(r"[A-Za-z0-9-]{8,64}", str(uid)): return False
    now = time.time(); c = _subcache.get(uid)
    if c and now - c[1] < 60: return c[0]
    try:
        import urllib.request
        with urllib.request.urlopen(BACKEND_URL + "/user-status/" + uid, timeout=4) as r:
            ok = bool(json.load(r).get("active"))
    except Exception as ex:
        why("backend check failed: %r" % ex)
        return c[0] if c else False             # backend down: keep last known answer, else deny
    _subcache[uid] = (ok, now)
    if not ok: why("subscription not active for %s" % uid[:8])
    return ok
sess_lock = threading.Lock()
relay_lock = threading.Lock(); relay_hits = {}
DENY_HTML = ("<!DOCTYPE html><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'>"
             "<title>Subscribers only</title><body style='font-family:system-ui;background:#0f1115;color:#f2f2f2;"
             "display:flex;min-height:100vh;align-items:center;justify-content:center;text-align:center;padding:24px'>"
             "<div><h2>Subscribers only</h2><p>Buksan ang panel na ito mula sa AMBER app (Panel button).<br>"
             "Open this panel from the AMBER app.</p></div>")

def b64u(b): return base64.urlsafe_b64encode(b).decode().rstrip("=")
def unb64u(s): return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
def sign(p): return b64u(hmac.new(PANEL_SECRET.encode(), p.encode(), hashlib.sha256).digest())
def pack(obj):
    p = b64u(json.dumps(obj, separators=(",", ":")).encode()); return p + "." + sign(p)
def unpack(tok):
    try:
        p, sg = tok.split(".")
        if not hmac.compare_digest(sg, sign(p)): return None
        d = json.loads(unb64u(p)); return d if isinstance(d, dict) else None
    except Exception: return None

def sess_load():
    try: return json.load(open(SESS_FILE))
    except Exception: return {"sid": {}, "used": {}}

def sess_save(s):
    os.makedirs(os.path.dirname(SESS_FILE), mode=0o700, exist_ok=True)
    json.dump(s, open(SESS_FILE, "w")); os.chmod(SESS_FILE, 0o600)

def ts(v):
    """Tolerant timestamp -> epoch seconds. Accepts seconds, milliseconds, numeric strings or ISO-8601 strings."""
    if isinstance(v, (int, float)) or (isinstance(v, str) and re.fullmatch(r"\d+(\.\d+)?", v.strip())):
        x = float(v); return x / 1000.0 if x > 1e11 else x
    from datetime import timezone
    t = str(v).strip().replace("Z", "+00:00")
    d = datetime.fromisoformat(t)
    if d.tzinfo is None: d = d.replace(tzinfo=timezone.utc)
    return d.timestamp()

def why(msg):
    print("[gate] denied: " + msg, flush=True)   # visible with: journalctl -u trial-portal -e

def redeem(tok):
    """Valid one-time token -> (session cookie value, seconds) or None. Newest session per subscriber wins."""
    d = unpack(tok); now = time.time()
    try:
        if not d: why("bad signature (PANEL_SECRET differs from the backend) or malformed token"); return None
        if d.get("a") != "panel" or not d.get("d") or not d.get("n"): why("token missing a/d/n fields: %s" % sorted(d.keys())); return None
        if ts(d["e"]) < now: why("token expired (or server clock is off)"); return None
        exp = now + SESSION_MAX_H * 3600
        if d.get("se"): exp = min(exp, ts(d["se"]))
        if exp <= now: why("subscription expiry already passed: se=%r" % d.get("se")); return None
        with sess_lock:
            s = sess_load()
            s["used"] = {n: e for n, e in s["used"].items() if ts(e) > now}
            if d["n"] in s["used"]: why("token already used (one-time)"); return None
            s["used"][d["n"]] = d["e"]
            s["sid"] = {k: v for k, v in s["sid"].items() if v[1] > now}
            sid = secrets.token_urlsafe(12); s["sid"][d["d"]] = [sid, exp]
            sess_save(s)
        return pack({"a": "sess", "d": d["d"], "s": sid, "e": int(exp)}), int(exp - now)
    except Exception as ex:
        why("exception %r (se=%r e=%r)" % (ex, (d or {}).get("se"), (d or {}).get("e"))); return None


def domain():
    try: return open(DOMAIN_FILE).read().strip()
    except Exception: return ""

def load():
    try: return json.load(open(DB_FILE))
    except Exception: return {"active": {}, "ips": {}}

def save(db):
    os.makedirs(os.path.dirname(DB_FILE), mode=0o700, exist_ok=True)
    json.dump(db, open(DB_FILE, "w")); os.chmod(DB_FILE, 0o600)

def restart_xray():
    if DRY: return
    import subprocess
    subprocess.run(["systemctl", "restart", "xray"], capture_output=True)

# ---------- Xray config helpers (same layout as the add-*/del-* scripts) ----------
def read_conf(): return open(XRAY_CONF).read().split("\n")

def write_conf(lines):
    tmp = XRAY_CONF + ".tmp"
    open(tmp, "w").write("\n".join(lines))
    try: os.chmod(tmp, os.stat(XRAY_CONF).st_mode)
    except Exception: pass
    os.replace(tmp, XRAY_CONF)

def xray_exists(user):
    return re.search(r"\b" + re.escape(user) + r"\b", open(XRAY_CONF).read()) is not None

def insert_after(lines, marker, comment, entry):
    out = []
    for ln in lines:
        out.append(ln)
        if ln.rstrip().endswith(marker):
            out += [comment, entry]
    return out

def remove_account(lines, prefix):
    out, skip = [], False
    for ln in lines:
        if skip:
            if ln.startswith("},{"): skip = False
            continue
        if ln.startswith(prefix):
            skip = True; continue
        out.append(ln)
    return out

# ---------- shared helpers ----------
def read_file(path):
    try: return open(path).read().strip()
    except Exception: return ""

def conf_val(path, key):
    """Value of KEY=... in a shell-style conf (quoted or bare), '' if missing."""
    try: txt = open(path).read()
    except Exception: return ""
    m = re.search(r"^\s*" + re.escape(key) + r"""\s*=\s*(?:"([^"\n]*)"|'([^'\n]*)'|([^\s#]*))""", txt, re.M)
    return next((g for g in m.groups() if g is not None), "") if m else ""

def xray_host(dom):
    """Same rule as add-*.sh: the IP from /var/lib/ipvps.conf if set, else the domain."""
    return conf_val(IPVPS_FILE, "IP") or dom

_pubip = {"v": "", "t": 0}
def refresh_pubip():
    if DRY or time.time() - _pubip["t"] < 1800: return
    _pubip["t"] = time.time()
    try:
        import urllib.request
        _pubip["v"] = urllib.request.urlopen("https://ifconfig.me/ip", timeout=4).read().decode().strip()[:64]
    except Exception: pass

def has_marker(marker):
    try: return any(ln.rstrip().endswith(marker) for ln in read_conf())
    except Exception: return False

# ---------- DNS tunnel (Slipstream): server-wide, it carries the Xray ws accounts ----------
def tunnels():
    out = {}
    if os.path.isfile(SLIP_CONF):
        out["slipstream"] = {"domain": conf_val(SLIP_CONF, "DOMAIN")}
    return out

def dns_vless_blocks(names, user, uid, dom):
    t = tunnels(); out = []
    for n in names:
        if n not in t: continue
        d = t[n].get("domain") or dom
        rows = [f"NS Domain   : {d}",
                f"id          : {uid}", "Protocol    : vless (ws, security none)", "Path        : /vless",
                f"Link WS     : vless://{uid}@{d}:80?path=/vless&security=none&encryption=none&type=ws#{user}-slip",
                "Note        : pick Slipstream (DNS Tunnel) in the client app and",
                "              use this domain as the Nameserver/Domain."]
        out.append(f"{L}\nCONFIG SLIPSTREAM ALL (DNS)\n{L}\n" + "\n".join(rows))
    return out

# ---------- Xray accounts (VMess / VLESS / Trojan, WS and XHTTP) - same layout as add-*.sh ----------
XRAY = {  # kind -> (comment prefix, entry builder, title)
    "vmess":  ("### ", lambda u, e: f'}},{{"id": "{u}","alterId": 0,"email": "{e}"', "Vmess Account"),
    "vless":  ("#& ",  lambda u, e: f'}},{{"id": "{u}","email": "{e}"', "Vless Account"),
    "trojan": ("#! ",  lambda u, e: f'}},{{"password": "{u}","email": "{e}"', "Trojan Account"),
}
MARKERS = {  # (kind, net) -> inbound marker lines in /etc/xray/config.json
    ("vmess", "ws"): ["#vmess"], ("vmess", "xhttp"): ["#vmessxhttp"],
    ("vless", "ws"): ["#vless"], ("vless", "xhttp"): ["#vlessxhttp"],
    ("trojan", "ws"): ["#trojanws"], ("trojan", "xhttp"): ["#trojanxhttp"],
}
XPATH = {("vmess", "ws"): "/vmess", ("vmess", "xhttp"): "/xhttp-vmess", ("vless", "ws"): "/vless",
         ("vless", "xhttp"): "/xhttp-vless", ("trojan", "ws"): "/trojan-ws", ("trojan", "xhttp"): "/xhttp-trojan"}

def xray_available(kind, net): return all(has_marker(m) for m in MARKERS[(kind, net)])

def xray_links(kind, net, user, u, host):
    path = XPATH[(kind, net)]; q = path.replace("/", "%2F")
    if kind == "vmess":
        def link(port, tls):
            j = {"v": "2", "ps": user, "add": host, "port": port, "id": u, "aid": "0", "net": net, "path": path,
                 "type": "packet-up" if net == "xhttp" else "none", "host": "", "tls": tls}
            if tls == "tls": j["allowInsecure"] = "1"
            return "vmess://" + base64.b64encode(json.dumps(j).encode()).decode()
        return link("443", "tls"), link("80", "none")
    if kind == "vless":
        if net == "ws":
            return (f"vless://{u}@{host}:443?path=/vless&security=tls&allowInsecure=1&encryption=none&type=ws#{user}",
                    f"vless://{u}@{host}:80?path=/vless&encryption=none&type=ws#{user}")
        return (f"vless://{u}@{host}:443?path={q}&security=tls&allowInsecure=1&encryption=none&type=xhttp&mode=packet-up#{user}",
                f"vless://{u}@{host}:80?path={q}&security=none&encryption=none&type=xhttp&mode=packet-up#{user}")
    t = "ws" if net == "ws" else "xhttp&mode=packet-up"
    return (f"trojan://{u}@{host}:443?path={q}&security=tls&allowInsecure=1&host={host}&type={t}#{user}",
            f"trojan://{u}@{host}:80?path={q}&security=none&host={host}&type={t}#{user}")

def xray_text(kind, net, user, u, host, day):
    title = XRAY[kind][2].replace(" Account", "") + (" XHTTP" if net == "xhttp" else "")
    l1, l2 = xray_links(kind, net, user, u, host)
    rows = [f"Remarks        : {user}", f"Domain         : {host}", f"Wildcard       : (bug.com).{host}",
            "Port TLS       : 443", "Port none TLS  : 80"]
    rows += {"vless": [f"id             : {u}", "Encryption     : none"],
             "vmess": [f"id             : {u}", "alterId        : 0", "Security       : auto"],
             "trojan": [f"Key            : {u}"]}[kind]
    rows += ["Network        : " + ("xhttp (mode packet-up)" if net == "xhttp" else "ws"), f"Path           : {XPATH[(kind, net)]}"]
    return (f"{L}\nAMBERVPN {title} Account\n{L}\n" + "\n".join(rows) +
            f"\n{L}\nLink TLS       : {l1}\n{L}\nLink none TLS  : {l2}\n{L}\nExpired On     : {day}\n{L}")

def make_xray(kind, net, user, exp_ts, dom, tun, u=None):
    """Add one Xray client (NO restart - the caller restarts once). Returns (uuid, day, prefix)."""
    day = datetime.fromtimestamp(exp_ts).strftime("%Y-%m-%d"); u = u or str(uuidlib.uuid4())
    pre, entry, _t = XRAY[kind]; comment = f"{pre}{user} {day}"
    lines = read_conf()
    for m in MARKERS[(kind, net)]:
        lines = insert_after(lines, m, comment, entry(u, user))
    write_conf(lines)
    return u, day, comment

# ---------- protocol catalogue + one-shot creation ----------
PROTOCOLS = [  # (id, label)
    ("all", "All (VMess + VLESS + Trojan + XHTTP + Slipstream)"),
    ("vmess", "VMess (WS)"), ("vless", "VLESS (WS)"), ("trojan", "Trojan (WS)"),
    ("vless-xhttp", "VLESS XHTTP"), ("vmess-xhttp", "VMess XHTTP"), ("trojan-xhttp", "Trojan XHTTP"),
    ("slipstream", "Slipstream (DNS Tunnel)"),
]
HANDLERS = {p for p, _l in PROTOCOLS}

def availability():
    """{protocol: available} for what is really installed on this VPS."""
    t = tunnels(); out = {}
    for kind in ("vmess", "vless", "trojan"):
        out[kind] = xray_available(kind, "ws"); out[kind + "-xhttp"] = xray_available(kind, "xhttp")
    out["slipstream"] = "slipstream" in t and xray_available("vless", "ws")
    out["all"] = any(out[k] for k in out)
    return out

def plan(proto):
    """-> ([(kind, net)], tunnel names for the DNS blocks) for one protocol choice."""
    t = list(tunnels())
    if proto == "all":
        return [(k, n) for n in ("ws", "xhttp") for k in ("vmess", "vless", "trojan") if xray_available(k, n)], t
    if proto == "slipstream": return [("vless", "ws")], ["slipstream"]
    kind, _, net = proto.partition("-")
    return [(kind, net or "ws")], t

def create_account(proto, user, exp_ts, dom):
    """Create everything the chosen protocol needs. Returns (entries, error) with entries = [(label, text, meta)].
    The text matches what the terminal menu prints when you create the same account."""
    avail = availability()
    if not avail.get(proto): return None, "That protocol is not installed on this server"
    xs, tun = plan(proto)
    if not xs: return None, "That protocol is not installed on this server"
    if xray_exists(user): return None, "Username taken"
    host = xray_host(dom); entries = []; made_x = []
    try:
        for kind, net in xs:
            u, day, prefix = make_xray(kind, net, user, exp_ts, dom, tun); made_x.append(prefix)
            txt = xray_text(kind, net, user, u, host, day)
            if (kind, net) == ("vless", "ws"):   # the terminal shows the DNS tunnel links under VLESS WS
                txt += "".join("\n\n" + b for b in dns_vless_blocks(tun, user, u, dom))
            entries.append((kind + ("-xhttp" if net == "xhttp" else ""), txt, {"day": day, "prefix": prefix}))
        restart_xray()
    except Exception:
        # undo whatever was already created so a half-made account is not left behind
        try:
            if made_x:
                lines = read_conf()
                for p in made_x: lines = remove_account(lines, p)
                write_conf(lines); restart_xray()
        except Exception: pass
        return None, "Could not create account"
    return entries, None

# ---------- deletion + cleanup ----------
def drop(db, key):
    """Delete one account. Returns True if the xray config changed (caller restarts xray once)."""
    meta = db["active"].pop(key)
    if not meta.get("prefix"): return False
    write_conf(remove_account(read_conf(), meta["prefix"])); return True

def expire(db, now):
    changed = False
    for key, meta in list(db["active"].items()):
        if meta["exp"] <= now: changed |= drop(db, key)
    return changed

def cleanup_loop():
    tick = 0
    while True:
        time.sleep(60); tick += 1
        refresh_pubip()          # no-op except every 30 min; runs outside the lock
        if PANEL_SECRET and tick % 10 == 1:
            try: sweep_orphans()
            except Exception as ex: print("[lease] sweep error %r" % ex, flush=True)
        with lock:
            db = load(); now = time.time()
            if expire(db, now): restart_xray()
            lt = db.get("leases", {})
            for dev in [k for k, v in lt.items() if v.get("exp", 0) < now - 3600]: del lt[dev]
            for ip, tl in list(db["ips"].items()):
                db["ips"][ip] = [t for t in tl if t > now - IP_WINDOW_H * 3600]
                if not db["ips"][ip]: del db["ips"][ip]
            save(db)


# ---------- max-login watcher (Xray access log) ----------
XLOG_RE = re.compile(r"(\d{4}/\d\d/\d\d \d\d:\d\d:\d\d)(?:\.\d+)? (?:from )?(?:tcp:|udp:)?(\[[0-9a-fA-F:]+\]|[0-9.]+):\d+ accepted .*?email: (\S+)")

def parse_xray_log(txt, now, window):
    """Xray access-log text -> {email: {ip, ...}} seen within `window` seconds. Loopback sources are skipped
    (when the front proxy hides the client IP they can not be told apart)."""
    out = {}
    for ln in txt.splitlines():
        m = XLOG_RE.search(ln)
        if not m: continue
        try: t = time.mktime(time.strptime(m.group(1), "%Y/%m/%d %H:%M:%S"))
        except ValueError: continue
        ip = m.group(2).strip("[]")
        if now - t > window or ip in ("127.0.0.1", "::1"): continue
        out.setdefault(m.group(3), set()).add(ip)
    return out

def xray_ips(now):
    try:
        with open(XRAY_ACCESS_LOG, "rb") as f:
            f.seek(0, 2); size = f.tell(); f.seek(max(0, size - 400000)); txt = f.read().decode(errors="replace")
    except Exception: return {}
    return parse_xray_log(txt, now, XRAY_WINDOW)

XLOG_ANY_RE = re.compile(r"(\d{4}/\d\d/\d\d \d\d:\d\d:\d\d)(?:\.\d+)? (?:from )?(?:tcp:|udp:)?(\[[0-9a-fA-F:]+\]|[0-9.]+):\d+ accepted ")

def parse_xray_online(txt, window, fresh=True):
    """Xray access-log text -> number of devices online, for the public counter only (the max-login watcher
    keeps using xray_ips). Differences from parse_xray_log:
      - freshness is measured against the NEWEST line in the log, so a timezone difference between xray and
        this script can not make everything look old;
      - lines whose source is loopback (front proxy hid the client IP) still count, once per account (email),
        because the account is clearly in use; loopback lines with no email are xray's own api calls: skipped;
      - real-IP lines of a client with no email count too (grouped under '-')."""
    if not fresh: return 0
    rows = []
    for ln in txt.splitlines():
        m = XLOG_ANY_RE.search(ln)
        if not m: continue
        try: t = time.mktime(time.strptime(m.group(1), "%Y/%m/%d %H:%M:%S"))
        except ValueError: continue
        em = re.search(r"email: (\S+)", ln)
        rows.append((t, m.group(2).strip("[]"), em.group(1) if em else "-"))
    if not rows: return 0
    ref = max(r[0] for r in rows)
    real, loop = {}, set()
    for t, ip, em in rows:
        if ref - t > window: continue
        if ip in ("127.0.0.1", "::1"):
            if em != "-": loop.add(em)
        else: real.setdefault(em, set()).add(ip)
    return sum(len(v) for v in real.values()) + sum(1 for em in loop if em not in real)

def xray_online(now):
    try:
        st = os.stat(XRAY_ACCESS_LOG)
        with open(XRAY_ACCESS_LOG, "rb") as f:
            f.seek(0, 2); size = f.tell(); f.seek(max(0, size - 400000)); txt = f.read().decode(errors="replace")
    except Exception: return 0
    return parse_xray_online(txt, XRAY_WINDOW, fresh=(now - st.st_mtime <= XRAY_WINDOW))

_online = {"t": 0.0, "n": 0}
def online_count():
    """Devices connected right now (distinct Xray IPs / accounts, cached 10 s)."""
    now = time.time()
    if now - _online["t"] < 10: return _online["n"]
    _online["t"], _online["n"] = now, xray_online(now)
    return _online["n"]

def is_lease(u): return bool(LEASE_NAME_RE.fullmatch(u))

def enforce_limits(strikes):
    with lock: users = {m["user"] for m in load()["active"].values()}
    if not users: return
    xray = xray_ips(time.time())
    doomed = []
    for u in users:
        leased = is_lease(u)
        lim = LEASE_MAX_LOGINS if leased else MAX_LOGINS
        if not lim: strikes.pop(u, None); continue
        over = len(xray.get(u, ())) > lim
        strikes[u] = strikes.get(u, 0) + 1 if over else 0
        if strikes[u] >= (LEASE_STRIKES if leased else XRAY_STRIKES): doomed.append(u)
    for u in list(strikes):
        if u not in users: del strikes[u]
    if not doomed: return
    with lock:
        db = load(); changed = False
        for u in doomed:
            if is_lease(u):
                print(f"[limit] {u}: leased account used by more than {LEASE_MAX_LOGINS} device(s) -> account deleted", flush=True)
                lt = db.get("leases", {})
                for dev in [d for d, v in lt.items() if v.get("user") == u]: del lt[dev]   # next /api/lease makes a brand new account
            else:
                print(f"[limit] {u}: Xray stayed over {MAX_LOGINS} devices -> account deleted", flush=True)
            for k in [k for k, m in db["active"].items() if m["user"] == u]: changed |= drop(db, k)
            strikes.pop(u, None)
        save(db)
        if changed: restart_xray()

def limit_loop():
    strikes = {}
    while True:
        time.sleep(LIMIT_EVERY)
        if not MAX_LOGINS and not LEASE_MAX_LOGINS: continue
        try: enforce_limits(strikes)
        except Exception as ex: print("[limit] error %r" % ex, flush=True)

# ---------- leased accounts ----------
def lease_user(dev, prev_user=None):
    """Account name for a device. Alternates a/b on every renew so the old and the new account can overlap."""
    h = hmac.new(PANEL_SECRET.encode(), b"lease|" + dev.encode(), hashlib.sha256).hexdigest()[:10]
    return f"{LEASE_PREFIX}{h}" + ("b" if prev_user and prev_user.endswith("a") else "a")

LEASE_NAME_RE = re.compile(re.escape(LEASE_PREFIX) + r"[0-9a-f]{10}[ab]")

def seal_for(epk_b64, plain, aad):
    """Encrypt `plain` for the app's one-time P-256 public key (ECDH + HKDF-SHA256 + AES-256-GCM)."""
    pub = serialization.load_der_public_key(base64.b64decode(epk_b64))
    if not isinstance(pub, ec.EllipticCurvePublicKey) or pub.curve.name != "secp256r1": raise ValueError("bad key")
    eph = ec.generate_private_key(ec.SECP256R1())
    key = HKDF(algorithm=hashes.SHA256(), length=32, salt=b"amber-acct-v1-salt", info=b"amber-acct-v1-key").derive(eph.exchange(ec.ECDH(), pub))
    iv = os.urandom(12)
    ct = AESGCM(key).encrypt(iv, plain.encode(), aad.encode())
    spk = eph.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    return {"v": 1, "spk": base64.b64encode(spk).decode(), "iv": base64.b64encode(iv).decode(), "ct": base64.b64encode(ct).decode()}

def host_ok(h, hdr_host):
    """The token was issued for one host; it must be one of THIS server's names."""
    h = str(h or "").strip().lower()
    if not h: return False
    dom = domain().lower()
    ok = {x for x in (dom, xray_host(dom).lower(), _pubip["v"].lower(), str(hdr_host or "").split(":")[0].lower(), *LEASE_HOSTS) if x}
    return h in ok

def use_nonce(d, now):
    """One-time token: True the first time, False on a replay."""
    with sess_lock:
        s = sess_load()
        s["used"] = {n: e for n, e in s["used"].items() if ts(e) > now}
        if d["n"] in s["used"]: return False
        s["used"][d["n"]] = d["e"]; sess_save(s)
    return True

def create_lease(user, u, exp_ts, dom):
    """Every installed Xray inbound with the SAME uuid. -> (entries, error)."""
    made_x, entries = [], []
    try:
        xs, tun = plan("all")
        if not xs: return None, "Xray is not installed"
        if xray_exists(user): return None, "Username taken"
        for kind, net in xs:
            _u, xday, prefix = make_xray(kind, net, user, exp_ts, dom, tun, u=u); made_x.append(prefix)
            entries.append((kind + ("-xhttp" if net == "xhttp" else ""), {"day": xday, "prefix": prefix}))
        restart_xray()
    except Exception:
        try:
            if made_x:
                lines = read_conf()
                for p in made_x: lines = remove_account(lines, p)
                write_conf(lines); restart_xray()
        except Exception: pass
        return None, "Could not create account"
    return entries, None

def sweep_orphans():
    """Delete leased accounts (dv...) that exist in the Xray config but not in the db (crash, manual edit). Runs every 10 min."""
    with lock:
        db = load(); keep = {m["user"] for m in db["active"].values()}; changed = False
        try:
            lines = read_conf(); seen = set()
            for ln in list(lines):
                m = re.match(r"(?:### |#& |#! )(" + LEASE_NAME_RE.pattern + r") ", ln)
                if m and m.group(1) not in keep:
                    if m.group(1) not in seen:
                        seen.add(m.group(1)); print(f"[lease] orphan Xray account {m.group(1)} removed", flush=True)
                    lines = remove_account(lines, ln); changed = True
            if changed: write_conf(lines)
        except Exception: pass
        if changed: restart_xray()

# ---------- HTTP ----------
def sha(t): return hashlib.sha256(t.encode()).hexdigest()

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def ip(self):
        c = self.client_address[0]
        return self.headers.get("X-Forwarded-For", c).split(",")[0].strip() if c == "127.0.0.1" else c
    def token(self):
        m = re.search(r"(?:^|;\s*)tp_owner=([A-Za-z0-9_-]{20,64})", self.headers.get("Cookie", ""))
        return m.group(1) if m else None
    def send(self, code, body, ctype="application/json", headers=()):
        data = body.encode() if isinstance(body, str) else body
        self.send_response(code); self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store"); self.send_header("X-Content-Type-Options", "nosniff")
        for k, v in headers: self.send_header(k, v)
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def err(self, code, msg): self.send(code, json.dumps({"error": msg}))
    def sub_ok(self):
        m = re.search(r"(?:^|;\s*)tp_sub=([A-Za-z0-9_.-]{20,800})", self.headers.get("Cookie", ""))
        d = unpack(m.group(1)) if m else None
        try:
            if not d or d.get("a") != "sess" or float(d["e"]) < time.time(): return False
            with sess_lock: cur = sess_load()["sid"].get(d["d"])
            return bool(cur) and hmac.compare_digest(str(cur[0]), str(d["s"])) and backend_active(d["d"])
        except Exception: return False
    def deny(self):
        if self.path.startswith("/api/"): return self.err(403, "Subscribers only. Open the panel from the AMBER app.")
        self.send(403, DENY_HTML, "text/html; charset=utf-8")
    def gate(self):
        """True = continue. Redeems ?t=TOKEN (then redirects) and blocks everyone without a subscriber session."""
        if not PANEL_SECRET: return True
        if self.command == "GET":
            q = parse_qs(urlsplit(self.path).query)
            if "t" in q:
                r = redeem(q["t"][0])
                if not r: self.deny(); return False
                val, age = r
                secure = "; Secure" if self.headers.get("X-Forwarded-Proto") == "https" else ""
                self.send(302, "", "text/plain", [("Location", "/"),
                    ("Set-Cookie", f"tp_sub={val}; Max-Age={age}; Path=/; HttpOnly; SameSite=Lax{secure}")])
                return False
        if self.sub_ok(): return True
        self.deny(); return False
    def body(self):
        if not self.headers.get("Content-Type", "").startswith("application/json"): return None
        try: return json.loads(self.rfile.read(min(int(self.headers.get("Content-Length", 0)), 4096)))
        except Exception: return None

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/api/online":   # public on purpose: just a number, the app shows it as "online now"
            return self.send(200, json.dumps({"online": online_count()}))
        if not self.gate(): return
        if path == "/api/protocols":
            av = availability()
            return self.send(200, json.dumps([{"id": p, "label": l, "available": bool(av.get(p))} for p, l in PROTOCOLS]))
        if path == "/api/mine":       # only the browser that created the account (cookie) can see it
            tok = self.token(); items = {}
            if tok:
                with lock:
                    for k, m in load()["active"].items():
                        if hmac.compare_digest(m.get("owner", ""), sha(tok)):
                            it = items.setdefault(m["user"], {"user": m["user"], "parts": [],
                                 "expires": datetime.fromtimestamp(m["exp"]).strftime("%Y-%m-%d %H:%M")})
                            it["parts"].append({"label": k.split("|", 1)[-1], "text": m["text"]})
            return self.send(200, json.dumps([{"user": i["user"], "expires": i["expires"], "parts": i["parts"],
                "text": "\n\n".join(p["text"] for p in i["parts"])} for i in items.values()]))
        if path == "/": return self.send(200, open(os.path.join(HERE, "panel.html"), "rb").read(), "text/html; charset=utf-8")
        self.err(404, "Not found")

    def lease(self, req):
        """POST /api/lease {token, epk} -> encrypted {user, password, uuid, ttl, renewIn}. Not behind the panel gate: the token IS the proof."""
        if not PANEL_SECRET: return self.err(501, "Not enabled")
        if not HAVE_CRYPTO: return self.err(501, "Server needs python3-cryptography")
        tok, epk = str(req.get("token", "")), str(req.get("epk", ""))
        d = unpack(tok); now = time.time()
        try:
            if not d or d.get("a") != "acct" or not d.get("d") or not d.get("n"): why("lease: bad token"); return self.err(403, "Denied")
            if ts(d["e"]) < now: why("lease: token expired"); return self.err(403, "Denied")
            if not hmac.compare_digest(str(d.get("k", "")), b64u(hashlib.sha256(epk.encode()).digest())): why("lease: key does not match token"); return self.err(403, "Denied")
            if not host_ok(d.get("h"), self.headers.get("Host")): why("lease: token is for another host (%r)" % d.get("h")); return self.err(403, "Denied")
            dev = str(d["d"])
            if not re.fullmatch(r"[A-Za-z0-9-]{8,64}", dev): return self.err(403, "Denied")
            se = ts(d["se"]) if d.get("se") else 0
            if se and se - now < 120: why("lease: subscription ends in under 2 min"); return self.err(403, "Subscription ended")
            seal_for(epk, "{}", dev)                      # reject a bad key BEFORE the token is burnt or anything is created
        except Exception as ex:
            why("lease: %r" % ex); return self.err(403, "Denied")
        if not backend_active(dev): return self.err(403, "Subscription not active")
        if not use_nonce(d, now): why("lease: token already used"); return self.err(403, "Denied")
        life = LEASE_HOURS * 3600
        if se: life = min(life, se - now)
        with lock:
            db = load(); active = db["active"]; leases = db.setdefault("leases", {})
            lease_recent[:] = [t for t in lease_recent if t > now - 60]
            if LEASE_RATE_PER_MIN and len(lease_recent) >= LEASE_RATE_PER_MIN: return self.err(429, "Busy. Try again in a minute.")
            cur = leases.get(dev)
            if cur and cur.get("exp", 0) > now and now - cur.get("issued", 0) < LEASE_MIN_GAP:
                plain = {"user": cur["user"], "password": cur["password"], "uuid": cur["uuid"], "ttl": int(cur["exp"] - now), "renewIn": max(30, int((cur["exp"] - now) / 2))}
                return self.send(200, json.dumps(seal_for(epk, json.dumps(plain), dev)))
            if cur is None and LEASE_MAX_ACTIVE and len([1 for v in leases.values() if v.get("exp", 0) > now]) >= LEASE_MAX_ACTIVE:
                return self.err(503, "Server is full. Try another server.")
            old = {}                                       # user -> issued, for this device
            for k, m in active.items():
                if m.get("lease") == dev: old[m["user"]] = max(old.get(m["user"], 0), m.get("issued", 0))
            newest_old = max(old, key=old.get) if old else None
            changed = False
            for k in [k for k, m in active.items() if m.get("lease") == dev and m["user"] != newest_old]:
                changed |= drop(db, k)                     # anything older than the previous account goes right away
            user = lease_user(dev, newest_old); pw = secrets.token_urlsafe(12); u = str(uuidlib.uuid4())
            dom = domain() or self.headers.get("Host", "").split(":")[0]
            entries, err = create_lease(user, u, now + life, dom)
            if not entries:
                if changed: restart_xray()
                save(db); return self.err(500, err)
            for k, m in active.items():                    # the previous account lives only a few more minutes (app reconnects meanwhile)
                if m.get("lease") == dev and m["user"] == newest_old: m["exp"] = min(m["exp"], now + LEASE_GRACE_MIN * 60)
            for p, meta in entries:
                active[f"{user}|{p}"] = {"exp": now + life, "proto": p, "user": user, "owner": "", "text": "", "lease": dev, "issued": now, **meta}
            leases[dev] = {"user": user, "password": pw, "uuid": u, "exp": now + life, "issued": now}
            lease_recent.append(now); save(db)
            print(f"[lease] {user}: issued for {int(life // 60)} min" + (f", {newest_old} ends in {int(LEASE_GRACE_MIN)} min" if newest_old else ""), flush=True)
        plain = {"user": user, "password": pw, "uuid": u, "ttl": int(life), "renewIn": max(30, int(life / 2))}
        self.send(200, json.dumps(seal_for(epk, json.dumps(plain), dev)))

    def relay_token(self):
        """POST /api/account-token: hands the app's signed request to the subscription backend and returns its answer.
        This lets a phone with NO data reach the backend through a zero-rated bug host that points at this VPS
        (gomux forwards /api/lease and /api/account-token on :80/:443 to this portal). It adds no trust: the backend
        still checks the subscription and the Keystore signature, and the token it returns only works for one host
        and one one-time app key. Fixed path, fixed backend, small body, rate limited."""
        if not BACKEND_URL: return self.err(501, "Not enabled")
        if not self.headers.get("Content-Type", "").startswith("application/json"): return self.err(400, "Bad request")
        ip = self.ip(); now = time.time()
        if RELAY_PER_IP_MIN:
            with relay_lock:
                hits = [t for t in relay_hits.get(ip, []) if t > now - 60]
                if len(hits) >= RELAY_PER_IP_MIN: relay_hits[ip] = hits; return self.err(429, "Too many requests. Try again in a minute.")
                hits.append(now); relay_hits[ip] = hits
                if len(relay_hits) > 5000: relay_hits.clear()
        try: raw = self.rfile.read(min(int(self.headers.get("Content-Length", 0)), 4096))
        except Exception: return self.err(400, "Bad request")
        import urllib.request, urllib.error
        rq = urllib.request.Request(BACKEND_URL + "/api/account-token", data=raw, method="POST",
                                    headers={"Content-Type": "application/json", "User-Agent": "amber-relay/1", "X-Forwarded-For": ip})
        try:
            with urllib.request.urlopen(rq, timeout=15) as r: code, data = r.status, r.read(65536)
        except urllib.error.HTTPError as e: code, data = e.code, e.read(65536)
        except Exception as ex: why("relay: %r" % ex); return self.err(502, "Backend unreachable")
        self.send(code, data)

    def do_POST(self):
        if self.path.split("?")[0] == "/api/lease":
            req = self.body()
            if req is None: return self.err(400, "Bad request")
            return self.lease(req)
        if self.path.split("?")[0] == "/api/account-token": return self.relay_token()
        if not self.gate(): return
        req = self.body()
        if req is None: return self.err(400, "Bad request")
        if self.path == "/api/delete": return self.delete(req)
        if self.path != "/api/trial": return self.err(404, "Not found")
        if req.get("website"): return self.err(400, "Rejected")  # honeypot
        proto = req.get("protocol", "all"); name = str(req.get("username", "")).lower()
        if proto not in HANDLERS: return self.err(400, "Protocol not available")
        if not re.fullmatch(r"[a-z][a-z0-9]{2,11}", name):
            return self.err(400, "Username: 3-12 letters/numbers, start with a letter")
        user = "trial_" + name; ip = self.ip()
        tok = self.token() or secrets.token_urlsafe(24); oh = sha(tok)
        with lock:
            db = load(); now = time.time()
            recent[:] = [t for t in recent if t > now - 60]
            if RATE_PER_MIN and len(recent) >= RATE_PER_MIN: return self.err(429, "Too many requests right now. Try again in a minute.")
            if PER_IP_LIMIT and len([t for t in db["ips"].get(ip, []) if t > now - IP_WINDOW_H * 3600]) >= PER_IP_LIMIT:
                return self.err(429, f"Limit reached: {PER_IP_LIMIT} trial per {IP_WINDOW_H // 24} days.")
            if MAX_ACTIVE and len(db["active"]) >= MAX_ACTIVE: return self.err(503, "Trial slots are full. Try again later.")
            if any(m["user"] == user for m in db["active"].values()): return self.err(409, "Username taken")
            exp = now + TRIAL_HOURS * 3600
            dom = domain() or self.headers.get("Host", "").split(":")[0]
            entries, msg = create_account(proto, user, exp, dom)
            if not entries: return self.err(409 if "taken" in msg else 400 if "not installed" in msg else 500, msg)
            for p, t, meta in entries:
                db["active"][f"{user}|{p}"] = {"exp": exp, "proto": p, "user": user, "owner": oh, "text": t, **meta}
            db["ips"].setdefault(ip, []).append(now); recent.append(now); save(db)
        secure = "; Secure" if self.headers.get("X-Forwarded-Proto") == "https" else ""
        ck = f"tp_owner={tok}; Max-Age=2592000; Path=/; HttpOnly; SameSite=Strict{secure}"
        self.send(200, json.dumps({"ok": True}), headers=[("Set-Cookie", ck)])

    def delete(self, req):
        tok = self.token(); user = str(req.get("user", ""))
        if not tok: return self.err(403, "Not your account")
        with lock:
            db = load()
            keys = [k for k, m in db["active"].items() if m["user"] == user and hmac.compare_digest(m.get("owner", ""), sha(tok))]
            if not keys: return self.err(404, "Account not found")
            changed = False
            for k in keys: changed |= drop(db, k)
            save(db)
            if changed: restart_xray()
        self.send(200, json.dumps({"ok": True}))

if __name__ == "__main__":
    threading.Thread(target=refresh_pubip, daemon=True).start()
    threading.Thread(target=cleanup_loop, daemon=True).start()
    threading.Thread(target=limit_loop, daemon=True).start()
    ThreadingHTTPServer((BIND, PORT), H).serve_forever()
