```
apt update && apt upgrade -y && reboot
```


#[Step Install] (PUBLIC repo - walang token na kailangan)
Patakbuhin bilang root:
```
apt update && apt install -y bzip2 gzip coreutils screen curl unzip python3 && curl -fsSL https://raw.githubusercontent.com/noelrubio143/xrayonly/main/setup1.sh -o setup1.sh && chmod +x setup1.sh && sed -i -e 's/\r$//' setup1.sh && screen -S setup ./setup1.sh
```

Ang natitira na lang sa script: **Xray** (vless / vmess / trojan, WS at XHTTP), **gomux** (80/443 edge papunta sa Xray), **Slipstream** (DNS tunnel papunta sa Xray) at ang **Trial Panel (Xray lang)** na may backend API. Wala nang SSH accounts, OpenVPN, SSH WebSocket, VayDNS at Soar.

Pagkatapos ng install, buksan ang `menu` > 4 (Slipstream) > 1 para ilagay ang NS domain ng Slipstream.


#[Install / Uninstall - bawat component]
Naka-save sa VPS ang mga command pagkatapos ng install (nasa Menu > 5 Setting din). Bawat component ay may sariling install at uninstall:

| Component | Install | Uninstall |
|---|---|---|
| Xray | `myscript-install xray` | `myscript-uninstall xray` |
| gomux (80/443) | `myscript-install gomux` | `myscript-uninstall gomux` |
| Slipstream | `myscript-install slipstream` | menu ng Slipstream > 2 (o `myscript-uninstall slipstream`) |
| Trial panel (Xray) | `myscript-install panel` | `myscript-uninstall panel` |
| LAHAT | `myscript-install full` | `myscript-uninstall all` |

```
myscript-install               # listahan (piliin ang component)
myscript-uninstall             # listahan (piliin ang component)
myscript-uninstall all --dry-run   # ipakita lang ang gagawin, walang babaguhin
myscript-uninstall all --full      # burahin din ang installer at backup
```
Bago mag-install, isang beses lang na bina-backup ang orihinal na timezone, fstab at iptables sa `/root/myscript-backup`. Iyon ang ibinabalik ng "lahat" na uninstall. Hindi ginagalaw ng script ang `sshd_config` mo, kaya ang admin SSH mo ay hindi maaapektuhan. Hindi na-re-restore: ufw, firewalld, exim4, samba, apache2, bind9, sendmail (inalis ng install). Ang per-component uninstall ay iniiwan ang `/etc/xray/domain` at certificate dahil gamit ito ng ibang component.


#[Update - auto, kapag may bago o binago na file sa repo]
Isang command lang: kinukuha nito ang listahan ng LAHAT ng file sa repo, kaya ang bagong file na ilalagay mo sa repo ay kusang ma-i-install. Hindi mo na kailangang baguhin ang command.
```
myscript-update              # i-install ang bago at binagong file
myscript-update --dry-run    # ipakita lang ang gagawin, walang babaguhin
```
**Unang beses lang** (kung wala pa ang `myscript-update` sa VPS mo; ang bagong install ay mayroon na nito). Patakbuhin bilang root:
```
curl -fsSL https://raw.githubusercontent.com/noelrubio143/xrayonly/main/update.sh -o /usr/local/bin/myscript-update && sed -i 's/\r$//' /usr/local/bin/myscript-update && chmod +x /usr/local/bin/myscript-update && myscript-update
```
Ang `myscript-update` ay nag-a-update din ng sarili nito, at ng `myscript-install`, `myscript-uninstall`, `apply-now`, ng mga menu command, at ng slipstream script. Hindi nito ginagalaw ang mga install-only file (`setup1.sh`, `swap.sh`, `ins-*.sh`, `panel-install.sh`, `server.py`, `panel.html`, `base/`, atbp.). Para ma-update ang panel mismo, patakbuhin ang `myscript-install panel`. Hindi rin ito nag-i-install ng file na may syntax error, at hindi nito ginagalaw ang file na pag-aari ng isang system package.

**Saan napupunta ang bagong file (convention):**

| Sa repo | Ilalagay sa VPS |
|---|---|
| `menu/*.sh` | `/usr/bin/<pangalan na walang .sh>` |
| `xray/add-*.sh`, `del-*.sh`, `view-*.sh` | `/usr/bin/<pangalan>` |

