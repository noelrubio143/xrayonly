```
apt update && apt upgrade -y && reboot
```


#[Step Install] (PUBLIC repo - walang token na kailangan)
Patakbuhin bilang root:
```
apt update && apt install -y bzip2 gzip coreutils screen curl unzip python3 && curl -fsSL https://raw.githubusercontent.com/noelrubio143/xrayonly/main/setup1.sh -o setup1.sh && chmod +x setup1.sh && sed -i -e 's/\r$//' setup1.sh && screen -S setup ./setup1.sh
```

Ang natitira na lang sa script: **Xray** (vless / vmess / trojan, WS at XHTTP), **gomux** (80/443 edge papunta sa Xray) at **Slipstream** (DNS tunnel papunta sa Xray). Wala nang SSH accounts, OpenVPN, SSH WebSocket, VayDNS, Soar at trial panel.

Pagkatapos ng install, buksan ang `menu` > 4 (Slipstream) > 1 para ilagay ang NS domain ng Slipstream.


#[Install / Uninstall - bawat component]
Naka-save sa VPS ang mga command pagkatapos ng install (nasa Menu > 5 Setting din). Bawat component ay may sariling install at uninstall:

| Component | Install | Uninstall |
|---|---|---|
| Xray | `myscript-install xray` | `myscript-uninstall xray` |
| gomux (80/443) | `myscript-install gomux` | `myscript-uninstall gomux` |
| Slipstream | `myscript-install slipstream` | menu ng Slipstream > 2 (o `myscript-uninstall slipstream`) |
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
Ang `myscript-update` ay nag-a-update din ng sarili nito, at ng `myscript-install`, `myscript-uninstall`, `apply-now`, ng mga menu command, at ng slipstream script. Hindi nito ginagalaw ang mga install-only file (`setup1.sh`, `swap.sh`, `ins-*.sh`, `base/`, atbp.). Hindi rin ito nag-i-install ng file na may syntax error, at hindi nito ginagalaw ang file na pag-aari ng isang system package.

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