Halimbawa, ang `menu/m-bago.sh` ay magiging command na `m-bago`.

**Kung hindi pasok sa convention ang bagong file**, gumawa ng `update.map` sa root ng repo. Isang linya bawat file:
```
# <path sa repo>   <destination>   [mode]
extra/thing.conf   /etc/myscript-thing.conf   644
menu/m-system.sh   -                          # ang "-" ay laktawan ang file
```

**Pagkatapos mag-update:**
- Kapag nabago ang slipstream script, buksan ang `slipstream-rust-deploy` at piliin ulit ang option 1 (Install/Reconfigure) para ma-apply ang bagong service settings at watchdog. Ilagay ulit ang parehong domain kung hihingin.
- Para i-check ang watchdog: `systemctl list-timers | grep watchdog` at `journalctl -t dnstunnel-watchdog -e`.
- Hanggang mga 5 minuto bago lumabas ang bagong commit sa GitHub raw; kung walang nagbago, maghintay at ulitin.
- Ang `myscript-install slipstream` ay nagda-download lang ng script kapag wala pa ito sa VPS, kaya `myscript-update` ang gamitin para sa mga update. Ang `myscript-install full` ay muling tatakbo ang buong setup, kaya gamitin lang ito kung kailangan talaga.


#[Trial Panel (Xray lang) + backend]
Kapareho ng panel ng MYSCRIPT (parehong itsura, parehong backend API), pero **Xray lang**: walang SSH, OpenVPN, VayDNS o Soar. 3 days ang bawat trial account; sila lang ang nakakakita at nakakapag-delete ng account nila. Kasama na ito sa full install (nagtatanong ng `PANEL_SECRET` sa simula; Enter = laktawan).

**Mga protocol sa panel** (kapareho ng nasa terminal menu; ang hindi naka-install ay naka-disable sa dropdown):
`All`, VMess / VLESS / Trojan (WS), VLESS / VMess / Trojan XHTTP, at Slipstream (gumagawa ng VLESS WS account at ipinapakita ang NS domain + link ng DNS tunnel).

**Install / Update sa VPS** (root; ito rin ang gamitin sa bawat update ng panel):
```
myscript-install panel
```
o direkta (walang token na kailangan, public repo):
```
curl -fsSL https://raw.githubusercontent.com/noelrubio143/xrayonly/main/panel-install.sh -o panel-install.sh && sed -i -e 's/\r$//' panel-install.sh && bash panel-install.sh
```
Idagdag ang `PANEL_SECRET=xxxx` sa unahan kung kailangan ng subscriber gate, o i-type ang `panelsub` pagkatapos. Iba ang port: `bash panel-install.sh 8091` (huwag 8080).

**Panel link:** `http://IP-NG-VPS:8090` (ipinapakita rin ng installer). Ang `index.html` + `servers.json` ay launcher para sa GitHub Pages (listahan ng server): i-edit ang `servers.json` at ilista ang bawat server, `[{"name": "SG 1", "host": "123.45.67.89"}]`.

**Backend (Vercel / AMBER app) - kapareho ng MYSCRIPT:**
- `GET /?t=TOKEN` - subscriber gate; kailangan ang `PANEL_SECRET` (kapareho ng sa Vercel). Walang secret = bukas ang panel sa lahat. Live subscription check: ilagay ang URL ng backend sa `/etc/trial-portal.backend` (hal. `https://xxxx.vercel.app`).
- `GET /api/online` -> `{"online": N}` (bukas sa lahat, numero lang). N = Xray devices na connected ngayon (galing sa `/var/log/xray/access.log`, naka-on na at naka-rotate sa 20MB).
- `POST /api/lease` - per-device account (dynamic profile): `{token, epk}` -> naka-encrypt (ECDH + AES-GCM) na `{user, password, uuid, ttl, renewIn}`. Isang Xray account na may **iisang UUID sa lahat ng inbound** (vless/vmess/trojan, WS at XHTTP), tumatagal ng `LEASE_HOURS` (default 1). Ang `password` ay random lang at hindi ginagamit ng Xray; nandiyan para hindi magbago ang contract sa app. Kailangan: `PANEL_SECRET` at `python3-cryptography` (ini-install na ng `panel-install.sh`).
- Sa AMBERMANAGER: "Dynamic account" sa profile, iwanang blangko ang username / password / UUID. Kung hindi 8090 ang port, ilagay ang `leaseUrl`.

**Limit:** `MAX_LOGINS` (default 4) para sa panel account, `LEASE_MAX_LOGINS` (default 1) para sa leased account; bilang ay distinct Xray IP. Walang paraan para i-kick ang isang Xray connection, kaya kapag lampas nang tuloy-tuloy ang account (`XRAY_STRIKES` = 3 check para sa panel, `LEASE_STRIKES` = 3 para sa leased, bawat 20 s), buburahin ang account. Palitan: `MAX_LOGINS=3 LEASE_MAX_LOGINS=2 bash panel-install.sh` (0 = patay). Logs: `journalctl -u trial-portal -e | grep -E "limit|lease"`.
Paalala: kapag 127.0.0.1 ang nakikitang IP ng Xray (dahil nasa harap ang gomux), hindi mabibilang ang mga IP kaya hindi tatama ang limit; ang online counter ay isang device bawat account ang bilang.

Mga command:
```
systemctl status trial-portal      # check kung tumatakbo
journalctl -u trial-portal -e      # logs
systemctl restart trial-portal     # restart
panelsub                           # ilagay / palitan / patayin ang PANEL_SECRET
```
Options (sa `/etc/systemd/system/trial-portal.service`, magdagdag ng `Environment=`): `TRIAL_HOURS=72` `MAX_ACTIVE=0` (0 = unlimited) `PER_IP_LIMIT=0` `RATE_PER_MIN=20` `LEASE_MAX_ACTIVE=500` `LEASE_RATE_PER_MIN=120` `LEASE_GRACE_MIN=10`. Pagkatapos: `systemctl daemon-reload && systemctl restart trial-portal`.


#[Download links (release `assets`)]
Ito ang mga file na kinukuha ng installer. Kailangang nandito lahat sa release na may tag na `assets`:

| File | Link |
|---|---|
| Xray (x86_64) | https://github.com/noelrubio143/xrayonly/releases/download/assets/Xray-linux-64.zip |
| Xray (arm64) | https://github.com/noelrubio143/xrayonly/releases/download/assets/Xray-linux-arm64-v8a.zip |
| Xray (arm32) | https://github.com/noelrubio143/xrayonly/releases/download/assets/Xray-linux-arm32-v7a.zip |
| Go (x86_64), pang-build ng gomux | https://github.com/noelrubio143/xrayonly/releases/download/assets/go1.27.2.linux-amd64.tar.gz |
| Go (arm64), pang-build ng gomux | https://github.com/noelrubio143/xrayonly/releases/download/assets/go1.27.2.linux-arm64.tar.gz |
| Slipstream server (x86_64) | https://github.com/noelrubio143/xrayonly/releases/download/assets/slipstream-server-linux-amd64 |
| Slipstream server (arm64) | https://github.com/noelrubio143/xrayonly/releases/download/assets/slipstream-server-linux-arm64 |


#[Mag-upload ng bagong bersyon (zip)]
1. Sa GitHub: folder na `upload/` > Add file > Upload files, ilagay ang zip (hal. `xrayonly-main.zip`), Commit.
2. Kusang ina-unzip ng workflow (`.github/workflows/upload.yml`) at pinapalitan ang laman ng repo, kasama ang pagbura ng mga file na wala na sa zip. Tingnan ang takbo sa Actions tab.
3. Hanggang mga 5 minuto bago lumabas ang bagong commit sa raw.githubusercontent.com, bago mag-`myscript-update`.


#[Lease bug host - kumuha / mag-renew ng account kahit WALANG DATA]
Sa Manager, sa dynamic profile, ilagay ang **Lease bug host** (hal. `bug.example.com`). Kapag walang tunnel at walang data, ang app ay kokonekta sa IP ng VPS sa port 80 na may `Host: bug.example.com`, at dadaan ang `/api/lease` at `/api/account-token` sa gomux papunta sa trial portal (127.0.0.1:8090). Ang portal ang magpapasa ng `account-token` sa subscription backend (rate limit 30/min/IP: `RELAY_PER_IP_MIN`).
Kailangan: bagong `server.py` (`myscript-update` o `myscript-install panel`) at ma-rebuild ang gomux (`myscript-install gomux`), isang beses lang.
