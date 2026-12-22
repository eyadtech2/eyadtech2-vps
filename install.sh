#!/bin/bash
# ============================================================================
#  EYAD TECH - VPN Manager (SSH / VLESS / VMess / Trojan / Shadowsocks / UDP Custom / SlowDNS)
#  Supported: Ubuntu 20.04 / 22.04 (Debian 10+ also works)
#  Usage    : bash <(curl -sL https://raw.githubusercontent.com/eyadtech2/eyadtech2-vps/main/install.sh)
#  After install, type:  menu
# ============================================================================

SCRIPT_URL="https://raw.githubusercontent.com/eyadtech2/eyadtech2-vps/main/install.sh"
SCRIPT_VERSION="v3.2"
SCRIPT_BUILD="${SCRIPT_VERSION}-r1"   # bump to force the auto-update on existing servers
OWNER_NAME="EYAD TECH"      # يظهر فـ خانة OWNER (بدّلو بـ t.me/اسمك إلا بغيتي)

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"   # cron has a short PATH

# ---------------------------- Colors ----------------------------------------
# Palette: red / blue / white.  256-colour when supported, classic 16 colours otherwise.
if [[ "$(locale charmap 2>/dev/null)" != "UTF-8" ]] && locale -a 2>/dev/null | grep -qiE '^c\.utf-?8$'; then export LC_ALL=C.UTF-8; fi
_ncol="$(tput colors 2>/dev/null)"; [[ "$_ncol" =~ ^[0-9]+$ ]] || _ncol=8
if (( _ncol >= 256 )); then
    HC=1
    R='\033[1;38;5;203m'; G='\033[1;97m';        Y='\033[38;5;39m';  B='\033[1;38;5;33m'
    M='\033[1;38;5;203m'; C='\033[1;38;5;75m';   W='\033[1;97m';     N='\033[0m'
    D='\033[38;5;245m';  BGC='\033[48;5;27m\033[1;97m'
else
    HC=0
    R='\033[1;31m'; G='\033[1;37m'; Y='\033[0;94m'; B='\033[1;34m'
    M='\033[1;31m'; C='\033[1;94m'; W='\033[1;37m'; N='\033[0m'
    D='\033[0;37m'; BGC='\033[44m\033[1;37m'
fi
unset _ncol

# ---------------------------- Paths / Constants -----------------------------
APP_DIR="/etc/eyadtech"
DOMAIN_FILE="/etc/eyadtech_domain"
DB_FILE="$APP_DIR/xray_users.db"          # proto|name|expiry
FLAG_FILE="$APP_DIR/.installed"
XRAY_CONF="/usr/local/etc/xray/config.json"
NGINX_CONF="/etc/nginx/conf.d/eyadtech.conf"
LOG_FILE="/var/log/eyadtech_install.log"
INFO_FILE="$APP_DIR/server_info"          # cached: ip / isp / city
BRAND_FILE="$APP_DIR/.brand"              # optional one-line "powered by" text shown during the WS handshake

# proto -> local port / ws path (Nginx proxies these on 80/443)
PORT_VLESS=10001; PORT_VMESS=10002; PORT_TROJAN=10003; PORT_SS=10004
PORT_SSHWS=10005                           # local SSH-over-WebSocket bridge
NGINX_EXTRA_PORTS="8080 8880 2052 2082 2086 2095"   # extra no-TLS ports (Cloudflare HTTP ports)
TLS_EXTRA_PORTS="8443"                              # extra TLS port served by HAProxy

SS_METHOD="aes-256-gcm"

# ---------------------------- Small helpers ---------------------------------

check_root() {
    if [[ $EUID -ne 0 ]]; then
        err "This script must be run as root. Use: sudo -i"
        exit 1
    fi
}

check_os() {
    # shellcheck disable=SC1091
    . /etc/os-release 2>/dev/null
    case "${ID:-}" in
        ubuntu|debian) ;;
        *) err "Unsupported OS. Use Ubuntu 20.04/22.04 or Debian."; exit 1 ;;
    esac
}

STEP_N=0; STEP_T=0
run_step() {
    local msg="$1"; shift
    local -a fr=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    local i=0 pid rc tag=""
    if (( STEP_T > 0 )); then STEP_N=$(( STEP_N + 1 )); tag="$(printf '[%d/%d] ' "$STEP_N" "$STEP_T")"; fi
    "$@" >>"$LOG_FILE" 2>&1 </dev/null &
    pid=$!
    trap 'kill "$pid" 2>/dev/null; echo; exit 130' INT
    if [[ -t 1 ]]; then
        while kill -0 "$pid" 2>/dev/null; do
            printf '\r  %b%s%b %b%s%b%-42s' "$C" "${fr[i % 10]}" "$N" "$D" "$tag" "$N" "$msg ..."
            i=$(( i + 1 )); sleep 0.1
        done
    fi
    wait "$pid"; rc=$?
    trap - INT
    printf '\r  %b◆%b %b%s%b%-42s' "$C" "$N" "$D" "$tag" "$N" "$msg ..."
    if (( rc == 0 )); then
        echo -e "${C}DONE${N}"
    else
        echo -e "${R}FAILED${N}  (see $LOG_FILE)"
        return 1
    fi
}

valid_name() { [[ "$1" =~ ^[A-Za-z0-9_-]{3,32}$ ]]; }

load_server_info() {
    [[ -n "$SERVER_IP" ]] && return
    if [[ -f "$INFO_FILE" && -n "$(find "$INFO_FILE" -mmin -1440 2>/dev/null)" ]]; then
        { IFS= read -r SERVER_IP; IFS= read -r SERVER_ISP; IFS= read -r SERVER_CITY; } < "$INFO_FILE"
    fi
    if [[ -z "$SERVER_IP" ]]; then
        SERVER_IP="$(curl -s4 --max-time 6 ifconfig.me 2>/dev/null)"
        [[ -z "$SERVER_IP" ]] && SERVER_IP="$(curl -s4 --max-time 6 api.ipify.org 2>/dev/null)"
        [[ "$SERVER_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || SERVER_IP=""
        if [[ -n "$SERVER_IP" ]]; then
            SERVER_ISP="$(curl -s --max-time 5 ipinfo.io/org 2>/dev/null | sed 's/^AS[0-9]* //')"
            SERVER_CITY="$(curl -s --max-time 5 ipinfo.io/city 2>/dev/null)"
            [[ "$SERVER_ISP"  == *[\{\<]* ]] && SERVER_ISP=""
            [[ "$SERVER_CITY" == *[\{\<]* ]] && SERVER_CITY=""
            mkdir -p "$APP_DIR"
            printf '%s\n%s\n%s\n' "$SERVER_IP" "$SERVER_ISP" "$SERVER_CITY" > "$INFO_FILE"
        fi
    fi
    [[ -z "$SERVER_IP"   ]] && SERVER_IP="Unknown"
    [[ -z "$SERVER_ISP"  ]] && SERVER_ISP="Unknown"
    [[ -z "$SERVER_CITY" ]] && SERVER_CITY="Unknown"
}

get_ip() { load_server_info; echo "$SERVER_IP"; }

clean_domain() {   # lower-case, strip spaces, http(s)://, paths, ports and trailing dots
    local d="${1,,}"
    d="${d//[[:space:]]/}"; d="${d#http://}"; d="${d#https://}"; d="${d%%/*}"; d="${d%%:*}"; d="${d%.}"
    printf '%s' "$d"
}
valid_domain() { [[ "$1" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]; }

# returns 0 only if the domain's A record points to this server
check_domain_dns() {
    local d="$1" ip resolved ns
    valid_domain "$d" || { err "Invalid domain format."; return 1; }
    ip="$(get_ip)"
    # ask the local resolver AND public ones (a fresh record may still be negatively cached locally)
    resolved="$(for ns in "" @1.1.1.1 @8.8.8.8; do dig +short +time=3 +tries=1 A "$d" $ns 2>/dev/null; done \
        | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | sort -u)"
    if grep -qx "$ip" <<< "$resolved"; then
        ok "DNS check passed ($d -> $ip)"; return 0
    fi
    err "Domain does NOT point to this server."
    echo -e "  ${Y}Server IP         :${N} $ip"
    echo -e "  ${Y}Domain resolves to:${N} ${resolved:-nothing (no A record)}"
    if [[ -n "$resolved" ]] && is_cf_ip "$(head -1 <<<"$resolved")"; then
        warn "This domain is proxied by Cloudflare (orange cloud). Set it to 'DNS only' until SSL is issued."
    fi
    warn "Set the A record to $ip (Cloudflare: 'DNS only'), wait a bit, then retry."
    return 1
}

get_domain() { [[ -s "$DOMAIN_FILE" ]] && tr -d '[:space:]' < "$DOMAIN_FILE"; }

get_brand() { [[ -s "$BRAND_FILE" ]] && head -1 "$BRAND_FILE" | tr -d '\r\n'; }

origin_active() { [[ -f "$APP_DIR/.origin_cert" ]]; }   # existing Cloudflare Origin certificate: no Certbot, no PEM rebuild

has_tls() {
    local d; d="$(get_domain)"
    [[ -n "$d" && -f "/etc/letsencrypt/live/$d/fullchain.pem" ]]
}

get_host() {
    local d; d="$(get_domain)"
    [[ -n "$d" ]] && echo "$d" || get_ip
}

# ============================================================================
#  INSTALLATION
# ============================================================================
install_packages() {
    export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
    apt-get update -y &&
    apt-get upgrade -y -o Dpkg::Options::="--force-confold" &&
    apt-get install -y nginx curl jq socat certbot python3-certbot-nginx \
        dnsutils ufw openssl cron lsb-release haproxy
}

install_xray() {
    bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install \
        && [[ -x /usr/local/bin/xray ]]
}

# ----------------------------------------------------------------------------
#  Stability tuning (r2): kernel network stack + sshd keep-alive
# ----------------------------------------------------------------------------
setup_network_tuning() {
    local f="/etc/sysctl.d/99-eyad-bbr.conf" bbr=0
    modprobe tcp_bbr >/dev/null 2>&1 || true
    grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null && bbr=1
    {
        echo "# EYAD TECH - network tuning (managed by the script)"
        if (( bbr )); then            # only when the VPS kernel really offers BBR
            echo "net.core.default_qdisc = fq"
            echo "net.ipv4.tcp_congestion_control = bbr"
        fi
        cat <<'EOF'
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 8192
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_keepalive_time = 60
net.ipv4.tcp_keepalive_intvl = 10
net.ipv4.tcp_keepalive_probes = 6
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
EOF
    } > "$f"
    if (( bbr )); then mkdir -p /etc/modules-load.d; echo "tcp_bbr" > /etc/modules-load.d/eyad-bbr.conf; fi
    sysctl --system >/dev/null 2>&1 || true     # a key refused by this VPS kernel must not stop the install
    return 0
}

configure_ssh_tuning() {
    local d="/etc/ssh/sshd_config.d" f="/etc/ssh/sshd_config.d/98-eyadtech-tuning.conf" main="/etc/ssh/sshd_config" added=0
    [[ -f "$main" ]] || return 0
    mkdir -p "$d"
    cp -a "$main" "$main.eyad.bak" 2>/dev/null || true
    cat > "$f" <<'EOF'
# EYAD TECH - keep mobile connections alive and survive mass reconnects
TCPKeepAlive yes
ClientAliveInterval 30
ClientAliveCountMax 3
MaxStartups 100:30:200
MaxSessions 100
UseDNS no
EOF
    # older systems (Ubuntu 20.04) do not read sshd_config.d unless told to: add the Include on top
    if ! grep -qiE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/' "$main"; then
        sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' "$main" && added=1
    fi
    if sshd -t; then
        systemctl restart ssh 2>/dev/null || systemctl restart sshd
    else
        echo "sshd -t failed - tuning removed, SSH left unchanged"
        rm -f "$f"
        (( added )) && cp -a "$main.eyad.bak" "$main"
    fi
    rm -f "$main.eyad.bak"
    return 0                                     # tuning is optional: never fail the install for it
}

configure_ssh() {
    local f
    for f in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
        [[ -f "$f" ]] || continue
        sed -i -E 's/^\s*#?\s*PasswordAuthentication\s+.*/PasswordAuthentication yes/' "$f"
    done
    grep -qE '^PasswordAuthentication yes' /etc/ssh/sshd_config || echo "PasswordAuthentication yes" >> /etc/ssh/sshd_config
    grep -qE '^\s*AllowTcpForwarding' /etc/ssh/sshd_config || echo "AllowTcpForwarding yes" >> /etc/ssh/sshd_config
    sshd -t && { systemctl restart ssh 2>/dev/null || systemctl restart sshd; } || return 1
    configure_ssh_tuning
}

write_xray_config() {
    mkdir -p "$(dirname "$XRAY_CONF")"
    if [[ -f "$XRAY_CONF" ]] && jq -e '.inbounds[] | select(.tag=="vless-ws")' "$XRAY_CONF" >/dev/null 2>&1; then
        # our config already exists: keep it (and its users)
        xray run -test -c "$XRAY_CONF" && systemctl enable xray && systemctl restart xray
        return
    fi
    cat > "$XRAY_CONF" <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "tag": "vless-ws", "listen": "127.0.0.1", "port": $PORT_VLESS, "protocol": "vless",
      "settings": { "clients": [], "decryption": "none" },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/vless" } }
    },
    {
      "tag": "vmess-ws", "listen": "127.0.0.1", "port": $PORT_VMESS, "protocol": "vmess",
      "settings": { "clients": [] },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/vmess" } }
    },
    {
      "tag": "trojan-ws", "listen": "127.0.0.1", "port": $PORT_TROJAN, "protocol": "trojan",
      "settings": { "clients": [] },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/trojan" } }
    },
    {
      "tag": "ss-ws", "listen": "127.0.0.1", "port": $PORT_SS, "protocol": "shadowsocks",
      "settings": { "clients": [], "network": "tcp,udp" },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/ss" } }
    }
  ],
  "outbounds": [
    { "protocol": "freedom", "tag": "direct" },
    { "protocol": "blackhole", "tag": "blocked" }
  ]
}
EOF
    chmod 644 "$XRAY_CONF"
    xray run -test -c "$XRAY_CONF" && systemctl enable xray && systemctl restart xray
}

# raise Nginx connection limits in the main nginx.conf (idempotent; reverted if "nginx -t" refuses)
patch_nginx_main() {
    local f="/etc/nginx/nginx.conf" bak="/etc/nginx/nginx.conf.eyad.bak"
    [[ -f "$f" ]] || return 0
    if grep -qE '^[[:space:]]*worker_rlimit_nofile[[:space:]]+65535;' "$f" && grep -qE '^[[:space:]]*worker_connections[[:space:]]+8192;' "$f"; then return 0; fi
    cp -a "$f" "$bak" || return 0
    if grep -qE '^[[:space:]]*worker_rlimit_nofile' "$f"; then
        sed -i -E 's/^([[:space:]]*)worker_rlimit_nofile[[:space:]]+[^;]*;/\1worker_rlimit_nofile 65535;/' "$f"
    elif grep -qE '^[[:space:]]*worker_processes' "$f"; then
        sed -i -E '0,/^[[:space:]]*worker_processes[^;]*;/s//&\nworker_rlimit_nofile 65535;/' "$f"
    else
        sed -i '1i worker_rlimit_nofile 65535;' "$f"
    fi
    if grep -qE '^[[:space:]]*worker_connections' "$f"; then
        sed -i -E 's/^([[:space:]]*)worker_connections[[:space:]]+[^;]*;/\1worker_connections 8192;/' "$f"
    elif grep -qE '^[[:space:]]*events[[:space:]]*\{' "$f"; then
        sed -i -E '0,/^[[:space:]]*events[[:space:]]*\{/s//&\n    worker_connections 8192;/' "$f"
    else
        printf 'events {\n    worker_connections 8192;\n}\n' >> "$f"
    fi
    if nginx -t >/dev/null 2>&1; then rm -f "$bak"; else cp -a "$bak" "$f"; rm -f "$bak"; fi
    return 0
}

# $1 = server_name (domain or "_")
write_nginx_conf() {
    local sn="${1:-_}" p x
    rm -f /etc/nginx/sites-enabled/default
    mkdir -p /var/www/eyad-acme
    {
        echo "server {"
        echo "    listen 80;"
        echo "    listen [::]:80;"
        for x in $NGINX_EXTRA_PORTS; do echo "    listen $x;"; echo "    listen [::]:$x;"; done
        echo "    listen 127.0.0.1:8081 proxy_protocol;"   # plain HTTP for HAProxy (TLS terminated there)
        echo "    set_real_ip_from 127.0.0.1;"
        echo "    real_ip_header proxy_protocol;"
        if [[ -f "$APP_DIR/.tls_fallback" ]] && has_tls; then   # HAProxy failed: Nginx terminates TLS on 443
            echo "    listen 443 ssl;"; echo "    listen [::]:443 ssl;"
            echo "    ssl_certificate /etc/letsencrypt/live/$(get_domain)/fullchain.pem;"
            echo "    ssl_certificate_key /etc/letsencrypt/live/$(get_domain)/privkey.pem;"
            echo "    ssl_protocols TLSv1.2 TLSv1.3;"
        fi
        echo "    server_name $sn;"
        echo '    location ^~ /.well-known/acme-challenge/ { root /var/www/eyad-acme; default_type text/plain; }'
        # "/" : WebSocket upgrade -> SSH bridge (HTTP Injector / HTTP Custom payloads), else banner
        printf '    location / {\n        default_type text/plain;\n        if ($http_upgrade !~* "websocket") { return 200 "EYAD TECH\\n"; }\n        proxy_pass http://127.0.0.1:%s;\n        proxy_http_version 1.1;\n        proxy_set_header Upgrade $http_upgrade;\n        proxy_set_header Connection "upgrade";\n        proxy_set_header Host $host;\n        proxy_read_timeout 86400s;\n        proxy_send_timeout 86400s;\n        proxy_buffering off;\n    }\n' "$PORT_SSHWS"
        for p in "/vless:$PORT_VLESS" "/vmess:$PORT_VMESS" "/trojan:$PORT_TROJAN" "= /ssh-ws:$PORT_SSHWS" "= /ss:$PORT_SS"; do
            printf '    location %s {\n        proxy_pass http://127.0.0.1:%s;\n        proxy_http_version 1.1;\n        proxy_set_header Upgrade $http_upgrade;\n        proxy_set_header Connection "upgrade";\n        proxy_set_header Host $host;\n        proxy_set_header X-Real-IP $remote_addr;\n        proxy_set_header X-Forwarded-For $remote_addr;\n        proxy_set_header X-Eyad-Edge 1;\n        proxy_read_timeout 86400s;\n        proxy_send_timeout 86400s;\n        proxy_buffering off;\n    }\n' "${p%%:*}" "${p##*:}"
        done
        echo "}"
    } > "$NGINX_CONF"
    patch_nginx_main
    nginx -t && systemctl enable nginx && systemctl restart nginx && eg_haproxy_sync
}

setup_ssh_ws() {
    local sp owner_esc
    sp="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; sp="${sp:-22}"
    owner_esc="${OWNER_NAME//\\/\\\\}"; owner_esc="${owner_esc//\"/\\\"}"
    cat > /usr/local/bin/eyad-ws-ssh.py <<'PYEOF'
#!/usr/bin/env python3
# EYAD TECH - SSH over WebSocket bridge (answers "101" then tunnels raw bytes to sshd)
import asyncio
import socket
LISTEN = ("127.0.0.1", __LPORT__)
SSH = ("127.0.0.1", __SSHPORT__)
BRAND_FILE = "__BRANDFILE__"   # optional one-line text, set from the menu; overrides DEFAULT_BRAND if present
DEFAULT_BRAND = "__OWNERNAME__"   # baked in at install time from OWNER_NAME at the top of the script

def build_resp():
    head = b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
    try:
        with open(BRAND_FILE, "r") as f:
            line = f.readline().strip()
    except Exception:
        line = ""
    if not line:
        line = DEFAULT_BRAND   # always falls back to this - the menu's "Remove" can't erase it, only OWNER_NAME in the script can
    if line:
        head += ("X-Powered-By: " + line.replace("\r", "").replace("\n", "") + "\r\n").encode("utf-8", "ignore")
    return head + b"\r\n"

async def pipe(r, w):
    try:
        while True:
            d = await r.read(65536)
            if not d:
                break
            w.write(d)
            await w.drain()
    except Exception:
        pass
    finally:
        try:
            w.close()
        except Exception:
            pass

def nodelay(w):
    try:
        s = w.get_extra_info("socket")
        if s is not None:
            s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    except Exception:
        pass

async def handle(cr, cw):
    try:
        nodelay(cw)
        buf = b""
        while b"\r\n\r\n" not in buf:
            d = await asyncio.wait_for(cr.read(65536), 30)
            if not d or len(buf) > 65536:
                cw.close()
                return
            buf += d
        rest = buf.split(b"\r\n\r\n", 1)[1]
        sr, sw = await asyncio.open_connection(*SSH)
        nodelay(sw)
        cw.write(build_resp())
        await cw.drain()
        if rest:
            sw.write(rest)
            await sw.drain()
        await asyncio.gather(pipe(cr, sw), pipe(sr, cw))
    except Exception:
        try:
            cw.close()
        except Exception:
            pass

async def main():
    srv = await asyncio.start_server(handle, *LISTEN)
    async with srv:
        await srv.serve_forever()

asyncio.run(main())
PYEOF
    sed -i "s/__LPORT__/$PORT_SSHWS/; s/__SSHPORT__/$sp/; s|__BRANDFILE__|$BRAND_FILE|; s|__OWNERNAME__|$owner_esc|" /usr/local/bin/eyad-ws-ssh.py
    chmod +x /usr/local/bin/eyad-ws-ssh.py
    cat > /etc/systemd/system/eyad-ws-ssh.service <<EOF
[Unit]
Description=EYAD TECH SSH WebSocket bridge
After=network.target

[Service]
ExecStart=/usr/bin/python3 /usr/local/bin/eyad-ws-ssh.py
Restart=always
RestartSec=2
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload && systemctl enable eyad-ws-ssh && systemctl restart eyad-ws-ssh \
        && mkdir -p "$APP_DIR" && touch "$APP_DIR/.ssh_ws"
}

# re-write Nginx (new routes) and re-attach the existing SSL certificate

upgrade_ssh_ws() {
    clear
    ui_banner
    echo -e "  ${W}UPDATE${N}\n"
    : >> "$LOG_FILE"; STEP_N=0; STEP_T=6
    run_step "Network tuning (BBR, limits)"    setup_network_tuning || true
    run_step "SSH keep-alive tuning"           configure_ssh_tuning || true
    run_step "Installing SSH WebSocket bridge" setup_ssh_ws  || { sleep 3; return 1; }
    run_step "Opening ports (UFW)"             setup_firewall || true
    run_step "Updating Nginx (80/8080/443...)" refresh_nginx || { warn "Nginx update failed. Last log lines:"; tail -5 "$LOG_FILE"; sleep 4; return 1; }
    run_step "Installing extra tools (limiter/stats/msg)" setup_v2_components || true
    STEP_T=0
    echo "$SCRIPT_BUILD" > "$APP_DIR/.version"
    echo; ok "Update done: SSH + all protocols on 80 / 443 / 8080 ..."
    sleep 2
}

setup_firewall() {
    local sp p
    sp="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; sp="${sp:-22}"
    ufw allow "${sp}/tcp"
    for p in 22 80 443 8080 10000 $NGINX_EXTRA_PORTS $TLS_EXTRA_PORTS; do ufw allow "${p}/tcp"; done
    ufw --force enable
}

install_shortcut() {
    local tmp="/usr/local/bin/.menu.tmp"
    if [[ -f "$0" && "$0" != /dev/fd/* && "$0" != /proc/* ]]; then
        cp -f "$0" "$tmp" || return 1
    else
        curl -fsSL "$SCRIPT_URL" -o "$tmp" || { rm -f "$tmp"; return 1; }
    fi
    # never install a truncated/broken file
    if ! bash -n "$tmp" 2>/dev/null; then rm -f "$tmp"; return 1; fi
    chmod +x "$tmp"; mv -f "$tmp" /usr/local/bin/menu
    install_autostart
    printf 'PATH=%s\n0 0 * * * root /usr/local/bin/menu --cleanup >/dev/null 2>&1\n0 3 * * * root /usr/local/bin/menu --daily-vip-maintenance >/dev/null 2>&1\n' "$PATH" > /etc/cron.d/eyadtech
}

# shared: write Nginx (80) for <domain>, request cert (adds 443), save domain

pre_install_deps() {
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y && apt-get install -y curl dnsutils
}

ask_install_domain() {
    local d cur
    cur="$(get_domain)"
    while true; do
        echo
        ui_top
        ui_row "${W}A domain is required${N}  ${D}(for SSL / TLS on 443)${N}"
        ui_row "Its ${Y}A record${N} must point to ${W}$(get_ip)${N}"
        ui_row "${D}Cloudflare: use \"DNS only\" (grey cloud) until SSL is issued${N}"
        ui_bot
        if [[ -n "$cur" ]]; then
            ui_in "Domain [$cur]" d || { err "No input."; exit 1; }
            d="${d:-$cur}"
        else
            ui_in "Domain (e.g. vpn.example.com)" d || { err "No input."; exit 1; }
        fi
        d="$(clean_domain "$d")"
        if cf_ask_token "$d"; then cf_main_record "$d"; fi
        if check_domain_dns "$d"; then INSTALL_DOMAIN="$d"; break; fi
        echo; warn "Fix the DNS record then try again (Ctrl+C to cancel)."
    done
    INSTALL_EMAIL=""
    echo
}

full_install() {
    clear
    ui_banner
    echo -e "  ${W}INSTALLER${N}\n"
    : > "$LOG_FILE"; STEP_N=0; STEP_T=14
    run_step "Preparing (curl, dig)" pre_install_deps || return 1
    ask_install_domain
    [[ -n "$CF_ZONE" ]] && STEP_T=$(( STEP_T + 1 ))
    run_step "Updating system & installing packages" install_packages || return 1
    run_step "Installing Xray-core"                  install_xray     || return 1
    run_step "Configuring SSH (password login)"      configure_ssh    || return 1
    run_step "Network tuning (BBR, limits)"          setup_network_tuning || true
    run_step "Installing SSH WebSocket bridge"       setup_ssh_ws     || return 1
    run_step "Writing Xray config"                   write_xray_config|| return 1
    run_step "Configuring firewall (UFW)"            setup_firewall   || return 1
    run_step "Installing extra tools (limiter/stats/msg)" setup_v2_components || true
    if ! run_step "Nginx + SSL certificate" issue_ssl "$INSTALL_DOMAIN" "$INSTALL_EMAIL"; then
        if ! ssl_fail_hint; then warn "SSL step failed. Last log lines:"; tail -8 "$LOG_FILE"; fi
        warn "Retry later: menu -> 6) Domain Setup (check ports 80/443 at your VPS provider)."
    fi
    if ! udp_available || ! udpc_installed; then
        run_step "UDP Custom (HTTP Custom)" udpc_auto_install || { warn "UDP Custom skipped - retry from menu → 7."; tail -n 5 "$LOG_FILE" | cut -c1-110 | sed 's/^/      /'; }
    fi
    if [[ -n "$INSTALL_DOMAIN" ]] && ! sdns_installed; then
        run_step "SlowDNS (dnstt, takes 1-3 min)" sdns_auto_install "$INSTALL_DOMAIN" && [[ -n "$CF_ZONE" ]] && { run_step "Cloudflare DNS records (SlowDNS)" cf_setup_slowdns "$(sdns_ns)" "$(sdns_nshost)" || warn "Add the SlowDNS records manually (shown below)."; }
        sdns_installed || { warn "SlowDNS skipped - retry from menu → 8."; tail -n 6 "$LOG_FILE" | cut -c1-110 | sed 's/^/      /'; }
    fi
    if ! run_step "Installing 'menu' shortcut + cron" install_shortcut; then
        warn "Shortcut not installed (check SCRIPT_URL). You can still run this script directly."
    fi
    STEP_T=0
    touch "$FLAG_FILE"; echo "$SCRIPT_BUILD" > "$APP_DIR/.version"
    echo
    ok "Installation finished. Type ${W}menu${N} any time to open the panel."
    if udpc_installed; then info "UDP Custom ready  ·  client format: ${W}${INSTALL_DOMAIN}:1-65535@user:pass${N}"; fi
    if sdns_installed; then
        echo; info "SlowDNS is installed. Add these 2 DNS records so it can work:"
        sdns_records_box "$(sdns_ns)" "$(sdns_nshost)"
        info "Public key: ${W}$(sdns_pub)${N}  ${D}(also in menu → 8)${N}"
    fi
    sleep 2
}

# ============================================================================
#  UI
# ============================================================================
count_ssh() { awk -F: '$3>=1000 && $1!="nobody"{c++} END{print c+0}' /etc/passwd; }
count_xray() {
    [[ -f "$XRAY_CONF" ]] || { echo 0; return; }
    jq -r --arg t "$1" '[.inbounds[] | select(.tag==$t) | .settings.clients | length] | add // 0' "$XRAY_CONF" 2>/dev/null || echo 0
}

_row() { printf "  ${Y}│${N} ${D}%-9s${N} ${Y}›${N} ${W}%s${N}\n" "$1" "$2"; }

mem_bar() {   # mem_bar <used_mb> <total_mb>
    local used="${1:-0}" total="${2:-1}" w=14 pct f i bar="" col="$C"
    [[ "$used" =~ ^[0-9]+$ ]] || used=0
    [[ "$total" =~ ^[0-9]+$ ]] && (( total > 0 )) || total=1
    pct=$(( used * 100 / total )); (( pct > 100 )) && pct=100
    f=$(( pct * w / 100 ))
    for (( i = 0; i < w; i++ )); do if (( i < f )); then bar+="█"; else bar+="░"; fi; done
    (( pct >= 70 )) && col="$W"
    (( pct >= 90 )) && col="$R"
    printf '%b%s%b %s%%' "$col" "$bar" "$N" "$pct"
}

svc_chip() {   # svc_chip <label> <optional 0|1> <unit> [unit...]   green = running
    local label="$1" opt="$2" u; shift 2
    for u in "$@"; do
        if systemctl is-active --quiet "$u" 2>/dev/null; then printf '%b●%b %s' "$C" "$N" "$label"; return; fi
    done
    if [[ "$opt" == 1 ]]; then printf '%b○ %s%b' "$D" "$label" "$N"; else printf '%b●%b %s' "$R" "$N" "$label"; fi
}

draw_header() {
    clear
    local os exp ru rt up dom
    load_server_info
    os="$(lsb_release -ds 2>/dev/null)"; [[ -z "$os" ]] && os="$(. /etc/os-release; echo "$PRETTY_NAME")"
    os="${os//\"/}"
    exp="$(chage -l root 2>/dev/null | awk -F': ' '/Account expires/{print $2}')"; [[ -z "$exp" ]] && exp="Unknown"
    read -r rt ru < <(free -m | awk '/^Mem:/{print $2, $3}')
    up="$(uptime -p | sed 's/^up //')"
    dom="$(get_domain)"; [[ -z "$dom" ]] && dom="Not Set"

    ui_banner
    ui_top
    _row "SYSTEM"  "$os"
    _row "UPTIME"  "$up"
    ui_row "${D}MEMORY   ${N} ${Y}›${N} $(mem_bar "$ru" "$rt") ${D}${ru}/${rt} MB${N}"
    _row "SERVER"  "$SERVER_IP"
    _row "DOMAIN"  "$dom"
    _row "NETWORK" "$SERVER_ISP · $SERVER_CITY"
    _row "EXPIRES" "$exp"
    _row "OWNER"   "$OWNER_NAME"
    ui_sep
    ui_row "$(svc_chip SSH 0 ssh sshd)   $(svc_chip WS 0 eyad-ws-ssh)   $(svc_chip NGINX 0 nginx)   $(svc_chip XRAY 0 xray)"
    ui_row "$(svc_chip HAPROXY 1 haproxy)   $(svc_chip UDP 1 udp-custom udp_custom udpcustom)   $(svc_chip SLOWDNS 1 eyad-slowdns)   $(svc_chip OVPN 1 openvpn-server@eyad-udp openvpn-server@eyad-tcp)"
    ui_sep
    ui_row "${D}ACCOUNTS${N}  ${W}SSH${N} ${G}$(count_ssh)${N}  ${W}VMESS${N} ${G}$(count_xray vmess-ws)${N}  ${W}VLESS${N} ${G}$(count_xray vless-ws)${N}  ${W}TROJAN${N} ${G}$(count_xray trojan-ws)${N}  ${W}SS${N} ${G}$(count_xray ss-ws)${N}"
    ui_bot
    echo
}


# ============================================================================
#  LINKS
# ============================================================================
# make_link <proto> <secret> <name> <tls|none>
make_link() {
    local proto="$1" id="$2" name="$3" mode="$4" host port sec tlsq="" ui tlsflag=""
    host="$(get_host)"
    if [[ "$mode" == "tls" ]]; then port=443; sec=tls; tlsq="&sni=${host}"; tlsflag="tls"
    else port=80; sec=none; fi
    case "$proto" in
        vless)
            echo "vless://${id}@${host}:${port}?encryption=none&security=${sec}&type=ws&host=${host}&path=%2Fvless${tlsq}#${name}" ;;
        vmess)
            local json
            json="$(jq -nc --arg ps "$name" --arg add "$host" --arg port "$port" --arg id "$id" \
                    --arg host "$host" --arg tls "$tlsflag" --arg sni "${tlsflag:+$host}" \
                    '{v:"2",ps:$ps,add:$add,port:$port,id:$id,aid:"0",scy:"auto",net:"ws",type:"none",host:$host,path:"/vmess",tls:$tls,sni:$sni}')"
            echo "vmess://$(printf '%s' "$json" | base64 -w0)" ;;
        trojan)
            echo "trojan://${id}@${host}:${port}?security=${sec}&type=ws&host=${host}&path=%2Ftrojan${tlsq}#${name}" ;;
        ss)
            ui="$(printf '%s:%s' "$SS_METHOD" "$id" | base64 -w0 | tr -d '=')"
            echo "ss://${ui}@${host}:${port}?type=ws&security=${sec}&host=${host}&path=%2Fss${tlsq}#${name}" ;;
    esac
}

print_links() {
    local proto="$1" id="$2" name="$3"
    echo
    if tls_up; then
        echo -e "${Y}TLS  (443):${N}"
        echo -e "${G}$(make_link "$proto" "$id" "$name" tls)${N}"
        echo
    else
        warn "Port 443 is NOT available (no SSL certificate, or HAProxy is down)."
        info "Fix: menu → 6 → 6 (DOMAIN & SSL) → 1, then SERVER TOOLS → 10 (self-test)."
    fi
    if [[ "$proto" == "trojan" ]] && ! tls_up; then warn "Trojan needs TLS - the port-80 link below usually does NOT work in v2ray apps."; fi
    echo -e "${Y}Non-TLS (80):${N}"
    echo -e "${G}$(make_link "$proto" "$id" "$name" none)${N}"
}

# ============================================================================
#  XRAY USER MANAGEMENT (generic for vless / vmess / trojan / ss)
# ============================================================================
xray_edit() { ( flock -w 60 8 && _xray_edit "$@" ) 8>"$EG_LOCK"; }
_xray_edit() {   # xray_edit <jq args...> <filter>
    local tmp
    tmp="$(mktemp "$XRAY_CONF.XXXXXX")" || return 1
    if jq "$@" "$XRAY_CONF" > "$tmp" 2>/dev/null && [[ -s "$tmp" ]]; then
        chmod 644 "$tmp"
        cp -f "$XRAY_CONF" "$XRAY_CONF.bak"
        mv -f "$tmp" "$XRAY_CONF"
    else
        rm -f "$tmp"; return 1
    fi
}

restart_xray() {
    systemctl restart xray
    sleep 1
    if ! systemctl is-active --quiet xray; then
        err "Xray failed to start - restoring previous config."
        [[ -f "$XRAY_CONF.bak" ]] && cp -f "$XRAY_CONF.bak" "$XRAY_CONF" && systemctl restart xray
        return 1
    fi
}

xray_user_exists() {  # tag email
    jq -e --arg t "$1" --arg e "$2" '.inbounds[] | select(.tag==$t) | .settings.clients[] | select(.email==$e)' "$XRAY_CONF" >/dev/null 2>&1
}

xray_get_secret() {   # tag email
    jq -r --arg t "$1" --arg e "$2" '.inbounds[] | select(.tag==$t) | .settings.clients[] | select(.email==$e) | (.id // .password)' "$XRAY_CONF" 2>/dev/null
}


xray_create() {   # proto label
    local proto="$1" label="$2" tag="${1}-ws" name days exp id email client
    ui_page "Create $label user"
    ui_in "Username" name
    valid_name "$name" || { err "Invalid name (3-32 chars: letters, numbers, _ -)"; pause; return; }
    email="${name}@${proto}"
    xray_user_exists "$tag" "$email" && { err "User already exists."; pause; return; }
    grep -q "^${proto}|${name}|" "$DB_FILE" 2>/dev/null && { err "'$name' exists but is expired / suspended: renew or delete it."; pause; return; }
    ui_in "Days valid [30]" days; days="${days:-30}"
    [[ "$days" =~ ^[0-9]+$ ]] || { err "Days must be a number."; pause; return; }
    exp="$(date -d "+${days} days" +%F)"
    info "0 = unlimited devices"
    ask_num "Max simultaneous devices" 1 0 100 || { pause; return; }
    local lim="$NUM"

    case "$proto" in
        vless)  id="$(cat /proc/sys/kernel/random/uuid)"
                client="$(jq -nc --arg id "$id" --arg e "$email" '{id:$id,email:$e}')" ;;
        vmess)  id="$(cat /proc/sys/kernel/random/uuid)"
                client="$(jq -nc --arg id "$id" --arg e "$email" '{id:$id,alterId:0,email:$e}')" ;;
        trojan) id="$(cat /proc/sys/kernel/random/uuid | tr -d '-')"
                client="$(jq -nc --arg id "$id" --arg e "$email" '{password:$id,email:$e}')" ;;
        ss)     id="$(cat /proc/sys/kernel/random/uuid | tr -d '-')"
                client="$(jq -nc --arg id "$id" --arg e "$email" --arg m "$SS_METHOD" '{method:$m,password:$id,email:$e}')" ;;
    esac

    xray_edit --arg t "$tag" --argjson c "$client" \
        '(.inbounds[] | select(.tag==$t) | .settings.clients) += [$c]' \
        || { err "Failed to edit Xray config."; pause; return; }
    restart_xray || { pause; return; }
    mkdir -p "$APP_DIR"; echo "${proto}|${name}|${exp}|active" >> "$DB_FILE"
    eg register "$proto" "$name" "$lim" || warn "Device limit not saved."

    echo
    ok "$label user created"
    echo -e "  ${Y}Username :${N} $name"
    echo -e "  ${Y}Secret   :${N} $id"
    echo -e "  ${Y}Expires  :${N} $exp"
    echo -e "  ${Y}Devices  :${N} $([[ $lim -gt 0 ]] && echo "$lim" || echo unlimited)"
    print_links "$proto" "$id" "$name"
    pause
}

xray_delete() {   # proto label
    local proto="$1" label="$2" name
    ui_page "Delete $label user"
    xray_status_list "$proto" "$label" all
    ui_in "Username to delete" name
    valid_name "$name" || { err "Invalid name."; pause; return; }
    grep -q "^${proto}|${name}|" "$DB_FILE" || xray_user_exists "${proto}-ws" "${name}@${proto}" || { err "User not found."; pause; return; }
    confirm "Delete '$name' permanently?" || { warn "Cancelled."; pause; return; }
    if eg delete "$proto" "$name"; then ok "User '$name' deleted."; else err "Delete failed."; fi
    pause
}

xray_list_inline() {  # proto
    local proto="$1" tag="${1}-ws" email name exp n=0
    echo -e "  ${W}#   Username                 Expires${N}"
    while read -r email; do
        [[ -z "$email" ]] && continue
        name="${email%@*}"
        exp="$(grep -F "${proto}|${name}|" "$DB_FILE" 2>/dev/null | head -1 | cut -d'|' -f3)"
        n=$((n+1)); printf "  ${G}%-3s %-24s %s${N}\n" "$n" "$name" "${exp:--}"
    done < <(jq -r --arg t "$tag" '.inbounds[] | select(.tag==$t) | .settings.clients[].email' "$XRAY_CONF" 2>/dev/null)
    [[ $n -eq 0 ]] && echo -e "  ${Y}(no users)${N}"
    echo
}

xray_list() {
    ui_page "$2 users"
    xray_list_inline "$1"; pause
}

xray_show() {
    local proto="$1" tag="${1}-ws" name id
    ui_page "Show $2 link"
    xray_list_inline "$proto"
    ui_in "Username" name
    valid_name "$name" || { err "Invalid name."; pause; return; }
    id="$(xray_get_secret "$tag" "${name}@${proto}")"
    [[ -z "$id" ]] && { err "User not found."; pause; return; }
    echo -e "  ${Y}Secret :${N} $id"
    print_links "$proto" "$id" "$name"
    pause
}


cleanup_expired() {   # locks / parks expired accounts - it never deletes
    eg expire >/dev/null
}

# ============================================================================
#  SSH MANAGER
# ============================================================================





# ============================================================================
#  DOMAIN + SSL
# ============================================================================
domain_setup() {
    local d email
    ui_page "DOMAIN & SSL  ›  SET MAIN DOMAIN"
    if origin_active; then
        info "Cloudflare Origin certificate mode is ON: Certbot is not used."
        info "To use Let's Encrypt instead, delete $APP_DIR/.origin_cert first."
        pause; return
    fi
    ui_in "Domain (e.g. vpn.example.com)" d
    d="$(clean_domain "$d")"
    if cf_ask_token "$d"; then cf_main_record "$d"; fi
    check_domain_dns "$d" || { pause; return; }
    email=""
    info "Updating Nginx and requesting certificate (may take a minute)..."
    if issue_ssl "$d" "$email" >>"$LOG_FILE" 2>&1; then
        echo; ok "SSL installed for $d  (auto-renew is handled by certbot)"
    else
        if ! ssl_fail_hint; then
            err "Certificate request failed. Last log lines:"; tail -8 "$LOG_FILE"
            warn "Make sure ports 80 and 443 are open in your VPS provider's firewall."
        fi
    fi
    pause
}

# ============================================================================
#  MAIN MENU
# ============================================================================
main_menu() {
    local c
    STEP_T=0
    while true; do
        draw_header
        ui_opts "1:SSH Manager" "2:VMess Manager" "3:VLESS Manager" "4:Trojan Manager" "5:Shadowsocks" "6:Settings" "7:UDP Custom" "8:SlowDNS" "9:OpenVPN" "10:Tools" "11:PRO TOOLS" "0:Exit"
        ui_select c
        case "$c" in
            1) ssh_menu ;;
            2) xray_menu vmess  "VMess" ;;
            3) xray_menu vless  "VLESS" ;;
            4) xray_menu trojan "Trojan" ;;
            5) xray_menu ss     "Shadowsocks" ;;
            6) eyad_menu ;;
            7) udpc_menu ;;
            8) sdns_menu ;;
            9) ovpn_menu ;;
            10) tools_menu ;;
            11) pro_menu ;;
            0) clear; exit 0 ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

main() {
    check_root
    if [[ "$1" == "--cleanup" ]]; then cleanup_expired; exit 0; fi
    if [[ "$1" == "--backup"  ]]; then create_backup full && exit 0; exit 1; fi
    case "$1" in
        --auto-backup|--tg-backup) pro_auto_backup; exit $? ;;
        --watchdog)  pro_watchdog_run; exit 0 ;;
        --renew-ssl) pro_renew_ssl; exit $? ;;
        --daily-vip-maintenance) pro_daily_maintenance; exit $? ;;
        --post-boot) pro_post_boot; exit 0 ;;
        --msg-remove) valid_name "$2" && msg_user_remove "$2"; exit 0 ;;
    esac
    if [[ "$1" == "--autostart" ]]; then
        case "$2" in
            off) touch "$APP_DIR/.no_autostart"; echo "auto-open OFF"; exit 0 ;;
            on)  rm -f "$APP_DIR/.no_autostart"; install_autostart; echo "auto-open ON"; exit 0 ;;
            *)   echo "usage: menu --autostart on|off"; exit 1 ;;
        esac
    fi
    if [[ "$1" == "--selftest" ]]; then selftest_run; exit $?; fi
    check_os
    mkdir -p "$APP_DIR"; touch "$DB_FILE"
    if [[ "$1" == "--restore" ]]; then pro_restore "$2" || exit 1; main_menu; return; fi
    if [[ ! -f "$FLAG_FILE" ]]; then
        local first=""
        clear; ui_banner
        ui_opts "1:New installation" "2:Migrate from .enc backup"
        ui_select first
        if [[ "$first" == 2 ]]; then pro_restore "" || exit 1; main_menu; return; fi
        full_install || { err "Installation failed. Check $LOG_FILE"; exit 1; }
    else
        if [[ "$0" != /usr/local/bin/menu ]]; then
            install_shortcut >/dev/null 2>&1    # refresh 'menu' with this (latest) version
        fi
        [[ "$(cat "$APP_DIR/.version" 2>/dev/null)" == "$SCRIPT_BUILD" ]] || upgrade_ssh_ws
    fi
    main_menu
}

# ============================================================================
#  helpers + SSH tools + Xray tools
# ============================================================================
EXPORT_DIR="/root/eyad-exports"
BACKUP_DIR="/root/eyad-backups"
MSG_DIR="$APP_DIR/messages"
XRAY_API="127.0.0.1:10085"
BANNER_CONF="/etc/ssh/sshd_config.d/99-eyadtech-banner.conf"


ensure_pkg() {   # ensure_pkg <package> [command]
    local pkg="$1" cmd="${2:-$1}"
    command -v "$cmd" >/dev/null 2>&1 && return 0
    info "Installing $pkg ..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y "$pkg" >>"$LOG_FILE" 2>&1 \
        && command -v "$cmd" >/dev/null 2>&1
}

ask_num() {      # ask_num "prompt" default min max  ->  NUM
    local v
    ui_in "$1 [$2]" v; v="${v:-$2}"
    if [[ "$v" =~ ^[0-9]+$ ]] && (( v >= $3 && v <= $4 )); then NUM="$v"; return 0; fi
    err "Enter a number between $3 and $4."; return 1
}

rand_pass() { tr -d '-' < /proc/sys/kernel/random/uuid | cut -c1-10; }
mb() { awk -v b="${1:-0}" 'BEGIN{printf "%.1f MB", b/1048576}'; }

save_export() {  # save_export <file> <text>   (root-only file, never logged)
    mkdir -p "$EXPORT_DIR"; chmod 700 "$EXPORT_DIR"
    ( umask 077; printf '%s\n' "$2" > "$1" ); chmod 600 "$1"
}


# ---------------------------------------------------------------------------
#  SSH helpers
# ---------------------------------------------------------------------------
ssh_users() { awk -F: '$3>=1000 && $1!="nobody"{print $1}' /etc/passwd; }

ssh_is_managed() {   # tunnel-only account (never an admin / login user)
    local u="$1" uid sh
    uid="$(id -u "$u" 2>/dev/null)" || return 1
    [[ "$uid" -ge 1000 && "$u" != "nobody" ]] || return 1
    sh="$(getent passwd "$u" | cut -d: -f7)"
    [[ "$sh" == "/bin/false" || "$sh" == "/usr/sbin/nologin" ]] || return 1
    id -nG "$u" | tr ' ' '\n' | grep -qxE 'sudo|admin|root' && return 1
    return 0
}

ssh_exp_days() { getent shadow "$1" 2>/dev/null | cut -d: -f8; }
ssh_exp_text() {
    local d; d="$(ssh_exp_days "$1")"
    if [[ -z "$d" || "$d" == "-1" ]]; then echo "never"; else date -u -d "@$((d*86400))" +%F; fi
}
ssh_is_expired() {
    local d t; d="$(ssh_exp_days "$1")"
    [[ -z "$d" || "$d" == "-1" ]] && return 1
    t=$(( $(date +%s) / 86400 ))
    (( d <= t ))       # same rule as the system: no login from the expiry date on
}
ssh_online() { local c; c="$(pgrep -fc "^sshd: ${1}(@.*)?\$" 2>/dev/null)"; echo "${c:-0}"; }

ssh_limit_get() { local v; v="$(eg limit-get ssh "$1" 2>/dev/null)"; [[ "$v" =~ ^[1-9][0-9]*$ ]] && echo "$v"; }
ssh_limit_set() { eg limit-set ssh "$1" "$2"; }    # user n   (0 = no limit)

ssh_table() {        # ssh_table <all|active|expired|online> [search]
    local mode="$1" q="${2,,}" u n=0 st on lim mark
    printf "  ${W}%-3s %-16s %-11s %-8s %-3s %s${N}\n" "#" "Username" "Expires" "Status" "On" "Lim"
    while read -r u; do
        [[ -z "$u" ]] && continue
        [[ -n "$q" && "${u,,}" != *"$q"* ]] && continue
        if ssh_is_expired "$u"; then st="expired"; elif [[ "$(passwd -S "$u" 2>/dev/null | awk '{print $2}')" == L* ]]; then st="locked"; else st="active"; fi
        on="$(ssh_online "$u")"
        case "$mode" in
            active)  [[ "$st" == "active"  ]] || continue ;;
            expired) [[ "$st" == "expired" ]] || continue ;;
            online)  [[ "$on" -gt 0 ]] || continue ;;
        esac
        lim="$(ssh_limit_get "$u")"; mark=""; ssh_is_managed "$u" || mark="*"
        n=$((n+1))
        printf "  ${G}%-3s %-16s %-11s %-8s %-3s %s${N}\n" "$n" "${u}${mark}" "$(ssh_exp_text "$u")" "$st" "$on" "${lim:--}"
    done < <(ssh_users)
    [[ $n -eq 0 ]] && echo -e "  ${Y}(none)${N}"
    echo -e "  ${Y}* = protected account (not managed by this script)${N}"
}
ssh_list_inline() { ssh_table all; echo; }



ssh_bulk() {
    local prefix cnt days lim i u p out="" f
    ui_page "Bulk create SSH users"
    ui_in "Username prefix (e.g. eyad)" prefix
    valid_name "${prefix}01" || { err "Invalid prefix."; pause; return; }
    ask_num "How many accounts" 5 1 100 || { pause; return; }; cnt="$NUM"
    ask_num "Days valid" 30 1 3650 || { pause; return; }; days="$NUM"
    ask_num "Max simultaneous devices (0 = unlimited)" 1 0 100 || { pause; return; }; lim="$NUM"
    confirm "Create $cnt accounts (${prefix}01 ...)?" || { warn "Cancelled."; pause; return; }
    for ((i=1; i<=cnt; i++)); do
        u="$(printf '%s%02d' "$prefix" "$i")"
        if id "$u" &>/dev/null; then warn "skip $u (exists)"; continue; fi
        p="$(rand_pass)"
        if ssh_add_user "$u" "$p" "$days" "$lim"; then
            out+="${u} | ${p} | $(ssh_exp_text "$u")"$'\n'
        else
            err "failed: $u"
        fi
    done
    echo; echo -e "  ${W}Username | Password | Expires${N}"; echo -e "${G}${out}${N}"
    if [[ -n "$out" ]] && confirm "Save to a file (root-only, chmod 600)?"; then
        f="$EXPORT_DIR/ssh-bulk-$(date +%F-%H%M).txt"
        save_export "$f" "Host: $(get_host)  Ports: 80 / 443 / 22"$'\n'"$out"
        ok "Saved: $f"
    fi
    pause
}

ssh_delete() {
    local u
    ui_page "Delete SSH user"
    ssh_list_inline
    ui_in "Username to delete" u
    valid_name "$u" || { err "Invalid name."; pause; return; }
    ssh_is_managed "$u" || { err "User not found or protected."; pause; return; }
    confirm "Delete '$u' permanently?" || { warn "Cancelled."; pause; return; }
    if eg delete ssh "$u"; then ok "User '$u' deleted."; else err "Delete failed."; fi
    pause
}

ssh_edit() {
    local u c p
    ui_page "Edit SSH user"
    ssh_list_inline
    ui_in "Username" u
    if ! { valid_name "$u" && ssh_is_managed "$u"; }; then err "User not found or protected."; pause; return; fi
    echo -e "  ${G}1)${N} Change password       ${G}2)${N} Set expiry (days from today)"
    echo -e "  ${G}3)${N} Connection limit      ${G}4)${N} Lock / Unlock"
    ui_select c
    case "$c" in
        1) ui_in "New password (empty = random)" p; [[ -z "$p" ]] && p="$(rand_pass)"
           if echo "${u}:${p}" | chpasswd; then ssh_acc_save "$u" "$p"; ok "Password changed."; echo -e "  ${Y}New password:${N} $p"; else err "Failed."; fi ;;
        2) ask_num "Days from today" 30 1 3650 || { pause; return; }
           if chage -E "$(date -d "+${NUM} days" +%F)" "$u" && eg restore ssh "$u"; then ok "Active. Expires: $(ssh_exp_text "$u")"; else err "Failed."; fi ;;
        3) ask_num "Max connections (0 = unlimited)" 0 0 100 || { pause; return; }
           ssh_limit_set "$u" "$NUM" && ok "Limit saved." ;;
        4) if passwd -S "$u" 2>/dev/null | awk '{print $2}' | grep -q '^L'; then
               if eg restore ssh "$u"; then ok "Account unlocked."; else err "Not unlocked."; fi
           else
               if eg suspend ssh "$u" suspended; then ok "Account locked."; else err "Failed."; fi
           fi ;;
        *) warn "Invalid option" ;;
    esac
    pause
}

ssh_renew() {
    local u d t base
    ui_page "Renew SSH user"
    ssh_list_inline
    ui_in "Username" u
    if ! { valid_name "$u" && ssh_is_managed "$u"; }; then err "User not found or protected."; pause; return; fi
    ask_num "Add days" 30 1 3650 || { pause; return; }
    d="$(ssh_exp_days "$u")"; t=$(( $(date +%s) / 86400 ))
    if [[ -z "$d" || "$d" == "-1" || "$d" -lt "$t" ]]; then base="$t"; else base="$d"; fi
    if chage -E "$(date -u -d "@$(( (base + NUM) * 86400 ))" +%F)" "$u" && eg restore ssh "$u"; then
        ok "New expiry: $(ssh_exp_text "$u") - account active, same password."
    else err "Renewal failed."; fi
    pause
}

ssh_search() {
    local q
    ui_page "Search SSH user"
    ui_in "Username (or part of it)" q
    echo; ssh_table all "$q"; pause
}


# connection limiter: kills the oldest extra SSH connections (checks every 20s)
setup_ssh_limiter() { eg_setup; }    # replaced by the Python limiter + bot

# ---------------------------------------------------------------------------
#  Xray helpers (VMess / VLESS / Trojan / Shadowsocks)
# ---------------------------------------------------------------------------
xray_stats_enabled() { jq -e '.api' "$XRAY_CONF" >/dev/null 2>&1; }

xray_enable_stats() {    # idempotent: per-user traffic counters
    [[ -f "$XRAY_CONF" ]] || return 1
    xray_stats_enabled && return 0
    xray_edit '
      .stats = {} |
      .api = {"tag":"api","services":["StatsService"]} |
      .policy = ((.policy // {}) | .levels = ((.levels // {}) | .["0"] = (((.["0"]) // {}) + {"statsUserUplink":true,"statsUserDownlink":true}))) |
      .inbounds += [{"tag":"api","listen":"127.0.0.1","port":10085,"protocol":"dokodemo-door","settings":{"address":"127.0.0.1"}}] |
      .routing = ((.routing // {}) | .rules = ((.rules // []) + [{"type":"field","inboundTag":["api"],"outboundTag":"api"}]))
    ' || return 1
    restart_xray
}

xray_status_list() {   # proto label mode(all|active|expired|suspended)
    local proto="$1" mode="$3" n=0 p name exp st m
    local -A state=()
    while IFS='|' read -r p name m st; do [[ "$p" == "$proto" ]] && state[$name]="$st"; done < <(eg list)
    printf "  ${W}%-3s %-18s %-11s %s${N}\n" "#" "Username" "Expires" "State"
    while IFS='|' read -r p name exp _; do
        [[ "$p" == "$proto" ]] || continue
        st="${state[$name]:-active}"
        [[ "$mode" == "all" || "$st" == "$mode" || ( "$mode" == suspended && "$st" == limit ) ]] || continue
        n=$((n+1)); printf "  ${G}%-3s %-18s %-11s %s${N}\n" "$n" "$name" "$exp" "$(eg_state_label "$st")"
    done < "$DB_FILE"
    [[ $n -eq 0 ]] && echo -e "  ${Y}(none)${N}"
    echo
}

xray_account_text() {  # proto secret name
    local proto="$1" id="$2" name="$3"
    echo "EYAD TECH - ${proto^^} account"
    echo "Username : $name"
    echo "Secret   : $id"
    echo "Host     : $(get_host)"
    if tls_up; then echo; echo "TLS (443):"; make_link "$proto" "$id" "$name" tls; fi
    echo; echo "Non-TLS (80):"; make_link "$proto" "$id" "$name" none
    if [[ -s "$MSG_DIR/proto_${proto}.txt" ]]; then echo; cat "$MSG_DIR/proto_${proto}.txt"; fi
}

xray_conn_info() {   # proto label
    local proto="$1" path host
    case "$proto" in vless) path=/vless ;; vmess) path=/vmess ;; trojan) path=/trojan ;; ss) path=/ss ;; esac
    host="$(get_host)"
    ui_page "$2 connection settings"
    echo -e "  ${Y}Address   :${N} $host"
    echo -e "  ${Y}Port TLS  :${N} 443 $(tls_up || echo '(NOT available: needs SSL)')"
    echo -e "  ${Y}Port plain:${N} 80, 8080, 8880, 2052, 2082, 2086, 2095"
    echo -e "  ${Y}Network   :${N} ws"
    echo -e "  ${Y}Path      :${N} $path"
    echo -e "  ${Y}Host/SNI  :${N} $host"
    [[ "$proto" == "ss" ]] && echo -e "  ${Y}Method    :${N} $SS_METHOD"
    [[ "$proto" == "vmess" ]] && echo -e "  ${Y}AlterId   :${N} 0   ${Y}Security:${N} auto"
    [[ "$proto" == "vless" ]] && echo -e "  ${Y}Encryption:${N} none"
    pause
}

xray_edit_user() {   # proto label
    local proto="$1" label="$2" tag="${1}-ws" name email c today cur base exp id
    ui_page "Edit $label user"
    xray_status_list "$proto" "$label" all
    ui_in "Username" name
    valid_name "$name" || { err "Invalid name."; pause; return; }
    email="${name}@${proto}"
    grep -q "^${proto}|${name}|" "$DB_FILE" || xray_user_exists "$tag" "$email" || { err "User not found."; pause; return; }
    echo -e "  ${G}1)${N} Extend validity (add days)   ${G}2)${N} Regenerate secret"
    ui_select c
    case "$c" in
        1) ask_num "Add days" 30 1 3650 || { pause; return; }
           today="$(date +%F)"
           cur="$(grep "^${proto}|${name}|" "$DB_FILE" 2>/dev/null | head -1 | cut -d'|' -f3)"
           if [[ -z "$cur" || "$cur" < "$today" ]]; then base="$today"; else base="$cur"; fi
           exp="$(date -d "$base +${NUM} days" +%F)"
           sed -i "/^${proto}|${name}|/d" "$DB_FILE"; echo "${proto}|${name}|${exp}|expired" >> "$DB_FILE"
           if eg restore "$proto" "$name"; then ok "New expiry: $exp - account active, same config."
           else err "Expiry saved ($exp) but the account could not be re-activated."; fi ;;
        2) xray_user_exists "$tag" "$email" || { err "Renew / resume the account first."; pause; return; }
           case "$proto" in
               vless|vmess) id="$(cat /proc/sys/kernel/random/uuid)" ;;
               *)           id="$(tr -d '-' < /proc/sys/kernel/random/uuid)" ;;
           esac
           if xray_edit --arg t "$tag" --arg e "$email" --arg id "$id" \
                '(.inbounds[] | select(.tag==$t) | .settings.clients[] | select(.email==$e)) |= (if has("id") then .id=$id else .password=$id end)' \
              && restart_xray; then
               ok "Secret regenerated (old links stop working)."; print_links "$proto" "$id" "$name"
           else err "Failed."; fi ;;
        *) warn "Invalid option" ;;
    esac
    pause
}

xray_suspend() {     # proto label  (toggle suspend / resume)
    local proto="$1" label="$2" name
    ui_page "Suspend / Resume $label user"
    xray_status_list "$proto" "$label" all
    ui_in "Username" name
    valid_name "$name" || { err "Invalid name."; pause; return; }
    if xray_user_exists "${proto}-ws" "${name}@${proto}"; then
        if eg suspend "$proto" "$name" suspended; then ok "User suspended (connections stop; data kept)."; else err "Failed."; fi
    elif grep -q "^${proto}|${name}|" "$DB_FILE" 2>/dev/null; then
        if eg restore "$proto" "$name"; then ok "User resumed."; else err "Not resumed."; fi
    else
        err "User not found."
    fi
    pause
}

xray_traffic() {     # proto label
    local proto="$1" tag="${1}-ws" raw email up dn tu=0 td=0
    ui_page "$2 traffic usage"
    if ! xray_stats_enabled; then
        warn "Traffic stats are not enabled yet."
        confirm "Enable now (restarts Xray)?" && xray_enable_stats || { pause; return; }
    fi
    raw="$(/usr/local/bin/xray api statsquery -s "$XRAY_API" -pattern "user>>>" 2>/dev/null)"
    if [[ -z "$raw" ]]; then err "Could not read stats from Xray (is it running?)."; pause; return; fi
    printf "  ${W}%-18s %12s %12s${N}\n" "User" "Upload" "Download"
    while read -r email; do
        [[ -z "$email" ]] && continue
        up="$(jq -r --arg n "user>>>${email}>>>traffic>>>uplink"   '[.stat[]? | select(.name==$n) | (.value // 0 | tonumber)] | add // 0' <<<"$raw")"
        dn="$(jq -r --arg n "user>>>${email}>>>traffic>>>downlink" '[.stat[]? | select(.name==$n) | (.value // 0 | tonumber)] | add // 0' <<<"$raw")"
        tu=$((tu+up)); td=$((td+dn))
        printf "  ${G}%-18s %12s %12s${N}\n" "${email%@*}" "$(mb "$up")" "$(mb "$dn")"
    done < <(jq -r --arg t "$tag" '.inbounds[] | select(.tag==$t) | .settings.clients[].email' "$XRAY_CONF")
    printf "  ${W}%-18s %12s %12s${N}\n" "TOTAL" "$(mb "$tu")" "$(mb "$td")"
    echo
    confirm "Reset all counters?" && /usr/local/bin/xray api statsquery -s "$XRAY_API" -pattern "user>>>" -reset >/dev/null 2>&1 && ok "Counters reset."
    pause
}

xray_export_account() {   # proto label
    local proto="$1" tag="${1}-ws" name id txt f link
    ui_page "Export $2 account"
    xray_list_inline "$proto"
    ui_in "Username" name
    valid_name "$name" || { err "Invalid name."; pause; return; }
    id="$(xray_get_secret "$tag" "${name}@${proto}")"
    [[ -z "$id" ]] && { err "User not found."; pause; return; }
    txt="$(xray_account_text "$proto" "$id" "$name")"
    f="$EXPORT_DIR/${proto}-${name}-$(date +%F).txt"
    save_export "$f" "$txt"
    echo; echo -e "${G}${txt}${N}"; echo; ok "Saved: $f  (root-only)"
    if confirm "Show QR code?"; then
        if tls_up; then link="$(make_link "$proto" "$id" "$name" tls)"; else link="$(make_link "$proto" "$id" "$name" none)"; fi
        if ensure_pkg qrencode; then qrencode -t ansiutf8 "$link"; else warn "qrencode not available."; fi
    fi
    pause
}

xray_export_all() {   # proto label
    local proto="$1" tag="${1}-ws" email name id out="" f n=0
    ui_page "Export all $2 accounts"
    while read -r email; do
        [[ -z "$email" ]] && continue
        name="${email%@*}"; id="$(xray_get_secret "$tag" "$email")"
        out+="$(xray_account_text "$proto" "$id" "$name")"$'\n'"----------------------------------------"$'\n'
        n=$((n+1))
    done < <(jq -r --arg t "$tag" '.inbounds[] | select(.tag==$t) | .settings.clients[].email' "$XRAY_CONF")
    [[ $n -eq 0 ]] && { warn "No accounts."; pause; return; }
    f="$EXPORT_DIR/${proto}-all-$(date +%F-%H%M).txt"
    save_export "$f" "$out"
    ok "$n accounts exported: $f  (root-only; contains secrets)"
    pause
}


# ============================================================================
#  DOMAIN & SSL  /  SYSTEM MONITOR  /  SECURITY
# ============================================================================

# ---------------------------- DOMAIN & SSL ----------------------------------
is_cf_ip() {   # 0 if the IP is (very likely) a Cloudflare proxy address
    case "$1" in
        104.1[6-9].*|104.2[0-9].*|104.3[01].*|172.6[4-9].*|172.7[01].*|162.15[89].*|141.101.*|108.162.*|\
        188.114.*|190.93.*|103.21.244.*|103.22.20[0-3].*|103.31.[4-7].*|173.245.*|198.41.*|131.0.7[2-5].*|197.234.24[0-3].*)
            return 0 ;;
    esac
    return 1
}

domains_all() {
    local p; p="$(get_domain)"
    [[ -n "$p" ]] && echo "$p"
    [[ -s "$APP_DIR/domains" ]] && cat "$APP_DIR/domains"
    return 0
}


dm_list() {
    ui_page "Domains"
    echo -e "  ${Y}Main :${N} ${G}$(get_domain || true)${N}"
    if [[ -s "$APP_DIR/domains" ]]; then
        while read -r d; do echo -e "  ${Y}Extra:${N} ${G}$d${N}"; done < "$APP_DIR/domains"
    else
        echo -e "  ${Y}Extra:${N} (none)"
    fi
    pause
}

dm_add() {
    local d
    ui_page "Add extra domain"
    [[ -z "$(get_domain)" ]] && { err "Set the main domain first (option 1)."; pause; return; }
    ui_in "Extra domain" d; d="$(clean_domain "$d")"
    domains_all | grep -qx "$d" && { err "Domain already added."; pause; return; }
    check_domain_dns "$d" || { pause; return; }
    echo "$d" >> "$APP_DIR/domains"
    info "Requesting certificate for all domains..."
    if reissue_all; then ok "Domain added and SSL updated."
    else
        sed -i "/^${d//./\\.}\$/d" "$APP_DIR/domains"
        err "Failed. Last log lines:"; tail -6 "$LOG_FILE"
    fi
    pause
}

dm_remove() {
    local d
    ui_page "Remove extra domain"
    [[ -s "$APP_DIR/domains" ]] || { warn "No extra domains."; pause; return; }
    cat "$APP_DIR/domains" | sed 's/^/  /'; echo
    ui_in "Domain to remove" d; d="${d,,}"
    grep -qx "$d" "$APP_DIR/domains" || { err "Not in the list."; pause; return; }
    confirm "Remove $d from Nginx?" || { pause; return; }
    sed -i "/^${d//./\\.}\$/d" "$APP_DIR/domains"
    write_nginx_conf "$(domains_all | tr '\n' ' ')" >>"$LOG_FILE" 2>&1
    haproxy_apply >>"$LOG_FILE" 2>&1
    ok "Removed. (The certificate keeps the old name until the next re-issue.)"
    pause
}

dm_dns() {
    local d t a ip
    ui_page "DNS records"
    ui_in "Domain [$(get_domain)]" d; d="${d:-$(get_domain)}"; d="${d,,}"
    valid_domain "$d" || { err "Invalid domain."; pause; return; }
    ip="$(get_ip)"; echo -e "  ${Y}Server IP:${N} $ip"
    for t in A AAAA CNAME NS; do
        echo -e "  ${Y}${t}:${N} $(dig +short "$t" "$d" 2>/dev/null | tr '\n' ' ')"
    done
    a="$(dig +short A "$d" 2>/dev/null | grep -E '^[0-9.]+$' | head -1)"
    if [[ -z "$a" ]]; then warn "No A record found."
    elif [[ "$a" == "$ip" ]]; then ok "A record points to this server (DNS only)."
    elif is_cf_ip "$a"; then warn "Resolves to Cloudflare (orange cloud = proxied)."
    else warn "A record points to another IP."; fi
    pause
}

dm_verify() {
    local d
    ui_page "Verify domain -> server"
    ui_in "Domain [$(get_domain)]" d; d="${d:-$(get_domain)}"; d="${d,,}"
    check_domain_dns "$d"
    pause
}

dm_install() {
    ui_page "Install / re-issue SSL"
    [[ -z "$(get_domain)" ]] && { err "Set the main domain first (option 1)."; pause; return; }
    check_domain_dns "$(get_domain)" || { pause; return; }
    info "Requesting certificate (may take a minute)..."
    if reissue_all; then ok "SSL installed."; else err "Failed. Last log lines:"; tail -6 "$LOG_FILE"; fi
    pause
}

dm_renew() {
    ui_page "Renew SSL now"
    if origin_active; then info "Cloudflare Origin certificate: nothing to renew (option 12 shows its expiry)."; pause; return; fi
    if certbot renew --no-random-sleep-on-renew 2>&1 | tail -12; then systemctl reload nginx 2>/dev/null; fi
    pause
}

dm_auto() {
    ui_page "Auto-renew"
    if origin_active; then info "Origin mode: certbot.timer stays OFF on purpose (it would not touch the Origin certificate)."; pause; return; fi
    mkdir -p /etc/letsencrypt/renewal-hooks/deploy
    install_cert_hook; pro_install_ssl_hooks
    systemctl enable --now certbot.timer >/dev/null 2>&1
    echo -e "  ${Y}certbot.timer:${N} $(systemctl is-active certbot.timer 2>/dev/null) / $(systemctl is-enabled certbot.timer 2>/dev/null)"
    systemctl list-timers certbot.timer --no-pager 2>/dev/null | head -3
    confirm "Run a renewal dry-run test?" && certbot renew --dry-run 2>&1 | tail -8
    pause
}

dm_expiry() {
    local c d end left
    ui_page "Certificates"
    for c in /etc/letsencrypt/live/*/cert.pem; do
        [[ -f "$c" ]] || continue
        d="$(basename "$(dirname "$c")")"
        end="$(openssl x509 -enddate -noout -in "$c" | cut -d= -f2)"
        left=$(( ( $(date -d "$end" +%s) - $(date +%s) ) / 86400 ))
        if (( left < 15 )); then echo -e "  ${R}$d${N}  expires $(date -d "$end" +%F)  (${left} days left!)"
        else echo -e "  ${G}$d${N}  expires $(date -d "$end" +%F)  (${left} days left)"; fi
        echo -e "    ${Y}names:${N} $(openssl x509 -noout -ext subjectAltName -in "$c" 2>/dev/null | tail -1 | sed 's/DNS://g; s/^ *//')"
    done
    [[ -f /etc/letsencrypt/live/$(get_domain)/cert.pem ]] || warn "No certificate found for the main domain."
    pause
}

dm_https() {
    local d r
    ui_page "Check HTTPS"
    ui_in "Domain [$(get_domain)]" d; d="${d:-$(get_domain)}"
    valid_domain "${d,,}" || { err "Invalid domain."; pause; return; }
    r="$(curl -s -o /dev/null --max-time 10 -w '%{http_code} %{ssl_verify_result} %{time_total}s' "https://${d}/" 2>/dev/null)"
    if [[ -z "$r" || "$r" == 000* ]]; then err "HTTPS connection failed."; else
        echo -e "  ${Y}HTTP code / TLS verify / time:${N} $r"
        [[ "$r" == *" 0 "* ]] && ok "HTTPS OK, certificate is valid." || warn "Certificate not verified (code != 0)."
    fi
    pause
}


# ---------------------------- SYSTEM MONITOR --------------------------------
cpu_usage() {
    local u1 n1 s1 i1 w1 x1 y1 z1 u2 n2 s2 i2 w2 x2 y2 z2 t1 t2
    read -r _ u1 n1 s1 i1 w1 x1 y1 z1 _ < /proc/stat; sleep 1
    read -r _ u2 n2 s2 i2 w2 x2 y2 z2 _ < /proc/stat
    t1=$((u1+n1+s1+i1+w1+x1+y1+z1)); t2=$((u2+n2+s2+i2+w2+x2+y2+z2))
    awk -v dt=$((t2-t1)) -v di=$(( (i2+w2) - (i1+w1) )) 'BEGIN{ if (dt<=0) print "0.0"; else printf "%.1f", (dt-di)*100/dt }'
}

main_iface() { ip route show default 2>/dev/null | awk '{print $5; exit}'; }

net_bytes() {   # iface -> "rx tx"
    awk -v i="$1:" '$1==i {print $2, $10}' /proc/net/dev
}

net_rate() {    # iface -> prints "down/s up/s" (1s sample)
    local a b rx1 tx1 rx2 tx2
    read -r rx1 tx1 <<<"$(net_bytes "$1")"; sleep 1; read -r rx2 tx2 <<<"$(net_bytes "$1")"
    awk -v d=$((rx2-rx1)) -v u=$((tx2-tx1)) 'BEGIN{printf "down %.1f KB/s  up %.1f KB/s", d/1024, u/1024}'
}

mon_overview() {
    local cpu
    ui_page "System overview"
    cpu="$(cpu_usage)"
    echo -e "  ${Y}CPU usage  :${N} ${cpu}%   ($(nproc) cores)"
    echo -e "  ${Y}Load avg   :${N} $(cut -d' ' -f1-3 /proc/loadavg)"
    echo -e "  ${Y}RAM        :${N} $(free -m | awk '/^Mem:/{printf "%s / %s MB (%.0f%%)", $3, $2, $3*100/$2}')"
    echo -e "  ${Y}Swap       :${N} $(free -m | awk '/^Swap:/{ if ($2>0) printf "%s / %s MB", $3, $2; else print "none"}')"
    echo -e "  ${Y}Disk /     :${N} $(df -h / | awk 'NR==2{printf "%s used of %s (%s)", $3, $2, $5}')"
    echo -e "  ${Y}Uptime     :${N} $(uptime -p | sed 's/^up //')"
    echo -e "  ${Y}Public IP  :${N} $(get_ip)"
    echo -e "  ${Y}Ubuntu     :${N} $(lsb_release -ds 2>/dev/null | tr -d '"')   kernel $(uname -r)"
    pause
}

mon_network() {
    local i; i="$(main_iface)"
    ui_page "Network traffic"
    [[ -z "$i" ]] && { err "No default interface."; pause; return; }
    read -r rx tx <<<"$(net_bytes "$i")"
    echo -e "  ${Y}Interface   :${N} $i"
    echo -e "  ${Y}Total since boot:${N} down $(mb "$rx")   up $(mb "$tx")"
    echo -e "  ${Y}Now (1s)    :${N} $(net_rate "$i")"
    pause
}

mon_services() {
    local s st
    ui_page "Running services"
    for s in xray nginx haproxy ssh eyad-ws-ssh eyadtech-limiter fail2ban ufw cron certbot.timer; do
        st="$(systemctl is-active "$s" 2>/dev/null)"
        if [[ "$st" == "active" ]]; then printf "  ${G}%-16s %s${N}\n" "$s" "active"
        else printf "  ${Y}%-16s %s${N}\n" "$s" "${st:-not installed}"; fi
    done
    pause
}

mon_connections() {
    local p
    ui_page "Active connections"
    echo -e "  ${Y}Total established:${N} $(ss -Htn state established 2>/dev/null | wc -l)"
    for p in 22 80 443 8080; do
        echo -e "  ${Y}Port $p:${N} $(ss -Htn state established "( sport = :$p )" 2>/dev/null | wc -l)"
    done
    echo -e "\n  ${W}Top client IPs (ports 80/443):${N}"
    ss -Htn state established '( sport = :80 or sport = :443 )' 2>/dev/null | awk '{print $4}' \
        | sed -E 's/:[0-9]+$//; s/^\[::ffff:(.*)\]$/\1/; s/[][]//g' | sort | uniq -c | sort -rn | head -8 \
        | awk '{printf "    %-5s %s\n", $1, $2}'
    pause
}

mon_speed() {
    local d u
    ui_page "Network speed test"
    echo -e "  ${Y}Latency (1.1.1.1):${N} $(ping -c3 -q 1.1.1.1 2>/dev/null | awk -F'/' '/rtt|round-trip/{print $5" ms"}')"
    info "Download test (10s max)..."
    d="$(curl -s -o /dev/null --max-time 10 -w '%{speed_download}' 'https://speed.cloudflare.com/__down?bytes=100000000' 2>/dev/null)"
    echo -e "  ${Y}Download:${N} $(awk -v s="${d:-0}" 'BEGIN{printf "%.1f Mbit/s", s*8/1000000}')"
    info "Upload test (15s max)..."
    u="$(head -c 25000000 /dev/zero | curl -s -o /dev/null --max-time 15 -X POST --data-binary @- -w '%{speed_upload}' 'https://speed.cloudflare.com/__up' 2>/dev/null)"
    echo -e "  ${Y}Upload  :${N} $(awk -v s="${u:-0}" 'BEGIN{printf "%.1f Mbit/s", s*8/1000000}')"
    pause
}

mon_live() {
    local k i cpu
    i="$(main_iface)"
    while true; do
        clear
        cpu="$(cpu_usage)"
        echo -e "${Y}  EYAD TECH - live monitor  (press any key to exit)${N}\n"
        echo -e "  ${Y}CPU     :${N} ${cpu}%    ${Y}Load:${N} $(cut -d' ' -f1-3 /proc/loadavg)"
        echo -e "  ${Y}RAM     :${N} $(free -m | awk '/^Mem:/{printf "%s / %s MB (%.0f%%)", $3, $2, $3*100/$2}')"
        echo -e "  ${Y}Disk /  :${N} $(df -h / | awk 'NR==2{print $5" used"}')"
        echo -e "  ${Y}Network :${N} $(net_rate "$i")"
        echo -e "  ${Y}Conns   :${N} $(ss -Htn state established 2>/dev/null | wc -l) established"
        echo -e "\n  ${W}Top processes${N}"
        ps -eo comm,%cpu,%mem --sort=-%cpu 2>/dev/null | head -6 | awk '{printf "    %-18s %5s%% CPU %5s%% MEM\n", $1, $2, $3}'
        read -rsn1 -t 2 k && break
    done
}


# ------------------------------- SECURITY -----------------------------------
auth_lines() {   # recent sshd auth lines (journal or auth.log)
    if [[ -f /var/log/auth.log ]]; then tail -n 30000 /var/log/auth.log
    else journalctl -u ssh -u sshd --no-pager -o cat -n 30000 2>/dev/null; fi
}

fail_ips() {     # prints "count ip"
    auth_lines | grep -E 'Failed password|Invalid user|authentication failure|Connection closed by invalid user' \
        | grep -oE 'from ([0-9]{1,3}\.){3}[0-9]{1,3}' | awk '{print $2}' | sort | uniq -c | sort -rn
}

sec_status() {
    local pa pr
    ui_page "Protection status"
    pa="$(sshd -T 2>/dev/null | awk '/^passwordauthentication /{print $2}')"
    pr="$(sshd -T 2>/dev/null | awk '/^permitrootlogin /{print $2}')"
    echo -e "  ${Y}UFW firewall      :${N} $(ufw status 2>/dev/null | head -1 | sed 's/Status: //')"
    echo -e "  ${Y}Fail2Ban          :${N} $(systemctl is-active fail2ban 2>/dev/null)"
    echo -e "  ${Y}SSH password auth :${N} ${pa:-?}   ${Y}Root login:${N} ${pr:-?}"
    echo -e "  ${Y}Auto security upd.:${N} $(systemctl is-enabled unattended-upgrades 2>/dev/null || echo not-installed)"
    echo -e "  ${Y}Failed logins     :${N} $(fail_ips | awk '{s+=$1} END{print s+0}') recent attempts from $(fail_ips | wc -l) IPs"
    echo -e "  ${Y}Listening ports   :${N} $(ss -Htln | awk '{print $4}' | sed 's/.*://' | sort -un | tr '\n' ' ')"
    echo -e "\n  ${C}Note:${N} SSH users connecting through port 80/443 appear as 127.0.0.1 in SSH logs."
    pause
}

sec_failed() {
    ui_page "Failed login attempts (top IPs)"
    printf "  ${W}%-8s %s${N}\n" "Count" "IP"
    fail_ips | head -15 | awk '{printf "  %-8s %s\n", $1, $2}'
    [[ -z "$(fail_ips | head -1)" ]] && echo -e "  ${G}No failed attempts found.${N}"
    pause
}

sec_history() {
    ui_page "SSH login history"
    last -n 20 -a 2>/dev/null | head -22
    echo; echo -e "  ${W}Failed (btmp):${N}"; lastb -n 10 2>/dev/null | head -12
    pause
}

sec_suspicious() {
    local th ip
    ui_page "Suspicious login attempts"
    ask_num "Flag IPs with at least N failures" 10 1 1000 || { pause; return; }; th="$NUM"
    fail_ips | awk -v t="$th" '$1>=t {printf "  %-8s %s\n", $1, $2}'
    echo; echo -e "  ${Y}Invalid users tried:${N}"
    auth_lines | grep -oE 'Invalid user [^ ]+' | awk '{print $3}' | sort | uniq -c | sort -rn | head -8 | awk '{printf "    %-6s %s\n", $1, $2}'
    echo
    ui_in "IP to block with UFW (empty = skip)" ip
    if [[ -n "$ip" ]]; then
        if [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] && confirm "Block $ip?"; then ufw deny from "$ip" >>"$LOG_FILE" 2>&1 && ok "Blocked $ip."; else warn "Skipped."; fi
    fi
    pause
}

f2b_install() {   # [maxretry] [bantime]
    local ign="127.0.0.1/8 ::1" sp
    ensure_pkg fail2ban fail2ban-client || { err "Could not install fail2ban."; return 1; }
    [[ -n "$SSH_CLIENT" ]] && ign+=" ${SSH_CLIENT%% *}"
    sp="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; sp="${sp:-22}"
    cat > /etc/fail2ban/jail.d/eyadtech.local <<EOF
[DEFAULT]
ignoreip = $ign

[sshd]
enabled = true
port = $sp
backend = systemd
maxretry = ${1:-5}
findtime = 10m
bantime = ${2:-1h}
EOF
    systemctl enable fail2ban >/dev/null 2>&1; systemctl restart fail2ban
}


sec_updates() {
    local n
    ui_page "Security updates"
    info "Checking (apt update)..."
    apt-get update -y >>"$LOG_FILE" 2>&1
    n="$(apt-get -s dist-upgrade 2>/dev/null | grep '^Inst' | grep -ci security)"
    echo -e "  ${Y}Pending security updates:${N} ${n:-0}"
    apt-get -s dist-upgrade 2>/dev/null | grep '^Inst' | grep -i security | awk '{print "    "$2}' | head -15
    echo
    if [[ "${n:-0}" -gt 0 ]] && confirm "Install security updates now?"; then
        ensure_pkg unattended-upgrades unattended-upgrade && unattended-upgrade -v 2>&1 | tail -5
        ok "Done. Reboot may be required (check /var/run/reboot-required)."
    fi
    if confirm "Enable automatic daily security updates?"; then
        ensure_pkg unattended-upgrades unattended-upgrade
        printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > /etc/apt/apt.conf.d/20auto-upgrades
        ok "Enabled."
    fi
    [[ -f /var/run/reboot-required ]] && warn "Reboot required."
    pause
}

sec_ports() {
    ui_page "Open (listening) ports"
    ss -tulpn 2>/dev/null | awk 'NR==1{printf "  %-5s %-24s %s\n", "Proto","Local address","Process"} NR>1{printf "  %-5s %-24s %s\n", $1, $5, $7}' | head -30
    pause
}

sec_users() {
    local c u
    while true; do
        ui_page "Users & permissions"
        printf "  ${W}%-14s %-6s %-9s %s${N}\n" "User" "UID" "State" "Groups"
        awk -F: '$3==0 || ($3>=1000 && $1!="nobody"){print $1, $3}' /etc/passwd | while read -r u id; do
            printf "  ${G}%-14s %-6s %-9s %s${N}\n" "$u" "$id" "$(passwd -S "$u" 2>/dev/null | awk '{print ($2=="L")?"locked":"open"}')" "$(id -nG "$u" | tr ' ' ',')"
        done
        echo; echo -e "  ${G}1)${N} Lock user  ${G}2)${N} Unlock user  ${G}3)${N} Add to sudo  ${G}4)${N} Remove from sudo  ${R}0)${N} Back"
        ui_select c
        case "$c" in
            1|2|3|4)
                ui_in "Username" u
                if [[ "$u" == "root" ]] || ! valid_name "$u" || ! id "$u" &>/dev/null; then err "Invalid or protected user."; pause; continue; fi
                case "$c" in
                    1) confirm "Lock $u?" && usermod -L "$u" && pkill -KILL -u "$u" 2>/dev/null && ok "Locked." ;;
                    2) usermod -U "$u" && ok "Unlocked." ;;
                    3) confirm "Give $u full sudo (admin) rights?" && usermod -aG sudo "$u" && ok "Added to sudo." ;;
                    4) if [[ "$(getent group sudo | cut -d: -f4 | tr ',' '\n' | grep -vc "^$u\$")" -lt 1 ]]; then err "Refused: $u is the only sudo user."
                       else confirm "Remove $u from sudo?" && gpasswd -d "$u" sudo >/dev/null && ok "Removed."; fi ;;
                esac; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}


# ============================================================================
#  BACKUP & RESTORE  /  FIREWALL  /  LOGS  /  SERVER TOOLS
# ============================================================================

# ---------------------------- BACKUP & RESTORE ------------------------------
backup_keep() {
    local k; k="$(awk -F= '/^KEEP=/{print $2}' "$APP_DIR/backup.conf" 2>/dev/null)"
    [[ "$k" =~ ^[0-9]+$ ]] && echo "$k" || echo 7
}

backup_prune() {
    local keep; keep="$(backup_keep)"
    ls -1t "$BACKUP_DIR"/eyad-* 2>/dev/null | tail -n +$((keep+1)) | xargs -r rm -f
}

backup_staging() {   # <dir> <full|db>
    local st="$1" mode="$2" u
    mkdir -p "$st"/{eyadtech,xray,nginx,ssh,misc}
    cp -a "$APP_DIR/." "$st/eyadtech/" 2>/dev/null
    rm -f "$st/eyadtech/server_info"
    [[ -f "$XRAY_CONF" ]] && cp -a "$XRAY_CONF" "$st/xray/config.json"
    [[ "$mode" == "full" ]] || return 0
    [[ -f "$NGINX_CONF"  ]] && cp -a "$NGINX_CONF"  "$st/nginx/eyadtech.conf"
    [[ -f "$DOMAIN_FILE" ]] && cp -a "$DOMAIN_FILE" "$st/misc/eyadtech_domain"
    [[ -f "$BANNER_CONF" ]] && cp -a "$BANNER_CONF" "$st/ssh/"
    [[ -d /etc/letsencrypt ]] && cp -a /etc/letsencrypt "$st/letsencrypt"
    : > "$st/ssh/accounts.passwd"; : > "$st/ssh/accounts.shadow"
    while read -r u; do
        ssh_is_managed "$u" || continue
        getent passwd "$u" >> "$st/ssh/accounts.passwd"
        getent shadow "$u" >> "$st/ssh/accounts.shadow"
    done < <(ssh_users)
    chmod 600 "$st/ssh/accounts.shadow"
}

create_backup() {    # create_backup [full|db] [passphrase]  -> BACKUP_LAST
    local mode="${1:-full}" pw="$2" st name out
    mkdir -p "$BACKUP_DIR"; chmod 700 "$BACKUP_DIR"
    st="$(mktemp -d)" || return 1
    backup_staging "$st" "$mode"
    if [[ "$mode" == "db" ]]; then name="eyad-db-$(date +%Y%m%d-%H%M%S)"; else name="eyad-backup-$(date +%Y%m%d-%H%M%S)"; fi
    out="$BACKUP_DIR/$name.tar.gz"
    ( umask 077; tar -czf "$out" -C "$st" . ) || { rm -rf "$st"; return 1; }
    rm -rf "$st"
    if [[ -n "$pw" ]]; then
        printf '%s' "$pw" | openssl enc -aes-256-cbc -pbkdf2 -salt -in "$out" -out "$out.enc" -pass stdin \
            && rm -f "$out" && out="$out.enc"
    fi
    chmod 600 "$out"; BACKUP_LAST="$out"
    backup_prune
}

backup_list() {   # fills BK array and prints it
    mapfile -t BK < <(ls -1t "$BACKUP_DIR"/eyad-* 2>/dev/null)
    local i f
    if [[ ${#BK[@]} -eq 0 ]]; then echo -e "  ${Y}(no backups yet)${N}"; return 1; fi
    for i in "${!BK[@]}"; do
        f="${BK[$i]}"
        printf "  ${G}%2s) %-42s %8s  %s${N}\n" "$((i+1))" "$(basename "$f")" "$(du -h "$f" | cut -f1)" "$(date -r "$f" '+%F %H:%M')"
    done
}

backup_pick() {   # -> PICKED file
    backup_list || return 1
    echo; ui_in "Backup number" n
    [[ "$n" =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#BK[@]} )) || { err "Invalid number."; return 1; }
    PICKED="${BK[$((n-1))]}"
}

backup_create_ui() {
    local mode="$1" pw="" pw2
    ui_page "Create backup ($mode)"
    echo -e "  ${Y}Contains secrets (UUIDs, password hashes, SSL keys).${N}"
    if confirm "Encrypt with a passphrase (recommended)?"; then
        read -rsp "  Passphrase : " pw; echo; read -rsp "  Repeat     : " pw2; echo
        [[ "$pw" == "$pw2" && -n "$pw" ]] || { err "Passphrases differ / empty."; pause; return; }
    fi
    if create_backup "$mode" "$pw"; then ok "Backup created: $BACKUP_LAST"; else err "Backup failed."; fi
    pause
}

backup_restore() {
    local f plain st u line h exp ex scope n
    RESTORE_DONE=0
    ui_page "Restore backup"
    if [[ -n "${EYAD_RESTORE_FILE:-}" ]]; then PICKED="$EYAD_RESTORE_FILE"; else backup_pick || { pause; return; }; fi
    f="$PICKED"; plain="$f"
    st="$(mktemp -d)"
    if [[ "$f" == *.enc ]]; then
        if [[ -n "${EYAD_RESTORE_PASS:-}" ]]; then pw="$EYAD_RESTORE_PASS"; else read -rsp "  Passphrase : " pw; echo; fi
        plain="$st/dec.tar.gz"
        printf '%s' "$pw" | openssl enc -d -aes-256-cbc -pbkdf2 -in "$f" -out "$plain" -pass stdin 2>/dev/null \
            || { err "Wrong passphrase / corrupt file."; rm -rf "$st"; pause; return; }
    fi
    mkdir -p "$st/x"
    tar -xzf "$plain" -C "$st/x" 2>/dev/null || { err "Cannot read archive."; rm -rf "$st"; pause; return; }
    echo -e "  ${Y}Archive contains:${N} $(ls "$st/x" | tr '\n' ' ')"
    echo -e "  ${G}1)${N} Everything   ${G}2)${N} Xray + database only   ${G}3)${N} SSH accounts only"
    if [[ -n "${EYAD_RESTORE_SCOPE:-}" ]]; then scope="$EYAD_RESTORE_SCOPE"; else read -rp "  Restore what? " scope; fi
    [[ "$scope" =~ ^[123]$ ]] || { warn "Cancelled."; rm -rf "$st"; pause; return; }
    warn "This overwrites current settings. A safety backup of the current state is made first."
    [[ -n "${EYAD_RESTORE_YES:-}" ]] || confirm "Continue with restore?" || { warn "Cancelled."; rm -rf "$st"; pause; return; }
    create_backup full "${EYAD_RESTORE_PASS:-}" >/dev/null 2>&1 && info "Safety backup: $BACKUP_LAST"

    if [[ "$scope" == 1 || "$scope" == 2 ]]; then
        [[ -d "$st/x/eyadtech" ]] && cp -a "$st/x/eyadtech/." "$APP_DIR/" && ok "Database files restored."
        if [[ -f "$st/x/xray/config.json" ]]; then
            cp -a "$XRAY_CONF" "$XRAY_CONF.pre-restore" 2>/dev/null
            cp "$st/x/xray/config.json" "$XRAY_CONF"; chmod 644 "$XRAY_CONF"
            if xray run -test -c "$XRAY_CONF" >/dev/null 2>&1 && systemctl restart xray && sleep 1 && systemctl is-active --quiet xray; then ok "Xray config restored."
            else err "Restored Xray config invalid - rolled back."; cp -a "$XRAY_CONF.pre-restore" "$XRAY_CONF"; systemctl restart xray; fi
        fi
    fi
    if [[ "$scope" == 1 ]]; then
        [[ -d "$st/x/letsencrypt" ]] && { mkdir -p /etc/letsencrypt; cp -a "$st/x/letsencrypt/." /etc/letsencrypt/; ok "SSL certificates restored."; }
        [[ -f "$st/x/misc/eyadtech_domain" ]] && cp -a "$st/x/misc/eyadtech_domain" "$DOMAIN_FILE"
        if [[ -f "$st/x/nginx/eyadtech.conf" ]]; then
            cp -a "$NGINX_CONF" "$NGINX_CONF.pre-restore" 2>/dev/null
            cp "$st/x/nginx/eyadtech.conf" "$NGINX_CONF"
            if nginx -t >/dev/null 2>&1; then systemctl reload nginx; ok "Nginx config restored."
            else err "Restored Nginx config invalid - rolled back."; cp -a "$NGINX_CONF.pre-restore" "$NGINX_CONF"; fi
        fi
        if [[ -f "$st/x/ssh/$(basename "$BANNER_CONF")" ]]; then
            cp -a "$st/x/ssh/$(basename "$BANNER_CONF")" "$BANNER_CONF"
            sshd -t 2>/dev/null && { systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null; } || rm -f "$BANNER_CONF"
        fi
    fi
    if [[ "$scope" == 1 || "$scope" == 3 ]] && [[ -s "$st/x/ssh/accounts.passwd" ]]; then
        n=0
        while IFS=: read -r u _; do
            [[ -n "$u" ]] || continue
            id "$u" &>/dev/null && continue
            line="$(grep "^${u}:" "$st/x/ssh/accounts.shadow")"
            h="$(cut -d: -f2 <<<"$line")"; ex="$(cut -d: -f8 <<<"$line")"
            if [[ -n "$ex" && "$ex" != "-1" ]]; then exp="$(date -u -d "@$((ex*86400))" +%F)"; useradd -M -s /bin/false -p "$h" -e "$exp" "$u" 2>/dev/null && n=$((n+1))
            else useradd -M -s /bin/false -p "$h" "$u" 2>/dev/null && n=$((n+1)); fi
        done < "$st/x/ssh/accounts.passwd"
        ok "$n SSH accounts restored (existing ones were kept)."
    fi
    [[ "$scope" == 1 ]] && haproxy_apply >>"$LOG_FILE" 2>&1
    rm -rf "$st"; pw=""
    ok "Restore finished."; RESTORE_DONE=1
    [[ -n "${EYAD_RESTORE_YES:-}" ]] || pause
}

serve_once() {   # serve_once <file> <port> <token> <seconds>
    python3 - "$@" <<'PYEOF'
import sys, os, threading, http.server
f, port, token, tmo = sys.argv[1], int(sys.argv[2]), sys.argv[3], int(sys.argv[4])
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/" + token:
            self.send_response(404); self.end_headers(); return
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(os.path.getsize(f)))
        self.send_header("Content-Disposition", 'attachment; filename="%s"' % os.path.basename(f))
        self.end_headers()
        with open(f, "rb") as fh:
            self.wfile.write(fh.read())
        threading.Thread(target=self.server.shutdown, daemon=True).start()
    def log_message(self, *a):
        pass
srv = http.server.HTTPServer(("0.0.0.0", port), H)
t = threading.Timer(tmo, srv.shutdown); t.daemon = True; t.start()
srv.serve_forever()
PYEOF
}

backup_download() {
    local port tok
    ui_page "Download a backup"
    backup_pick || { pause; return; }
    echo; echo -e "  ${Y}Safest (from your PC/Termux):${N}"
    echo -e "  ${G}scp root@$(get_ip):$PICKED .${N}\n"
    if confirm "Create a one-time download link (5 min, plain HTTP)?"; then
        [[ "$PICKED" == *.enc ]] || warn "This backup is NOT encrypted and HTTP is not encrypted either!"
        confirm "Open a temporary port for the download?" || { pause; return; }
        port=$((RANDOM % 40000 + 20000)); tok="$(tr -d '-' < /proc/sys/kernel/random/uuid)"
        ufw allow "${port}/tcp" >/dev/null 2>&1
        echo -e "\n  ${G}http://$(get_ip):${port}/${tok}${N}"
        echo -e "  ${Y}Open it now. The link dies after one download or 5 minutes.${N}"
        serve_once "$PICKED" "$port" "$tok" 300
        ufw --force delete allow "${port}/tcp" >/dev/null 2>&1
        ok "Link closed."
    fi
    pause
}

backup_schedule() {
    local c k
    ui_page "Schedule backups"
    echo -e "  ${Y}Current:${N} $(cat /etc/cron.d/eyadtech-backup 2>/dev/null | awk '!/^#/ && NF{print $1,$2,$3,$4,$5}' || true)   ${Y}Keep:${N} $(backup_keep)"
    echo -e "  ${G}1)${N} Daily 03:00  ${G}2)${N} Weekly (Sunday 03:00)  ${G}3)${N} Off  ${G}4)${N} Set copies to keep"
    ui_select c
    case "$c" in
        1) echo '0 3 * * * root /usr/local/bin/menu --backup >/dev/null 2>&1' > /etc/cron.d/eyadtech-backup; ok "Daily backup enabled (unencrypted, root-only folder)." ;;
        2) echo '0 3 * * 0 root /usr/local/bin/menu --backup >/dev/null 2>&1' > /etc/cron.d/eyadtech-backup; ok "Weekly backup enabled." ;;
        3) rm -f /etc/cron.d/eyadtech-backup; ok "Scheduled backups off." ;;
        4) ask_num "Copies to keep" 7 1 100 || { pause; return; }; k="$NUM"
           mkdir -p "$APP_DIR"; echo "KEEP=$k" > "$APP_DIR/backup.conf"; backup_prune; ok "Keeping the newest $k backups." ;;
        *) warn "Invalid option" ;;
    esac
    pause
}

backup_manage() {
    local c
    ui_page "Manage old backups"
    backup_list || { pause; return; }
    echo; echo -e "  ${G}1)${N} Delete one   ${G}2)${N} Delete all older than the newest $(backup_keep)   ${R}0)${N} Back"
    ui_select c
    case "$c" in
        1) backup_pick && confirm "Delete $(basename "$PICKED")?" && rm -f "$PICKED" && ok "Deleted." ;;
        2) confirm "Prune to the newest $(backup_keep)?" && backup_prune && ok "Done." ;;
    esac
    pause
}


# ------------------------------- FIREWALL -----------------------------------
valid_port() { [[ "$1" =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 65535 )); }
valid_ip()   { [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}(/[0-9]{1,2})?$ ]]; }
protected_port() {
    [[ "$1" == 22 || "$1" == 80 || "$1" == 443 || "$1" == "$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)" ]] && return 0
    return 1
}

fw_open() {
    local p pr
    ui_page "Open a port"
    ui_in "Port (1-65535)" p; valid_port "$p" || { err "Invalid port."; pause; return; }
    ui_in "Protocol tcp/udp/both [tcp]" pr; pr="${pr:-tcp}"
    case "$pr" in tcp|udp) ufw allow "$p/$pr" ;; both) ufw allow "$p" ;; *) err "Invalid protocol."; pause; return ;; esac | sed 's/^/  /'
    pause
}

fw_close() {
    local p pr conf
    ui_page "Close a port"
    ui_in "Port" p; valid_port "$p" || { err "Invalid port."; pause; return; }
    if protected_port "$p"; then
        warn "Port $p is used by SSH / web / VPN. Closing it can lock you out or break users."
        ui_in "Type the port number again to confirm" conf; [[ "$conf" == "$p" ]] || { warn "Cancelled."; pause; return; }
    fi
    confirm "Remove allow rules for port $p?" || { pause; return; }
    ufw --force delete allow "$p/tcp" 2>&1 | sed 's/^/  /'; ufw --force delete allow "$p/udp" 2>&1 | sed 's/^/  /'; ufw --force delete allow "$p" 2>&1 | sed 's/^/  /'
    pause
}

fw_ip() {   # allow|deny
    local ip p
    ui_page "${1^} an IP"
    ui_in "IP or CIDR" ip; valid_ip "$ip" || { err "Invalid IP."; pause; return; }
    ui_in "Port (empty = all ports)" p
    [[ -z "$p" ]] || valid_port "$p" || { err "Invalid port."; pause; return; }
    if [[ "$1" == "deny" && "$ip" == "${SSH_CLIENT%% *}" ]]; then err "That is your own current IP - refused."; pause; return; fi
    if [[ -n "$p" ]]; then ufw "$1" from "$ip" to any port "$p"; else ufw "$1" from "$ip"; fi | sed 's/^/  /'
    pause
}

fw_delete() {
    local n
    ui_page "Delete a rule"
    ufw status numbered | sed 's/^/  /'; echo
    ui_in "Rule number" n; [[ "$n" =~ ^[0-9]+$ ]] || { err "Invalid number."; pause; return; }
    ufw status numbered | grep -E "^\[ *$n\]" | sed 's/^/  Rule: /'
    confirm "Delete rule $n?" && ufw --force delete "$n" | sed 's/^/  /'
    pause
}

fw_toggle() {
    local sp
    ui_page "Enable / Disable firewall"
    echo -e "  ${Y}Status:${N} $(ufw status | head -1)"
    if ufw status | grep -q inactive; then
        sp="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; sp="${sp:-22}"
        confirm "Enable UFW (SSH port $sp, 80, 443 stay open)?" && { ufw allow "${sp}/tcp" >/dev/null; ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null; ufw --force enable | sed 's/^/  /'; }
    else
        confirm "DISABLE the firewall (all ports become reachable)?" && ufw disable | sed 's/^/  /'
    fi
    pause
}


# --------------------------------- LOGS -------------------------------------
log_lines() { ask_num "Lines to show" 40 5 500 || return 1; LINES_N="$NUM"; }

logs_search() {
    local q src
    ui_page "Search logs"
    ui_in "Text to search" q; [[ -n "$q" ]] || { pause; return; }
    echo -e "  ${G}1)${N} System  ${G}2)${N} SSH  ${G}3)${N} Xray  ${G}4)${N} Nginx error log"
    read -rp "  In which log? " src
    echo
    case "$src" in
        1) journalctl --no-pager -n 5000 -o short 2>/dev/null | grep -iF -- "$q" | tail -40 ;;
        2) journalctl -u ssh -u sshd --no-pager -n 5000 -o short 2>/dev/null | grep -iF -- "$q" | tail -40 ;;
        3) journalctl -u xray --no-pager -n 5000 -o short 2>/dev/null | grep -iF -- "$q" | tail -40 ;;
        4) grep -iF -- "$q" /var/log/nginx/error.log 2>/dev/null | tail -40 ;;
        *) warn "Invalid option" ;;
    esac | cut -c1-160 | sed 's/^/  /'
    pause
}

logs_live() {
    local src
    ui_page "Live logs  (Ctrl+C to stop)"
    echo -e "  ${G}1)${N} System  ${G}2)${N} SSH  ${G}3)${N} Xray  ${G}4)${N} Nginx"
    read -rp "  Which log? " src
    trap '' INT
    case "$src" in
        1) ( trap - INT; exec journalctl -f -n 20 --no-pager ) ;;
        2) ( trap - INT; exec journalctl -f -n 20 --no-pager -u ssh -u sshd ) ;;
        3) ( trap - INT; exec journalctl -f -n 20 --no-pager -u xray ) ;;
        4) ( trap - INT; exec tail -n 20 -F /var/log/nginx/error.log /var/log/nginx/access.log ) ;;
        *) warn "Invalid option" ;;
    esac
    trap - INT
    pause
}


# ------------------------------ SERVER TOOLS --------------------------------
SVC_LIST="xray nginx haproxy ssh eyad-ws-ssh eyadtech-limiter fail2ban"

tools_restart() {
    local c s
    ui_page "Restart services"
    echo -e "  ${G}1)${N} Xray  ${G}2)${N} Nginx  ${G}3)${N} SSH  ${G}4)${N} SSH-WS bridge  ${G}5)${N} All EYAD services"
    ui_select c
    case "$c" in
        1) s="xray" ;; 2) s="nginx" ;; 3) s="ssh" ;; 4) s="eyad-ws-ssh" ;;
        5) s="xray nginx haproxy eyad-ws-ssh eyadtech-limiter eyadtech-tgbot" ;;
        *) warn "Invalid option"; pause; return ;;
    esac
    if [[ "$s" == "nginx" ]] && ! nginx -t >/dev/null 2>&1; then err "nginx config test failed - not restarting."; pause; return; fi
    if [[ "$s" == "ssh" ]] && ! sshd -t >/dev/null 2>&1; then err "sshd config test failed - not restarting."; pause; return; fi
    for c in $s; do
        if systemctl restart "$c" 2>/dev/null; then ok "$c restarted"; else err "$c failed to restart"; fi
    done
    pause
}

tools_update() {
    ui_page "Update Ubuntu packages"
    info "apt update..."; apt-get update -y >>"$LOG_FILE" 2>&1
    echo -e "  ${Y}Upgradable:${N} $(apt list --upgradable 2>/dev/null | grep -vc '^Listing')"
    confirm "Run apt upgrade now?" || { pause; return; }
    DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get upgrade -y -o Dpkg::Options::="--force-confold" 2>&1 | tail -5 | sed 's/^/  /'
    [[ -f /var/run/reboot-required ]] && warn "Reboot recommended."
    pause
}

tools_health() {
    local s v bad=0 d m
    ui_page "Server health check"
    for s in $SVC_LIST; do
        if systemctl is-active --quiet "$s" 2>/dev/null; then echo -e "  ${G}[OK]${N}   service $s"
        else echo -e "  ${R}[FAIL]${N} service $s"; bad=$((bad+1)); fi
    done
    xray run -test -c "$XRAY_CONF" >/dev/null 2>&1 && echo -e "  ${G}[OK]${N}   xray config valid" || { echo -e "  ${R}[FAIL]${N} xray config invalid"; bad=$((bad+1)); }
    nginx -t >/dev/null 2>&1 && echo -e "  ${G}[OK]${N}   nginx config valid" || { echo -e "  ${R}[FAIL]${N} nginx config invalid"; bad=$((bad+1)); }
    for s in 22 80 443; do
        if ss -Htln "( sport = :$s )" | grep -q .; then echo -e "  ${G}[OK]${N}   port $s listening"; else echo -e "  ${R}[FAIL]${N} port $s not listening"; bad=$((bad+1)); fi
    done
    d="$(df / | awk 'NR==2{gsub("%","",$5); print $5}')"; m="$(free | awk '/^Mem:/{printf "%.0f", $3*100/$2}')"
    (( d > 90 )) && { echo -e "  ${R}[WARN]${N} disk ${d}% full"; bad=$((bad+1)); } || echo -e "  ${G}[OK]${N}   disk ${d}%"
    (( m > 90 )) && { echo -e "  ${R}[WARN]${N} RAM ${m}%"; bad=$((bad+1)); } || echo -e "  ${G}[OK]${N}   RAM ${m}%"
    has_tls && echo -e "  ${G}[OK]${N}   SSL certificate present" || echo -e "  ${Y}[--]${N}   no SSL certificate"
    echo; [[ $bad -eq 0 ]] && ok "All checks passed." || warn "$bad problem(s) found."
    pause
}

tools_ports() {
    local p
    ui_page "Check a port"
    ui_in "Port" p; valid_port "$p" || { err "Invalid port."; pause; return; }
    echo -e "  ${Y}Listening:${N}"; ss -tulpn 2>/dev/null | grep -E ":$p\b" | awk '{print "    "$1, $5, $7}'
    [[ -z "$(ss -tulpn 2>/dev/null | grep -E ":$p\b")" ]] && echo "    nothing listens on $p"
    echo -e "  ${Y}Firewall :${N} $(ufw status 2>/dev/null | grep -E "^$p(/| )" | head -2 | tr '\n' ' ')"
    timeout 3 bash -c "</dev/tcp/127.0.0.1/$p" 2>/dev/null && ok "Local connection OK." || warn "Local connection failed."
    pause
}

tools_dns() {
    local d
    ui_page "Check DNS"
    ui_in "Domain [$(get_domain)]" d; d="${d:-$(get_domain)}"; d="${d,,}"
    check_domain_dns "$d"
    pause
}

tools_ssl() {
    local d
    ui_page "Check SSL"
    d="$(get_domain)"; [[ -z "$d" ]] && { err "No main domain set."; pause; return; }
    echo | timeout 8 openssl s_client -servername "$d" -connect "${d}:443" 2>/dev/null | openssl x509 -noout -subject -issuer -dates 2>/dev/null | sed 's/^/  /' \
        || err "TLS handshake failed."
    pause
}

tools_clean() {
    ui_page "Clean temporary files"
    echo -e "  Will: apt clean, remove unused packages, vacuum journal to 7 days,"
    echo -e "        delete /tmp files older than 7 days, remove old rotated logs."
    echo -e "  ${Y}Disk before:${N} $(df -h / | awk 'NR==2{print $3" used"}')"
    confirm "Proceed?" || { pause; return; }
    apt-get clean >/dev/null 2>&1; apt-get autoremove -y >/dev/null 2>&1
    journalctl --vacuum-time=7d >/dev/null 2>&1
    find /tmp -xdev -type f -mtime +7 -delete 2>/dev/null
    find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' \) -mtime +14 -delete 2>/dev/null
    echo -e "  ${Y}Disk after :${N} $(df -h / | awk 'NR==2{print $3" used"}')"; ok "Cleaned."
    pause
}

tools_services() {
    local s a
    ui_page "Manage system services"
    for s in $SVC_LIST ufw cron certbot.timer; do printf "  %-16s %s\n" "$s" "$(systemctl is-active "$s" 2>/dev/null)"; done
    echo; ui_in "Service name (empty = back)" s; [[ -z "$s" ]] && return
    [[ "$s" =~ ^[A-Za-z0-9@._-]+$ ]] || { err "Invalid name."; pause; return; }
    systemctl cat "$s" >/dev/null 2>&1 || { err "Unknown service."; pause; return; }
    echo -e "  ${G}1)${N} start  ${G}2)${N} stop  ${G}3)${N} restart  ${G}4)${N} enable  ${G}5)${N} disable  ${G}6)${N} status"
    ui_in "Action" a
    case "$a" in
        1) systemctl start "$s" && ok "started" ;;
        2) confirm "Stop $s?" && systemctl stop "$s" && ok "stopped" ;;
        3) systemctl restart "$s" && ok "restarted" ;;
        4) systemctl enable "$s" >/dev/null 2>&1 && ok "enabled" ;;
        5) confirm "Disable $s?" && systemctl disable "$s" >/dev/null 2>&1 && ok "disabled" ;;
        6) systemctl status "$s" --no-pager -n 8 2>&1 | cut -c1-150 | sed 's/^/  /' ;;
        *) warn "Invalid option" ;;
    esac
    pause
}

tools_report() {
    local f s
    ui_page "Server report"
    mkdir -p /root/eyad-reports; f="/root/eyad-reports/report-$(date +%F-%H%M).txt"
    {
        echo "EYAD TECH - server report - $(date)"
        echo "OS       : $(lsb_release -ds 2>/dev/null) / kernel $(uname -r)"
        echo "IP       : $(get_ip)   ISP: $SERVER_ISP   City: $SERVER_CITY"
        echo "Domain   : $(get_domain)   (extra: $(tr '\n' ' ' < "$APP_DIR/domains" 2>/dev/null))"
        echo "Uptime   : $(uptime -p)   Load: $(cut -d' ' -f1-3 /proc/loadavg)"
        echo "RAM      : $(free -m | awk '/^Mem:/{print $3"/"$2" MB"}')   Disk: $(df -h / | awk 'NR==2{print $3"/"$2" ("$5")"}')"
        echo; echo "Accounts : SSH=$(count_ssh) VMESS=$(count_xray vmess-ws) VLESS=$(count_xray vless-ws) TROJAN=$(count_xray trojan-ws) SS=$(count_xray ss-ws)"
        echo; echo "Services :"; for s in $SVC_LIST ufw certbot.timer; do printf "  %-16s %s\n" "$s" "$(systemctl is-active "$s" 2>/dev/null)"; done
        echo; echo "Listening ports:"; ss -tulpn 2>/dev/null | awk 'NR>1{print "  "$1, $5}'
        echo; echo "Firewall:"; ufw status 2>/dev/null | sed 's/^/  /'
        echo; echo "Certificates:"; for s in /etc/letsencrypt/live/*/cert.pem; do [[ -f "$s" ]] && echo "  $(basename "$(dirname "$s")"): $(openssl x509 -enddate -noout -in "$s")"; done
        echo; echo "Failed login attempts (top 5 IPs):"; fail_ips | head -5 | awk '{print "  "$1" "$2}'
    } > "$f"
    chmod 600 "$f"
    ok "Report saved: $f"
    confirm "Show it now?" && sed 's/^/  /' "$f"
    pause
}


# ============================================================================
#  SERVER MESSAGE  /  EYAD TECH MENU  /  COMPONENT SETUP
# ============================================================================
#  How the message reaches the client: it is the SSH login banner. HTTP Custom /
#  HTTP Injector show the SSH banner as "Server Message" as soon as the SSH
#  handshake with the server succeeds (the banner is sent by sshd itself).
#  VMess / VLESS / Trojan / Shadowsocks have no such channel in their protocols.

msg_apply_banner() {
    local tmp="$BANNER_CONF.new" u st
    mkdir -p "$MSG_DIR"
    {
        echo "# generated by EYAD TECH - do not edit by hand"
        if [[ -f "$MSG_DIR/global_on" && -s "$MSG_DIR/ssh_default.txt" ]]; then
            echo "Banner $MSG_DIR/ssh_default.txt"
        fi
        if [[ -s "$MSG_DIR/users.db" ]]; then
            while IFS='|' read -r u st; do
                [[ -n "$u" ]] || continue
                echo "Match User $u"
                if [[ "$st" == "on" && -s "$MSG_DIR/user_${u}.txt" ]]; then
                    echo "    Banner $MSG_DIR/user_${u}.txt"
                else
                    echo "    Banner none"
                fi
            done < "$MSG_DIR/users.db"
        fi
    } > "$tmp"
    if [[ "$(grep -cv '^#' "$tmp")" -eq 0 ]]; then
        rm -f "$tmp" "$BANNER_CONF"
    else
        mv -f "$tmp" "$BANNER_CONF"
    fi
    if ! sshd -t 2>>"$LOG_FILE"; then
        rm -f "$BANNER_CONF"; err "sshd rejected the banner config - removed it."; return 1
    fi
    systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null
    return 0
}

msg_user_remove() {   # called when an SSH user is deleted
    local u="$1"
    rm -f "$MSG_DIR/user_${u}.txt"
    [[ -f "$MSG_DIR/users.db" ]] && sed -i "/^${u}|/d" "$MSG_DIR/users.db"
    msg_apply_banner >/dev/null 2>&1
}

msg_frame() {   # preview of a message file
    echo -e "  ${Y}╭──────────── Server Message ────────────${N}"
    sed 's/^/  │ /' "$1"
    echo -e "  ${Y}╰────────────────────────────────────────${N}"
}


msg_set_user() {
    local u
    ui_page "Per-account SSH message"
    ssh_list_inline
    ui_in "Username" u
    if ! { valid_name "$u" && ssh_is_managed "$u"; }; then err "User not found or protected."; pause; return; fi
    echo -e "  ${G}1)${N} Set / edit message  ${G}2)${N} Remove message  ${G}3)${N} Turn on  ${G}4)${N} Turn off (no message for this user)"
    ui_select c
    touch "$MSG_DIR/users.db"
    case "$c" in
        1) read_multiline
           [[ -z "${REPLY_TEXT//[[:space:]]/}" ]] && { warn "Empty message - nothing changed."; pause; return; }
           printf '%s' "$REPLY_TEXT" > "$MSG_DIR/user_${u}.txt"; chmod 644 "$MSG_DIR/user_${u}.txt"
           sed -i "/^${u}|/d" "$MSG_DIR/users.db"; echo "${u}|on" >> "$MSG_DIR/users.db"
           msg_apply_banner && ok "Message set for $u." ;;
        2) msg_user_remove "$u"; ok "Message removed for $u." ;;
        3) [[ -s "$MSG_DIR/user_${u}.txt" ]] || { err "$u has no custom message."; pause; return; }
           sed -i "/^${u}|/d" "$MSG_DIR/users.db"; echo "${u}|on" >> "$MSG_DIR/users.db"; msg_apply_banner && ok "On." ;;
        4) sed -i "/^${u}|/d" "$MSG_DIR/users.db"; echo "${u}|off" >> "$MSG_DIR/users.db"; msg_apply_banner && ok "$u will see no message." ;;
        *) warn "Invalid option" ;;
    esac
    pause
}




msg_test() {
    local sp out u="eyad-msg-test"
    ui_page "Test: what an SSH client receives"
    command -v ssh >/dev/null 2>&1 || { err "ssh client not installed."; pause; return; }
    sp="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; sp="${sp:-22}"
    echo -e "  ${Y}Connecting to 127.0.0.1:$sp as '$u' (auth will fail on purpose)...${N}\n"
    out="$(ssh -o PreferredAuthentications=none -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
               -o ConnectTimeout=6 -p "$sp" "${u}@127.0.0.1" true 2>&1 | grep -v -E '^Warning: Permanently|Permission denied|^$' )"
    if [[ -n "$out" ]]; then
        echo -e "  ${Y}╭──────────── received banner ───────────${N}"; sed 's/^/  │ /' <<<"$out"
        echo -e "  ${Y}╰────────────────────────────────────────${N}"; ok "The server sends this message."
    else
        warn "No banner received. Is the global message enabled?"
    fi
    echo; echo -e "  ${C}Real test:${N} connect with HTTP Custom - the text appears in its log/Server Message."
    pause
}

msg_proto_note() {
    local p
    ui_page "Notes for VMess / VLESS / Trojan / Shadowsocks"
    echo -e "  ${Y}These protocols cannot push a message to the app.${N}"
    echo -e "  The note is added to every exported account file / QR page instead.\n"
    echo -e "  ${G}1)${N} VMess  ${G}2)${N} VLESS  ${G}3)${N} Trojan  ${G}4)${N} Shadowsocks"
    ui_in "Protocol" p
    case "$p" in 1) p=vmess ;; 2) p=vless ;; 3) p=trojan ;; 4) p=ss ;; *) warn "Invalid option"; pause; return ;; esac
    echo -e "  ${G}1)${N} Set / edit   ${G}2)${N} Delete"
    ui_select c
    case "$c" in
        1) read_multiline
           [[ -z "${REPLY_TEXT//[[:space:]]/}" ]] && { warn "Empty."; pause; return; }
           printf '%s' "$REPLY_TEXT" > "$MSG_DIR/proto_${p}.txt"; chmod 644 "$MSG_DIR/proto_${p}.txt"; ok "Saved." ;;
        2) rm -f "$MSG_DIR/proto_${p}.txt"; ok "Deleted." ;;
    esac
    pause
}


# ------------------------------ EYAD TECH MENU ------------------------------

# background pieces (used by the installer and the updater)
setup_v2_components() {
    mkdir -p "$MSG_DIR" "$EXPORT_DIR" "$BACKUP_DIR"
    chmod 700 "$EXPORT_DIR" "$BACKUP_DIR"
    touch "$DB_FILE"
    xray_enable_stats || true
    setup_ssh_limiter || true
    msg_apply_banner || true
    return 0
}


# ============================================================================
#  UI COMPONENTS  -  one visual system for every page
#    ui_page "TITLE"            banner + status line + framed title
#    ui_opts "1:Label" ... "0:Back"   framed option list (2 columns / 1 on narrow terminals)
#    ui_select VAR / ui_in "Label" VAR   styled prompts
#    ui_top / ui_sep / ui_bot / ui_row   frame pieces
#    ok / err / warn / info              SUCCESS green, ERROR red, WARNING yellow, INFO blue
#    confirm "Question?" / pause
# ============================================================================
ok()   { echo -e "  ${C}●${N} ${W}SUCCESS${N}  $*"; }
err()  { echo -e "  ${R}●${N} ${R}ERROR${N}    $*"; }
warn() { echo -e "  ${R}●${N} ${W}WARNING${N}  $*"; }
info() { echo -e "  ${Y}●${N} ${C}INFO${N}     $*"; }

ui_cols() {
    local c; c="$(tput cols 2>/dev/null)"
    [[ "$c" =~ ^[0-9]+$ ]] || c=60
    (( c > 78 )) && c=78
    (( c < 36 )) && c=36
    echo "$c"
}
_ui_dash() { local n="$1" s; (( n < 1 )) && return; printf -v s '%*s' "$n" ''; printf '%s' "${s// /─}"; }
ui_hr()   { _ui_dash $(( $(ui_cols) - 5 )); }
ui_rule() { printf "${Y}  %s${N}\n" "$(ui_hr)"; }
ui_top()  { printf "  ${Y}╭%s${N}\n" "$(ui_hr)"; }
ui_sep()  { printf "  ${Y}├%s${N}\n" "$(ui_hr)"; }
ui_bot()  { printf "  ${Y}╰%s${N}\n" "$(ui_hr)"; }
ui_row()  { printf "  ${Y}│${N} %b\n" "$*"; }

ui_gradient() {   # ui_gradient "plain text"  -> per-letter gradient (256 colours) or plain green
    local t="$1" i n=${#1} k
    local -a pal=(196 203 210 217 231 195 153 117 75 39 33)
    if (( HC == 1 && n > 0 )); then
        for (( i = 0; i < n; i++ )); do
            k=$(( i * ${#pal[@]} / n ))
            printf '\033[1;38;5;%sm%s' "${pal[$k]}" "${t:i:1}"
        done
        printf '\033[0m'
    else
        printf '%b%s%b' "$G" "$t" "$N"
    fi
}

_ui_boxline() {   # _ui_boxline "<plain text>" "<coloured text>"   centred line inside the banner box
    local plain="$1" colored="$2" iw lp rp
    iw=$(( $(ui_cols) - 6 )); lp=$(( (iw - ${#plain}) / 2 )); (( lp < 0 )) && lp=0
    rp=$(( iw - ${#plain} - lp )); (( rp < 0 )) && rp=0
    printf "  ${Y}│${N}%*s%b%*s${Y}│${N}\n" "$lp" "" "$colored" "$rp" ""
}

_ui_logo() {   # 3-row block logo, every row is exactly 33 characters
    local -a le=("█▀▀" "█▀▀" "▀▀▀") ly=("█ █" "▀█▀" " ▀ ") la=("▄▀▄" "█▀█" "▀ ▀") ld=("█▀▄" "█ █" "▀▀ ")
    local -a lt=("▀█▀" " █ " " ▀ ") lc=("█▀▀" "█  " "▀▀▀") lh=("█ █" "█▀█" "▀ ▀")
    local r
    for r in 0 1 2; do
        printf '%s %s %s %s   %s %s %s %s\n' "${le[r]}" "${ly[r]}" "${la[r]}" "${ld[r]}" "${lt[r]}" "${le[r]}" "${lc[r]}" "${lh[r]}"
    done
}

ui_banner() {
    local iw sub="SSH | V2RAY | UDP | SLOWDNS" row blank
    iw=$(( $(ui_cols) - 6 )); printf -v blank '%33s' ''
    printf "  ${Y}╭%s╮${N}\n" "$(_ui_dash "$iw")"
    if (( iw >= 35 )) && [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then
        _ui_boxline "" ""
        while IFS= read -r row; do _ui_boxline "$blank" "$(ui_gradient "$row")"; done < <(_ui_logo)
        _ui_boxline "" ""
    else
        _ui_boxline "E Y A D   T E C H" "$(ui_gradient "E Y A D   T E C H")"
    fi
    _ui_boxline "$sub" "${D}${sub}${N}"
    printf "  ${Y}╰%s╯${N}\n" "$(_ui_dash "$iw")"
}

ui_page() {   # ui_page "SECTION TITLE"
    local dom ip title="$1" n; dom="$(get_domain)"; [[ -z "$dom" ]] && dom="not set"
    ip="$(get_ip)"
    clear
    ui_banner
    printf "  ${G}●${N} ${D}IP${N} ${W}%s${N}    ${M}◈${N} ${D}DOMAIN${N} ${W}%s${N}\n\n" "$ip" "$dom"
    n=$(( $(ui_cols) - 11 - ${#title} )); (( n < 3 )) && n=3
    printf "  ${Y}╭─${N} ${BGC} %s ${N} ${Y}%s${N}\n" "$title" "$(_ui_dash "$n")"
    echo
}
draw_header_mini() { ui_page "EYAD TECH"; }   # kept for old call sites

ui_opts() {   # ui_opts "1:Create user" "2:Delete user" ... "0:Back"
    local cols colw lw item k l cell left="" i=0 zero=""
    cols="$(ui_cols)"; colw=$(( (cols - 8) / 2 )); lw=$(( colw - 6 ))
    ui_top
    for item in "$@"; do
        k="${item%%:*}"; l="${item#*:}"
        if [[ "$k" == "0" ]]; then zero="$l"; continue; fi
        if (( cols < 58 )); then
            printf "  ${Y}│${N} ${G}%3s${N} ${Y}▸${N} %s\n" "$k" "$l"
            continue
        fi
        if (( ${#l} > lw )); then
            [[ -n "$left" ]] && { printf "  ${Y}│${N} %s\n" "$left"; left=""; i=0; }
            printf "  ${Y}│${N} ${G}%3s${N} ${Y}▸${N} %s\n" "$k" "$l"
            continue
        fi
        cell="$(printf "%b%3s%b %b▸%b %-*s" "$G" "$k" "$N" "$Y" "$N" "$lw" "${l:0:$lw}")"
        if (( i % 2 == 0 )); then
            left="$cell"
        else
            printf "  ${Y}│${N} %s ${Y}│${N} %s\n" "$left" "$cell"; left=""
        fi
        i=$((i+1))
    done
    [[ -n "$left" ]] && printf "  ${Y}│${N} %s ${Y}│${N}\n" "$left"
    if [[ -n "$zero" ]]; then
        printf "  ${Y}├%s${N}\n" "$(ui_hr)"
        printf "  ${Y}│${N} ${R}%3s < %s${N}\n" "0" "$zero"
    fi
    ui_bot
}

ui_select() { read -rp "$(printf '%b' "  ${G}❯${N} ${W}Select${N} ${Y}›${N} ")" "$1"; }
ui_in()     { read -rp "$(printf '%b' "  ${C}›${N} $1 ${Y}:${N} ")" "$2"; }

confirm() {
    local a
    read -rp "$(printf '%b' "  ${Y}?${N} $1 ${D}[y/N]${N} ")" a
    [[ "${a,,}" == "y" || "${a,,}" == "yes" ]]
}
pause() { echo; read -rp "$(printf '%b' "  ${D}↵ Press ENTER to continue${N} ")" _; }

ui_rowr() { printf "  ${Y}│${N} %s\n" "$*"; }                       # user text, printed literally
ui_kv()   { printf "  ${Y}│${N} ${D}%-9s${N} ${Y}›${N} ${W}%s${N}\n" "$1" "$2"; }
ui_val()  { printf "  ${Y}│${N} %b%s%b\n" "$1" "$2" "$N"; }          # coloured literal value

# ============================================================================
#  HAProxy front on 443 / 8443
#     TLS + WebSocket (VLESS / VMess / Trojan / SS / SSH-WS)  and  SSH over SSL
#     certbot only issues the certificate (webroot) - it never edits Nginx.
# ============================================================================
HAP_PEM="/etc/haproxy/certs/eyad.pem"
HAP_CFG="/etc/haproxy/haproxy.cfg"


build_haproxy_pem() {
    local d live; d="$(get_domain)"; live="/etc/letsencrypt/live/$d"
    origin_active && [[ -f "$HAP_PEM" ]] && return 0      # Origin mode: eyad.pem is the source of truth
    [[ -f "$live/fullchain.pem" && -f "$live/privkey.pem" ]] || return 1
    mkdir -p /etc/haproxy/certs
    ( umask 027; cat "$live/fullchain.pem" "$live/privkey.pem" > "$HAP_PEM.new" ) || return 1
    mv -f "$HAP_PEM.new" "$HAP_PEM"
    if getent group haproxy >/dev/null 2>&1; then chgrp haproxy "$HAP_PEM" /etc/haproxy/certs; fi
    chmod 640 "$HAP_PEM"; chmod 750 /etc/haproxy/certs
}

install_cert_hook() {
    mkdir -p /etc/letsencrypt/renewal-hooks/deploy
    cat > /etc/letsencrypt/renewal-hooks/deploy/eyad-haproxy.sh <<'HOOKEOF'
#!/bin/sh
# EYAD TECH: rebuild the HAProxy certificate after every renewal
[ -f /etc/eyadtech/.origin_cert ] && exit 0
D="$(tr -d '[:space:]' < /etc/eyadtech_domain 2>/dev/null)"
L="/etc/letsencrypt/live/$D"
[ -n "$D" ] && [ -f "$L/fullchain.pem" ] || exit 0
( umask 027; cat "$L/fullchain.pem" "$L/privkey.pem" > /etc/haproxy/certs/eyad.pem.new ) \
  && mv -f /etc/haproxy/certs/eyad.pem.new /etc/haproxy/certs/eyad.pem
getent group haproxy >/dev/null 2>&1 && chgrp haproxy /etc/haproxy/certs/eyad.pem
chmod 640 /etc/haproxy/certs/eyad.pem
systemctl reload haproxy 2>/dev/null
exit 0
HOOKEOF
    chmod +x /etc/letsencrypt/renewal-hooks/deploy/eyad-haproxy.sh
}

write_haproxy_cfg() {   # -> $HAP_CFG.new
    local sp v6=0 p
    sp="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; sp="${sp:-22}"
    [[ -e /proc/net/if_inet6 ]] && v6=1
    if [[ -f "$HAP_CFG" && ! -f "$HAP_CFG.orig" ]]; then cp -a "$HAP_CFG" "$HAP_CFG.orig"; fi
    {
        echo "# generated by EYAD TECH - do not edit by hand"
        echo "global"
        echo "    maxconn 20000"
        echo "    user haproxy"
        echo "    group haproxy"
        echo "defaults"
        echo "    mode tcp"
        echo "    timeout connect 10s"
        echo "    timeout client 24h"
        echo "    timeout server 24h"
        echo "    timeout tunnel 24h"
        echo "    timeout client-fin 30s"
        echo "    timeout server-fin 30s"
        echo "frontend ft_tls"
        for p in 443 $TLS_EXTRA_PORTS; do
            echo "    bind 0.0.0.0:$p ssl crt $HAP_PEM"
            [[ $v6 -eq 1 ]] && echo "    bind :::$p v6only ssl crt $HAP_PEM"
        done
        echo "    mode tcp"
        echo "    tcp-request inspect-delay 2s"
        echo "    tcp-request content accept if { req.payload(0,4) -m str SSH- }"
        echo "    tcp-request content accept if HTTP"
        echo "    use_backend bk_ssh if { req.payload(0,4) -m str SSH- }"
        echo "    use_backend bk_http if HTTP"
        echo "    default_backend bk_ssh"
        echo "backend bk_http"
        echo "    mode tcp"
        echo "    server nginx 127.0.0.1:8081 send-proxy"
        echo "backend bk_ssh"
        echo "    mode tcp"
        echo "    server ssh 127.0.0.1:$sp"
    } > "$HAP_CFG.new"
}


refresh_nginx() {
    local names; names="$(domains_all | tr '\n' ' ')"
    write_nginx_conf "${names:-_}" || return 1
    haproxy_apply
}

ssl_fail_hint() {   # explains clearly when Let's Encrypt refused because of its rate limit
    local retry
    grep -q 'too many certificates' "$LOG_FILE" 2>/dev/null || return 1
    retry="$(grep -oE 'retry after [0-9-]+ [0-9:]+ UTC' "$LOG_FILE" | tail -1 | sed 's/retry after //')"
    err "Let's Encrypt limit reached: max 5 certificates per week for the same domain name."
    info "Try this same domain again after: ${W}${retry:-a few days}${N}"
    info "Or use another sub-domain now: ${W}vpn2.yourdomain.com${N}"
    return 0
}

issue_ssl() {   # issue_ssl <domain> [email]
    local d="$1" email="$2" prev
    if origin_active; then      # Origin mode: switch the domain with the Origin certificate, never Certbot
        echo "Origin certificate mode is ON: Certbot is skipped (delete $APP_DIR/.origin_cert to use Let's Encrypt)"; return 1
    fi
    local -a mail_opt=(--register-unsafely-without-email)
    [[ -n "$email" ]] && mail_opt=(-m "$email")
    prev="$(get_domain)"
    mkdir -p /var/www/eyad-acme
    # a valid certificate for this exact domain already exists (e.g. earlier attempts): reuse it, no new request
    if [[ -s "/etc/letsencrypt/live/$d/fullchain.pem" ]] \
       && openssl x509 -checkend 604800 -noout -in "/etc/letsencrypt/live/$d/fullchain.pem" >/dev/null 2>&1; then
        write_nginx_conf "$d" && echo "$d" > "$DOMAIN_FILE" && { haproxy_apply; return $?; }
    fi
    if write_nginx_conf "$d" &&
       certbot certonly --webroot -w /var/www/eyad-acme --cert-name "$d" -d "$d" \
           --non-interactive --agree-tos "${mail_opt[@]}"; then
        echo "$d" > "$DOMAIN_FILE"
        certbot reconfigure --cert-name "$d" --authenticator webroot --installer none \
            --webroot-path /var/www/eyad-acme --non-interactive >/dev/null 2>&1 || true
        haproxy_apply
        return $?
    fi
    if [[ -n "$prev" && -f "/etc/letsencrypt/live/$prev/fullchain.pem" ]]; then
        write_nginx_conf "$prev"; haproxy_apply
    fi
    return 1
}

reissue_all() {   # Nginx server_name + one certificate for main + extra domains
    local p names="" d
    if origin_active; then
        echo "Origin certificate mode is ON: Certbot is skipped (delete $APP_DIR/.origin_cert to use Let's Encrypt)"; return 1
    fi
    local -a dargs=() mail_opt=(--register-unsafely-without-email)
    p="$(get_domain)"; [[ -z "$p" ]] && { err "Set the main domain first."; return 1; }
    for d in $(domains_all); do names+="$d "; dargs+=(-d "$d"); done
    mkdir -p /var/www/eyad-acme
    write_nginx_conf "${names% }" >>"$LOG_FILE" 2>&1 || return 1
    certbot certonly --webroot -w /var/www/eyad-acme --cert-name "$p" "${dargs[@]}" --expand \
        --non-interactive --agree-tos "${mail_opt[@]}" >>"$LOG_FILE" 2>&1 || return 1
    haproxy_apply >>"$LOG_FILE" 2>&1
}

# ------------------------------ SELF-TEST -----------------------------------
ws_probe() {   # ws_probe <host> <port> <tls|plain> <sni/host> <path>
    python3 - "$@" <<'PYEOF'
import sys, socket, ssl
host, port, mode, sni, path = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
try:
    s = socket.create_connection((host, port), timeout=6)
    if mode == "tls":
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        s = ctx.wrap_socket(s, server_hostname=sni)
    s.settimeout(6)
    req = "GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n" % (path, sni)
    s.sendall(req.encode())
    data = b""
    while b"\r\n\r\n" not in data:
        d = s.recv(4096)
        if not d:
            break
        data += d
    head = data.split(b"\r\n")[0].decode(errors="replace")
    rest = data.split(b"\r\n\r\n", 1)[1] if b"\r\n\r\n" in data else b""
    if not head.startswith("HTTP/1.1 101"):
        print("FAIL (%s)" % head)
        sys.exit(1)
    if not rest.startswith(b"SSH-"):
        rest += s.recv(256)
    if rest.startswith(b"SSH-"):
        print("OK  (101 + %s)" % rest.split(b"\r\n")[0].decode(errors="replace"))
        sys.exit(0)
    print("FAIL (101 but no SSH banner)")
    sys.exit(1)
except Exception as e:
    print("FAIL (%s)" % e)
    sys.exit(1)
PYEOF
}

ssl_ssh_probe() {   # ssl_ssh_probe <host> <port> <sni> <send|wait>   (SSH directly inside TLS)
    python3 - "$@" <<'PYEOF'
import sys, socket, ssl
host, port, sni, how = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
try:
    s = socket.create_connection((host, port), timeout=6)
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    s = ctx.wrap_socket(s, server_hostname=sni)
    s.settimeout(8)
    if how == "send":
        s.sendall(b"SSH-2.0-EyadSelfTest\r\n")
    data = s.recv(256)
    if data.startswith(b"SSH-"):
        print("OK  (%s)" % data.split(b"\r\n")[0].decode(errors="replace"))
        sys.exit(0)
    print("FAIL (got %r)" % data[:40])
    sys.exit(1)
except Exception as e:
    print("FAIL (%s)" % e)
    sys.exit(1)
PYEOF
}

selftest_run() {
    local bad=0 host spec port mode path r d ip a
    host="$(get_host)"; ip="$(get_ip)"
    echo -e "${W}EYAD TECH self-test   host: ${host}  ip: ${ip}${N}\n"
    for spec in xray nginx ssh eyad-ws-ssh eyadtech-limiter; do
        if systemctl is-active --quiet "$spec" 2>/dev/null; then echo -e "  ${G}[OK]${N}   service $spec"
        else echo -e "  ${R}[FAIL]${N} service $spec"; bad=$((bad+1)); fi
    done
    if has_tls; then
        echo -e "  ${G}[OK]${N}   certificate: $(openssl x509 -enddate -noout -in "/etc/letsencrypt/live/$(get_domain)/cert.pem" 2>/dev/null | sed 's/notAfter=/expires /')"
        if systemctl is-active --quiet haproxy 2>/dev/null; then echo -e "  ${G}[OK]${N}   service haproxy"
        else
            echo -e "  ${R}[FAIL]${N} service haproxy"; bad=$((bad+1))
            journalctl -u haproxy --no-pager -n 6 -o cat 2>/dev/null | cut -c1-110 | sed 's/^/           /'
        fi
        if haproxy -c -q -f "$HAP_CFG" >/dev/null 2>&1; then echo -e "  ${G}[OK]${N}   haproxy config valid"
        else
            echo -e "  ${R}[FAIL]${N} haproxy config"; bad=$((bad+1))
            haproxy -c -f "$HAP_CFG" 2>&1 | head -4 | cut -c1-110 | sed 's/^/           /'
        fi
        [[ -f "$APP_DIR/.tls_fallback" ]] && echo -e "  ${Y}[WARN]${N} HAProxy failed - Nginx fallback active: TLS + WebSocket work, SSH-over-SSL does not"
    else
        echo -e "  ${Y}[--]${N}   no SSL certificate yet (443 is closed)  -> menu > 6 > 6 > 1"
    fi
    xray run -test -c "$XRAY_CONF" >/dev/null 2>&1 && echo -e "  ${G}[OK]${N}   xray config valid" || { echo -e "  ${R}[FAIL]${N} xray config"; bad=$((bad+1)); }
    nginx -t >/dev/null 2>&1 && echo -e "  ${G}[OK]${N}   nginx config valid" || { echo -e "  ${R}[FAIL]${N} nginx config"; bad=$((bad+1)); }
    echo -e "\n  ${W}Listening ports:${N} $(ss -Htln | awk '{print $4}' | sed 's/.*://' | sort -un | tr '\n' ' ')"
    echo -e "\n  ${W}SSH over WebSocket (Nginx -> bridge -> sshd):${N}"
    r="$(ws_probe 127.0.0.1 "$PORT_SSHWS" plain "$host" /)"; echo -e "  bridge direct      : $r"; [[ "$r" == OK* ]] || bad=$((bad+1))
    for spec in "80:plain:/" "80:plain:/ssh-ws" "8080:plain:/"; do
        IFS=: read -r port mode path <<<"$spec"
        r="$(ws_probe 127.0.0.1 "$port" "$mode" "$host" "$path")"
        printf "  port %-4s %-8s: %s\n" "$port" "$path" "$r"; [[ "$r" == OK* ]] || bad=$((bad+1))
    done
    echo -e "\n  ${W}TLS (HAProxy -> Nginx -> bridge):${N}"
    if has_tls; then
        for spec in "443:tls:/" "443:tls:/ssh-ws" "8443:tls:/"; do
            IFS=: read -r port mode path <<<"$spec"
            r="$(ws_probe 127.0.0.1 "$port" "$mode" "$host" "$path")"
            printf "  port %-4s %-8s: %s\n" "$port" "$path" "$r"; [[ "$r" == OK* ]] || bad=$((bad+1))
        done
        echo -e "\n  ${W}SSH over SSL (direct, no payload):${N}"
        r="$(ssl_ssh_probe 127.0.0.1 443 "$host" send)"; echo -e "  443 client-first   : $r"; [[ "$r" == OK* ]] || bad=$((bad+1))
        r="$(ssl_ssh_probe 127.0.0.1 443 "$host" wait)"; echo -e "  443 server-first   : $r"; [[ "$r" == OK* ]] || bad=$((bad+1))
        r="$(ssl_ssh_probe 127.0.0.1 8443 "$host" send)"; echo -e "  8443 client-first  : $r"; [[ "$r" == OK* ]] || bad=$((bad+1))
    else
        echo -e "  ${Y}skipped (no SSL certificate)${N}"
    fi
    echo -e "\n  ${W}Domain / Cloudflare:${N}"
    d="$(get_domain)"
    if [[ -z "$d" ]]; then echo -e "  ${Y}no domain set${N}"
    else
        a="$(dig +short A "$d" 2>/dev/null | grep -E '^[0-9.]+$' | head -1)"
        if [[ "$a" == "$ip" ]]; then echo -e "  ${G}[OK]${N}   $d -> this server (DNS only)"
        elif [[ -n "$a" ]] && is_cf_ip "$a"; then echo -e "  ${Y}[CF]${N}   $d is proxied by Cloudflare ($a)"
        else echo -e "  ${R}[FAIL]${N} $d resolves to ${a:-nothing}"; fi
    fi
    echo; if [[ $bad -eq 0 ]]; then echo -e "${G}ALL CHECKS PASSED${N}"; else echo -e "${R}${bad} CHECK(S) FAILED${N}  - check $LOG_FILE or contact support (${OWNER_NAME})"; fi
    return $bad
}

tools_selftest() {
    ui_page "SERVER TOOLS  ›  SELF-TEST"
    selftest_run
    pause
}

# ============================================================================
#  SSH accounts - verified connection formats, copy, UDP
# ============================================================================
SSH_ACC_DB="$APP_DIR/ssh_accounts.db"      # user|created|password   (root-only, chmod 600)

ssh_acc_save() {   # user pass
    mkdir -p "$APP_DIR"; touch "$SSH_ACC_DB"; chmod 600 "$SSH_ACC_DB"
    sed -i "/^${1}|/d" "$SSH_ACC_DB"
    echo "${1}|$(date +%F)|${2}" >> "$SSH_ACC_DB"
}
ssh_acc_pass()    { grep "^${1}|" "$SSH_ACC_DB" 2>/dev/null | head -1 | cut -d'|' -f3-; }
ssh_acc_created() { grep "^${1}|" "$SSH_ACC_DB" 2>/dev/null | head -1 | cut -d'|' -f2; }
ssh_acc_forget()  { [[ -f "$SSH_ACC_DB" ]] && sed -i "/^${1}|/d" "$SSH_ACC_DB"; return 0; }

ssh_add_user() {     # user pass days limit
    local u="$1" p="$2" days="$3" lim="$4" exp
    exp="$(date -d "+${days} days" +%F)"
    useradd -M -s /bin/false "$u" || return 1
    echo "${u}:${p}" | chpasswd || { userdel "$u" 2>/dev/null; return 1; }
    chage -E "$exp" "$u"
    eg register ssh "$u" "$lim"
    ssh_acc_save "$u" "$p"
}

udp_available() {   # 0 only if a UDP-Custom compatible service is really running
    local s
    for s in udp-custom udp_custom udpcustom; do
        if systemctl is-active --quiet "$s" 2>/dev/null; then UDP_SVC="$s"; return 0; fi
    done
    return 1
}

ssh_formats() {     # ssh_formats <user> <pass>  -> prints 3 verified blocks, sets FMT_WS/FMT_SSL/FMT_UDP
    local u="$1" p="$2" dom host r1 r2 l
    dom="$(get_domain)"; host="${dom:-$(get_ip)}"
    FMT_WS="${host}:80@${u}:${p}"; FMT_SSL="${host}:443@${u}:${p}"; FMT_UDP=""; FMT_SDNS=""
    [[ -z "$dom" ]] && warn "No domain configured - the server IP is used (SSL needs a domain)."
    info "Verifying the connection paths on this server..."
    r1="$(ws_probe 127.0.0.1 80 plain "$host" /)"
    r2="$(ssl_ssh_probe 127.0.0.1 443 "$host" send)"
    echo
    ui_top
    if [[ "$r1" == OK* ]]; then ui_row "${W}SSH WS${N}   ${G}● VERIFIED${N}  (port 80, WebSocket → SSH)"
    else ui_row "${W}SSH WS${N}   ${R}○ NOT WORKING${N}  ${r1}"; fi
    ui_val "$G" "$FMT_WS"
    ui_sep
    if [[ "$r2" == OK* ]]; then ui_row "${W}SSL${N}      ${G}● VERIFIED${N}  (port 443, SSH inside TLS)"
    else ui_row "${W}SSL${N}      ${R}○ NOT WORKING${N}  ${r2}"; ui_row "${Y}fix: menu → 6 → 6 (DOMAIN & SSL), then SERVER TOOLS → self-test${N}"; fi
    ui_val "$G" "$FMT_SSL"
    ui_sep
    if udp_available; then
        FMT_UDP="${host}:1-65535@${u}:${p}"
        ui_row "${W}UDP${N}      ${G}● SERVICE ACTIVE${N}  (${UDP_SVC})"
        ui_val "$G" "$FMT_UDP"
        ui_row "${Y}1-65535 is a port RANGE for the client, not a list of open ports.${N}"
    else
        ui_row "${W}UDP${N}      ${Y}○ NOT AVAILABLE${N}  no UDP Custom service is installed here"
        ui_row "${Y}Install it from the main menu → 7 (UDP CUSTOM).${N}"
    fi
    ui_sep
    if sdns_available; then
        FMT_SDNS="NS: $(sdns_ns)"$'\n'"KEY: $(sdns_pub)"$'\n'"USER: ${u}"$'\n'"PASS: ${p}"
        ui_row "${W}SlowDNS${N}  ${G}● SERVICE ACTIVE${N}  (DNS tunnel → SSH)"
        while IFS= read -r l; do ui_val "$G" "$l"; done <<<"$FMT_SDNS"
    else
        if sdns_installed; then
            ui_row "${W}SlowDNS${N}  ${R}○ STOPPED${N}  installed but not running (menu → 8 → 3)"
        else
            ui_row "${W}SlowDNS${N}  ${Y}○ NOT AVAILABLE${N}  not installed here (menu → 8)"
        fi
    fi
    ui_bot
}

ui_copy() {         # ui_copy "label" "text"  (OSC52 clipboard + a clean line to long-press)
    printf '\033]52;c;%s\a' "$(printf '%s' "$2" | base64 -w0)"
    echo; ui_top; ui_row "${W}$1${N}"; while IFS= read -r l; do ui_val "$G" "$l"; done <<<"$2"; ui_bot
    info "Copied to your terminal clipboard if it supports it - otherwise long-press the green line."
}

ssh_copy_menu() {   # uses FMT_*
    local c all
    while true; do
        echo
        local -a mo=("1:Copy SSH WS" "2:Copy SSL")
        [[ -n "$FMT_UDP"  ]] && mo+=("3:Copy UDP")
        [[ -n "$FMT_SDNS" ]] && mo+=("4:Copy SlowDNS")
        mo+=("5:Copy ALL" "0:Continue")
        ui_opts "${mo[@]}"
        ui_select c
        case "$c" in
            1) ui_copy "SSH WS" "$FMT_WS" ;;
            2) ui_copy "SSL" "$FMT_SSL" ;;
            3) [[ -n "$FMT_UDP" ]] && ui_copy "UDP" "$FMT_UDP" || warn "UDP is not available." ;;
            4) [[ -n "$FMT_SDNS" ]] && ui_copy "SlowDNS" "$FMT_SDNS" || warn "SlowDNS is not available." ;;
            5) all="SSH WS:"$'\n'"$FMT_WS"$'\n\n'"SSL:"$'\n'"$FMT_SSL"
               [[ -n "$FMT_UDP" ]] && all+=$'\n\n'"UDP:"$'\n'"$FMT_UDP"
               [[ -n "$FMT_SDNS" ]] && all+=$'\n\n'"SlowDNS:"$'\n'"$FMT_SDNS"
               printf '\033]52;c;%s\a' "$(printf '%s' "$all" | base64 -w0)"
               echo; ui_top; while IFS= read -r l; do ui_val "$G" "$l"; done <<<"$all"; ui_bot
               info "Copied to your terminal clipboard if supported - otherwise long-press to select." ;;
            0) return ;;
            *) warn "Invalid option" ;;
        esac
    done
}

ssh_create() {
    local u p days lim
    ui_page "SSH  ›  CREATE USER"
    ui_in "Username" u
    valid_name "$u" || { err "Invalid name (3-32 chars: letters, numbers, _ -)"; pause; return; }
    id "$u" &>/dev/null && { err "User already exists on the system."; pause; return; }
    read -rp "$(printf '%b' "  ${C}›${N} Password ${Y}(empty = random)${N} ${Y}:${N} ")" p
    [[ -z "$p" ]] && p="$(rand_pass)"
    ask_num "Days valid" 30 1 3650 || { pause; return; }; days="$NUM"
    info "0 = unlimited devices"
    ask_num "Max simultaneous devices" 1 0 100 || { pause; return; }; lim="$NUM"
    ssh_add_user "$u" "$p" "$days" "$lim" || { err "Failed to create the account."; pause; return; }
    echo; ok "SSH account created"
    ui_top
    ui_kv "Username" "$u"
    ui_kv "Password" "$p"
    ui_kv "Expires" "$(ssh_exp_text "$u")"
    ui_kv "Max conn" "$([[ $lim -gt 0 ]] && echo "$lim" || echo unlimited)"
    ui_bot
    echo
    ssh_formats "$u" "$p"
    ssh_copy_menu
}

ssh_account_details() {
    local u p lim
    ui_page "SSH  ›  ACCOUNT DETAILS"
    ssh_list_inline
    ui_in "Username" u
    if ! { valid_name "$u" && id "$u" &>/dev/null; }; then err "User not found."; pause; return; fi
    p="$(ssh_acc_pass "$u")"; lim="$(ssh_limit_get "$u")"
    ui_top
    ui_row "${Y}Username${N} : ${W}$u${N}"
    ui_row "${Y}Created ${N} : ${W}$(ssh_acc_created "$u")${N}"
    ui_row "${Y}Expires ${N} : ${W}$(ssh_exp_text "$u")${N}  ($(ssh_is_expired "$u" && echo expired || echo active))"
    ui_row "${Y}Limit   ${N} : ${W}${lim:-unlimited}${N}    ${Y}Online${N}: ${W}$(ssh_online "$u")${N}"
    ui_bot
    if [[ -z "$p" ]]; then
        echo; warn "The password of this account is not stored (created with an older version, or restored)."
        info "Set a new one with: SSH → 4 (Edit user) → 1, and the formats will be available."
        pause; return
    fi
    echo; ssh_formats "$u" "$p"; ssh_copy_menu
}

ssh_conn_info() {
    local port host
    host="$(get_host)"
    port="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; port="${port:-22}"
    ui_top
    ui_row "${Y}Host${N}  : ${W}${host}${N}"
    ui_row "${Y}Ports${N} : ${port} direct | 80 WS | 443 SSL/TLS | 8080 WS | 8443 SSL"
    ui_sep
    ui_row "${W}WebSocket payload (HTTP Injector / HTTP Custom):${N}"
    ui_row "${G}GET / HTTP/1.1[crlf]Host: ${host}[crlf]Upgrade: websocket[crlf][crlf]${N}"
    ui_row "${G}GET /ssh-ws HTTP/1.1[crlf]Host: ${host}[crlf]Upgrade: websocket[crlf]Connection: Upgrade[crlf][crlf]${N}"
    ui_sep
    if tls_up; then
        ui_row "${G}●${N} Port 443: SSL/TLS (SNI = ${host})  → SSH directly, no payload needed"
        ui_row "${G}●${N} Port 443: SSL/TLS + payload above also works"
    else
        ui_row "${Y}⚠ Port 443 is closed: no SSL certificate yet (menu → 6 → 6 → 1)${N}"
    fi
    ui_bot
}

udpgw_setup() {
    ensure_pkg badvpn badvpn-udpgw || { err "The 'badvpn' package is not available on this system."; return 1; }
    cat > /etc/systemd/system/eyad-udpgw.service <<'EOF'
[Unit]
Description=EYAD TECH UDPGW (badvpn)
After=network.target

[Service]
ExecStart=/usr/bin/badvpn-udpgw --listen-addr 127.0.0.1:7300 --max-clients 500 --max-connections-for-client 20
Restart=always

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload && systemctl enable --now eyad-udpgw && sleep 1 && systemctl is-active --quiet eyad-udpgw
}

udp_menu() {
    local c
    while true; do
        ui_page "SSH  ›  UDP"
        ui_top
        if udp_available; then ui_row "${G}●${N} UDP Custom service: ${W}${UDP_SVC}${N} (active)"
        else ui_row "${Y}○${N} UDP Custom (DOMAIN:1-65535@user:pass): ${Y}not installed${N}"
             ui_row "  Install it from the main menu → 7 (UDP CUSTOM)."; fi
        if systemctl is-active --quiet eyad-udpgw 2>/dev/null; then ui_row "${G}●${N} UDPGW (UDP over SSH): ${W}127.0.0.1:7300${N} (active)"
        else ui_row "${Y}○${N} UDPGW (UDP over SSH): not running"; fi
        ui_bot; echo
        info "UDPGW lets SSH accounts carry UDP (calls / games) when the app's UDPGW is 127.0.0.1:7300."
        echo
        ui_opts "1:Install / start UDPGW" "2:Stop & remove UDPGW" "0:Back"
        ui_select c
        case "$c" in
            1) if udpgw_setup; then ok "UDPGW running on 127.0.0.1:7300."; else err "UDPGW setup failed."; fi; pause ;;
            2) confirm "Stop and remove UDPGW?" && { systemctl disable --now eyad-udpgw >/dev/null 2>&1; rm -f /etc/systemd/system/eyad-udpgw.service; systemctl daemon-reload; ok "Removed."; }; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# ============================================================================
#  SERVER MESSAGE  (draft -> review -> SAVE, colors, preview)
#  Files in $MSG_DIR:  ssh_raw.txt (saved text)  color (saved color name)  global_on (enabled)
#                      draft.txt / draft_color (unsaved work)   ssh_default.txt (what sshd sends)
# ============================================================================
MSG_COLOR_NAMES=("RED" "GREEN" "YELLOW" "BLUE" "MAGENTA" "CYAN" "WHITE" "BRIGHT RED" "BRIGHT GREEN" "BRIGHT YELLOW" "BRIGHT BLUE" "BRIGHT MAGENTA" "BRIGHT CYAN" "BRIGHT WHITE" "DEFAULT")
MSG_COLOR_ANSI=(31 32 33 34 35 36 37 91 92 93 94 95 96 97 0)
MSG_COLOR_HTML=("#FF3030" "#22B422" "#D2A000" "#3C64FF" "#C814C8" "#00B4B4" "#C8C8C8" "#FF6060" "#60FF60" "#FFFF60" "#7894FF" "#FF70FF" "#60FFFF" "#FFFFFF" "")

msg_color_idx() { local i; for i in "${!MSG_COLOR_NAMES[@]}"; do [[ "${MSG_COLOR_NAMES[$i]}" == "$1" ]] && { echo "$i"; return; }; done; echo 14; }
msg_saved_color() { local c; c="$(cat "$MSG_DIR/color" 2>/dev/null)"; echo "${c:-DEFAULT}"; }
msg_draft_color() { local c; c="$(cat "$MSG_DIR/draft_color" 2>/dev/null)"; echo "${c:-DEFAULT}"; }

msg_paint() {   # msg_paint <color-name> <file>   colored terminal preview
    local code line
    code="${MSG_COLOR_ANSI[$(msg_color_idx "$1")]}"
    while IFS= read -r line || [[ -n "$line" ]]; do
        printf "  ${Y}│${N} \033[%sm%s\033[0m\n" "$code" "$line"
    done < "$2"
}

msg_render() {  # saved raw text + color -> file served by sshd (HTML <font> tag when a color is set)
    local html line out="" raw="$MSG_DIR/ssh_raw.txt"
    html="${MSG_COLOR_HTML[$(msg_color_idx "$(msg_saved_color)")]}"
    if [[ -z "$html" ]]; then cp "$raw" "$MSG_DIR/ssh_default.txt"
    else
        while IFS= read -r line || [[ -n "$line" ]]; do out+="<font color=\"${html}\">${line}</font><br>"$'\n'; done < "$raw"
        printf '%s' "$out" > "$MSG_DIR/ssh_default.txt"
    fi
    chmod 644 "$MSG_DIR/ssh_default.txt"
}

msg_draft_init() {   # make sure a working draft exists (copy of the saved message)
    mkdir -p "$MSG_DIR"
    [[ -f "$MSG_DIR/draft.txt" ]] && return 0
    if [[ -s "$MSG_DIR/ssh_raw.txt" ]]; then cp "$MSG_DIR/ssh_raw.txt" "$MSG_DIR/draft.txt"; msg_saved_color > "$MSG_DIR/draft_color"
    else : > "$MSG_DIR/draft.txt"; echo DEFAULT > "$MSG_DIR/draft_color"; fi
}

msg_draft_preview() {
    local c; c="$(msg_draft_color)"
    ui_top; ui_row "${W}PREVIEW${N}  color: ${W}${c}${N}"; ui_sep
    if [[ -s "$MSG_DIR/draft.txt" ]]; then msg_paint "$c" "$MSG_DIR/draft.txt"; else ui_row "${Y}(empty)${N}"; fi
    ui_bot
}

msg_save() {
    if [[ ! -s "$MSG_DIR/draft.txt" ]]; then
        if [[ -f "$MSG_DIR/draft.txt" ]]; then err "The message is empty - nothing to save."; else info "No unsaved changes. Use CREATE NEW MESSAGE first."; fi
        return 1
    fi
    cp "$MSG_DIR/draft.txt" "$MSG_DIR/ssh_raw.txt"
    cp "$MSG_DIR/draft_color" "$MSG_DIR/color" 2>/dev/null || echo DEFAULT > "$MSG_DIR/color"
    msg_render
    if [[ ! -f "$MSG_DIR/state_init" ]]; then touch "$MSG_DIR/global_on" "$MSG_DIR/state_init"; fi   # first save = enabled
    rm -f "$MSG_DIR/draft.txt" "$MSG_DIR/draft_color"
    if msg_apply_banner; then
        ok "Message saved  (color: $(msg_saved_color), state: $([[ -f "$MSG_DIR/global_on" ]] && echo ENABLED || echo DISABLED))"
    else
        err "Saved to disk but the SSH server rejected the configuration."; return 1
    fi
}

msg_colors_pick() {
    local i n c
    ui_page "SERVER MESSAGE  ›  CHANGE COLORS"
    ui_top
    for i in "${!MSG_COLOR_NAMES[@]}"; do
        printf "  ${Y}│${N} ${G}%3s${N}${Y} ›${N} \033[%sm%s\033[0m\n" "$((i+1))" "${MSG_COLOR_ANSI[$i]}" "${MSG_COLOR_NAMES[$i]}"
    done
    ui_bot; echo
    ui_select n
    if [[ "$n" =~ ^[0-9]+$ ]] && (( n >= 1 && n <= 15 )); then
        msg_draft_init
        echo "${MSG_COLOR_NAMES[$((n-1))]}" > "$MSG_DIR/draft_color"
        ok "Color set to ${MSG_COLOR_NAMES[$((n-1))]} (not saved yet)."
    else
        warn "Invalid number - color unchanged."
    fi
}

msg_edit_text() {   # line editor for the draft
    local c n old new
    msg_draft_init
    while true; do
        ui_page "SERVER MESSAGE  ›  EDIT"
        ui_top
        if [[ -s "$MSG_DIR/draft.txt" ]]; then nl -ba -w3 -s'  ' "$MSG_DIR/draft.txt" | while IFS= read -r l; do ui_rowr "$l"; done
        else ui_row "${Y}(empty)${N}"; fi
        ui_bot; echo
        ui_opts "1:Replace the whole message" "2:Edit one line" "3:Add a line" "4:Delete a line" "0:Done"
        ui_select c
        case "$c" in
            1) read_multiline
               [[ -z "${REPLY_TEXT//[[:space:]]/}" ]] && { warn "Empty input - message unchanged."; sleep 1; continue; }
               printf '%s' "$REPLY_TEXT" > "$MSG_DIR/draft.txt" ;;
            2) ui_in "Line number" n
               old="$(sed -n "${n}p" "$MSG_DIR/draft.txt" 2>/dev/null)"
               if [[ "$n" =~ ^[0-9]+$ ]] && (( n >= 1 && n <= $(wc -l < "$MSG_DIR/draft.txt") )); then
                   read -e -i "$old" -rp "  › " new
                   NEWL="$new" awk -v n="$n" 'NR==n{print ENVIRON["NEWL"]; next}1' "$MSG_DIR/draft.txt" > "$MSG_DIR/draft.tmp" && mv "$MSG_DIR/draft.tmp" "$MSG_DIR/draft.txt"
               else warn "No such line."; sleep 1; fi ;;
            3) read -rp "  › " new; printf '%s\n' "$new" >> "$MSG_DIR/draft.txt" ;;
            4) ui_in "Line number to delete" n
               if [[ "$n" =~ ^[0-9]+$ ]] && (( n >= 1 && n <= $(wc -l < "$MSG_DIR/draft.txt") )); then sed -i "${n}d" "$MSG_DIR/draft.txt"; else warn "No such line."; sleep 1; fi ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

msg_review() {   # SAVE / CHANGE COLORS / EDIT / CANCEL
    local c
    while true; do
        ui_page "SERVER MESSAGE  ›  REVIEW"
        msg_draft_preview; echo
        warn "NOT SAVED yet - choose 1 (SAVE MESSAGE) to keep it."
        ui_opts "1:SAVE MESSAGE" "2:CHANGE COLORS" "3:EDIT MESSAGE" "4:CANCEL"
        ui_select c
        case "$c" in
            1) msg_save; pause; return ;;
            2) msg_colors_pick; sleep 1 ;;
            3) msg_edit_text ;;
            4) if confirm "Discard the unsaved message?"; then rm -f "$MSG_DIR/draft.txt" "$MSG_DIR/draft_color"; info "Cancelled."; pause; return; fi ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}


msg_edit_entry() {
    local c
    ui_page "SERVER MESSAGE  ›  EDIT MESSAGE"
    ui_opts "1:Global message (all SSH accounts)" "2:A single account" "3:Notes for VMess / VLESS / Trojan / SS" "0:Back"
    ui_select c
    case "$c" in
        1) msg_edit_text; msg_review ;;
        2) msg_set_user ;;
        3) msg_proto_note ;;
        *) return ;;
    esac
}

msg_colors_entry() { msg_draft_init; msg_colors_pick; sleep 1; msg_review; }

msg_preview() {
    ui_page "SERVER MESSAGE  ›  PREVIEW"
    info "SAVED message (state: $([[ -f "$MSG_DIR/global_on" ]] && echo ENABLED || echo DISABLED))"
    if [[ -s "$MSG_DIR/ssh_raw.txt" ]]; then ui_top; ui_row "${W}color: $(msg_saved_color)${N}"; ui_sep; msg_paint "$(msg_saved_color)" "$MSG_DIR/ssh_raw.txt"; ui_bot
    else warn "No saved message yet."; fi
    if [[ -s "$MSG_DIR/draft.txt" ]]; then echo; info "UNSAVED draft:"; msg_draft_preview; fi
    if [[ -s "$MSG_DIR/ssh_default.txt" ]]; then
        echo; info "Exact text sent to the app (HTML tags are rendered by HTTP Custom):"
        ui_top; sed 's/^/  │ /' "$MSG_DIR/ssh_default.txt"; ui_bot
    fi
    echo
    if [[ -s "$MSG_DIR/ssh_raw.txt" ]] && confirm "Test now against the local SSH server?"; then msg_test; return; fi
    pause
}

msg_toggle() {
    ui_page "SERVER MESSAGE  ›  ENABLE / DISABLE"
    [[ -s "$MSG_DIR/ssh_raw.txt" ]] || { warn "No saved message yet."; pause; return; }
    if [[ -f "$MSG_DIR/global_on" ]]; then rm -f "$MSG_DIR/global_on"; msg_apply_banner && ok "Message DISABLED (kept on disk)."
    else touch "$MSG_DIR/global_on" "$MSG_DIR/state_init"; msg_apply_banner && ok "Message ENABLED."; fi
    pause
}

msg_delete() {
    ui_page "SERVER MESSAGE  ›  DELETE MESSAGE"
    if [[ ! -s "$MSG_DIR/ssh_raw.txt" && ! -s "$MSG_DIR/draft.txt" ]]; then warn "Nothing to delete."; pause; return; fi
    confirm "Delete the saved message and any draft?" || { info "Cancelled."; pause; return; }
    rm -f "$MSG_DIR/ssh_raw.txt" "$MSG_DIR/color" "$MSG_DIR/ssh_default.txt" "$MSG_DIR/global_on" "$MSG_DIR/draft.txt" "$MSG_DIR/draft_color"
    msg_apply_banner && ok "Message deleted."
    pause
}

msg_menu() {
    local c
    mkdir -p "$MSG_DIR"
    while true; do
        ui_page "SERVER MESSAGE"
        ui_top
        ui_row "${Y}Saved  ${N}: $([[ -s "$MSG_DIR/ssh_raw.txt" ]] && echo "${G}yes${N} (color $(msg_saved_color))" || echo "${Y}no${N}")"
        ui_row "${Y}State  ${N}: $([[ -f "$MSG_DIR/global_on" && -s "$MSG_DIR/ssh_raw.txt" ]] && echo "${G}ENABLED${N}" || echo "${Y}disabled${N}")"
        ui_row "${Y}Draft  ${N}: $([[ -s "$MSG_DIR/draft.txt" ]] && echo "${Y}unsaved changes${N}" || echo "none")"
        ui_bot; echo
        ui_opts "1:CREATE NEW MESSAGE" "2:EDIT MESSAGE" "3:CHANGE COLORS" "4:PREVIEW MESSAGE" "5:SAVE MESSAGE" "6:DELETE MESSAGE" "7:ENABLE / DISABLE" "8:BACK"
        ui_select c
        case "$c" in
            1) msg_create_new ;;
            2) msg_edit_entry ;;
            3) msg_colors_entry ;;
            4) msg_preview ;;
            5) msg_save; pause ;;
            6) msg_delete ;;
            7) msg_toggle ;;
            8|0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}


# ============================================================================
#  MENUS  -  every menu uses ui_page + ui_opts + ui_select
# ============================================================================
ssh_menu() {
    local c
    while true; do
        ui_page "SSH"
        ui_opts "1:Create user" "2:Bulk create" "3:Delete user" "4:Edit user" "5:Renew user" "6:List all" "7:Active" "8:Expired" "9:Online now" "10:Search" "11:Connection info" "12:Account details" "13:UDP / UDPGW" "0:Back"
        ui_select c
        case "$c" in
            1) ssh_create ;;
            2) ssh_bulk ;;
            3) ssh_delete ;;
            4) ssh_edit ;;
            5) ssh_renew ;;
            6) ui_page "SSH  ›  ALL USERS"; ssh_table all; pause ;;
            7) ui_page "SSH  ›  ACTIVE"; ssh_table active; pause ;;
            8) ui_page "SSH  ›  EXPIRED"; ssh_table expired; pause ;;
            9) ui_page "SSH  ›  ONLINE NOW"; ssh_table online; pause ;;
            10) ssh_search ;;
            11) ui_page "SSH  ›  CONNECTION INFO"; ssh_conn_info; pause ;;
            12) ssh_account_details ;;
            13) udp_menu ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

xray_menu() {   # proto label
    local proto="$1" label="$2" c T
    T="${label^^}"
    while true; do
        ui_page "$T"
        ui_opts "1:Create user" "2:Delete user" "3:List users" "4:Active / Expired" "5:Edit (renew / secret)" "6:Suspend / Resume" "7:Show link" "8:Export account" "9:Export all" "10:Connection settings" "11:Traffic usage" "0:Back"
        ui_select c
        case "$c" in
            1) xray_create "$proto" "$label" ;;
            2) xray_delete "$proto" "$label" ;;
            3) ui_page "$T  ›  USERS"; xray_status_list "$proto" "$label" all; pause ;;
            4) ui_page "$T  ›  ACTIVE"; xray_status_list "$proto" "$label" active
               ui_page "$T  ›  EXPIRED"; xray_status_list "$proto" "$label" expired; pause ;;
            5) xray_edit_user "$proto" "$label" ;;
            6) xray_suspend "$proto" "$label" ;;
            7) xray_show "$proto" "$label" ;;
            8) xray_export_account "$proto" "$label" ;;
            9) xray_export_all "$proto" "$label" ;;
            10) xray_conn_info "$proto" "$label" ;;
            11) xray_traffic "$proto" "$label" ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

domain_menu() {
    local c
    while true; do
        ui_page "DOMAIN & SSL"
        ui_opts "1:Set main domain + SSL" "2:Add extra domain" "3:Remove extra domain" "4:List domains" "5:Check DNS records" "6:Verify domain → server" "7:Install / re-issue SSL" "8:Renew SSL now" "9:Auto-renew" "10:Certificate expiry" "11:Check HTTPS" "0:Back"
        ui_select c
        case "$c" in
            1) domain_setup ;; 2) dm_add ;; 3) dm_remove ;; 4) dm_list ;;
            5) dm_dns ;; 6) dm_verify ;; 7) dm_install ;; 8) dm_renew ;;
            9) dm_auto ;; 10) dm_expiry ;; 11) dm_https ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

monitor_menu() {
    local c
    while true; do
        ui_page "SYSTEM MONITOR"
        ui_opts "1:Overview" "2:Network traffic" "3:Running services" "4:Active connections" "5:Speed test" "6:Live monitor" "0:Back"
        ui_select c
        case "$c" in
            1) mon_overview ;; 2) mon_network ;; 3) mon_services ;;
            4) mon_connections ;; 5) mon_speed ;; 6) mon_live ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

security_menu() {
    local c
    while true; do
        ui_page "SECURITY"
        ui_opts "1:Protection status" "2:Failed login attempts" "3:SSH login history" "4:Suspicious attempts" "5:Fail2Ban" "6:Security updates" "7:Open ports" "8:Users & permissions" "0:Back"
        ui_select c
        case "$c" in
            1) sec_status ;; 2) sec_failed ;; 3) sec_history ;; 4) sec_suspicious ;;
            5) sec_f2b ;; 6) sec_updates ;; 7) sec_ports ;; 8) sec_users ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

sec_f2b() {
    local c ip mr bt
    while true; do
        ui_page "SECURITY  ›  FAIL2BAN"
        ui_top; ui_row "${Y}Status${N} : ${W}$(systemctl is-active fail2ban 2>/dev/null || echo 'not installed')${N}"; ui_bot; echo
        ui_opts "1:Install / enable (SSH jail)" "2:Status + banned IPs" "3:Unban IP" "4:Ban IP" "5:Change maxretry / bantime" "6:Disable" "0:Back"
        ui_select c
        case "$c" in
            1) if f2b_install; then ok "Fail2Ban active (maxretry 5, ban 1h, your IP whitelisted)."; else err "Could not enable Fail2Ban."; fi; pause ;;
            2) fail2ban-client status sshd 2>&1 | sed 's/^/  /'; pause ;;
            3) ui_in "IP to unban" ip; fail2ban-client set sshd unbanip "$ip" 2>&1 | sed 's/^/  /'; pause ;;
            4) ui_in "IP to ban" ip
               if [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then fail2ban-client set sshd banip "$ip" 2>&1 | sed 's/^/  /'; else err "Invalid IP"; fi; pause ;;
            5) ask_num "maxretry" 5 1 50 || { pause; continue; }; mr="$NUM"
               ui_in "bantime (e.g. 30m, 1h, 1d) [1h]" bt; bt="${bt:-1h}"
               [[ "$bt" =~ ^[0-9]+[smhd]$ ]] || { err "Invalid bantime"; pause; continue; }
               f2b_install "$mr" "$bt" && ok "Updated."; pause ;;
            6) confirm "Stop and disable Fail2Ban?" && { systemctl disable --now fail2ban >/dev/null 2>&1; ok "Disabled."; }; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

backup_menu() {
    local c
    while true; do
        ui_page "BACKUP & RESTORE"
        ui_opts "1:Backup everything" "2:Backup database only" "3:Restore" "4:List backups" "5:Download" "6:Schedule / retention" "7:Manage old backups" "0:Back"
        ui_select c
        case "$c" in
            1) backup_create_ui full ;; 2) backup_create_ui db ;; 3) backup_restore ;;
            4) ui_page "BACKUP & RESTORE  ›  LIST"; backup_list; pause ;;
            5) backup_download ;; 6) backup_schedule ;; 7) backup_manage ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

firewall_menu() {
    local c
    while true; do
        ui_page "FIREWALL"
        ui_opts "1:Status" "2:Rules (numbered)" "3:Open port" "4:Close port" "5:Allow IP" "6:Block IP" "7:Delete rule" "8:Enable / Disable" "9:Listening ports" "0:Back"
        ui_select c
        case "$c" in
            1) ui_page "FIREWALL  ›  STATUS"; ufw status verbose | sed 's/^/  /'; pause ;;
            2) ui_page "FIREWALL  ›  RULES"; ufw status numbered | sed 's/^/  /'; pause ;;
            3) fw_open ;; 4) fw_close ;; 5) fw_ip allow ;; 6) fw_ip deny ;;
            7) fw_delete ;; 8) fw_toggle ;; 9) sec_ports ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

logs_menu() {
    local c
    while true; do
        ui_page "LOGS"
        ui_opts "1:System logs" "2:SSH logs" "3:Authentication logs" "4:Service errors" "5:Search in logs" "6:Recent events" "7:Live logs" "8:Xray logs" "9:Nginx error log" "10:Installer log" "0:Back"
        ui_select c
        case "$c" in
            1) log_lines && { echo; journalctl --no-pager -n "$LINES_N" -o short 2>/dev/null | cut -c1-150 | sed 's/^/  /'; }; pause ;;
            2) log_lines && { echo; journalctl -u ssh -u sshd --no-pager -n "$LINES_N" -o short 2>/dev/null | cut -c1-150 | sed 's/^/  /'; }; pause ;;
            3) log_lines && { echo; auth_lines | tail -n "$LINES_N" | cut -c1-150 | sed 's/^/  /'; }; pause ;;
            4) ui_page "LOGS  ›  SERVICE ERRORS"; systemctl --failed --no-pager 2>/dev/null | sed 's/^/  /'
               echo; journalctl -p err --no-pager -n 25 -o short 2>/dev/null | cut -c1-150 | sed 's/^/  /'; pause ;;
            5) logs_search ;;
            6) log_lines && { echo; journalctl --no-pager -n "$LINES_N" -o short-precise 2>/dev/null | cut -c1-150 | sed 's/^/  /'; }; pause ;;
            7) logs_live ;;
            8) log_lines && { echo; journalctl -u xray --no-pager -n "$LINES_N" -o short 2>/dev/null | cut -c1-150 | sed 's/^/  /'; }; pause ;;
            9) log_lines && { echo; tail -n "$LINES_N" /var/log/nginx/error.log 2>/dev/null | cut -c1-150 | sed 's/^/  /'; }; pause ;;
            10) log_lines && { echo; tail -n "$LINES_N" "$LOG_FILE" 2>/dev/null | cut -c1-150 | sed 's/^/  /'; }; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

tools_menu() {
    local c
    while true; do
        ui_page "SERVER TOOLS"
        ui_opts "1:Restart services" "2:Update Ubuntu packages" "3:Check server health" "4:Check ports" "5:Check DNS" "6:Check SSL" "7:Clean temp files" "8:Manage system services" "9:Generate server report" "10:End-to-end self-test" "11:Auto-open on login" "0:Back"
        ui_select c
        case "$c" in
            1) tools_restart ;; 2) tools_update ;; 3) tools_health ;; 4) tools_ports ;;
            5) tools_dns ;; 6) tools_ssl ;; 7) tools_clean ;; 8) tools_services ;; 9) tools_report ;; 10) tools_selftest ;; 11) tools_autostart ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

brand_menu() {
    local c cur txt
    ui_page "SETTINGS  ›  POWERED-BY BANNER"
    cur="$(get_brand)"
    ui_top
    if [[ -n "$cur" ]]; then ui_row "${G}Showing (custom)${N} : ${W}${cur}${N}"
    else ui_row "${G}Showing (default)${N} : ${W}${OWNER_NAME}${N}"; fi
    ui_bot; echo
    info "Sent as an extra header during the SSH-over-WebSocket handshake - this is what"
    info "HTTP Injector / HTTP Custom print in their connection log before the SSH banner."
    info "It is plain local text: nothing is fetched from, or sent to, any outside server/bot."
    info "There is always a banner: with nothing custom set, it falls back to OWNER_NAME"
    info "(line 12 of the script). Change OWNER_NAME there for a banner that always shows,"
    info "even on a copy of this script someone else runs without touching this menu."
    echo
    ui_opts "1:Set / change (this server only)" "2:Reset to OWNER_NAME" "0:Back"
    ui_select c
    case "$c" in
        1) ui_in "Text to show (e.g. POWERED BY CHANNEL : t.me/yourchannel)" txt
           [[ -z "${txt//[[:space:]]/}" ]] && { warn "Empty - nothing changed."; pause; return; }
           mkdir -p "$APP_DIR"; printf '%s' "$txt" > "$BRAND_FILE"
           ok "Saved - applies to new connections right away (no restart needed)." ;;
        2) rm -f "$BRAND_FILE"; ok "Reset - will show OWNER_NAME (${OWNER_NAME})." ;;
        0) return ;;
        *) warn "Invalid option" ;;
    esac
    pause
}

eyad_menu() {
    local c
    while true; do
        ui_page "SETTINGS"
        ui_opts "1:SSH" "2:VMESS" "3:VLESS" "4:TROJAN" "5:SHADOWSOCKS" "6:DOMAIN & SSL" "7:SYSTEM MONITOR" "8:SECURITY" "9:BACKUP & RESTORE" "10:FIREWALL" "11:LOGS" "12:SERVER TOOLS" "13:SERVER MESSAGE" "14:POWERED-BY BANNER" "15:BACK TO MAIN MENU"
        info "0 also returns to the main menu."
        ui_select c
        case "$c" in
            1) ssh_menu ;;
            2) xray_menu vmess  "VMess" ;;
            3) xray_menu vless  "VLESS" ;;
            4) xray_menu trojan "Trojan" ;;
            5) xray_menu ss     "Shadowsocks" ;;
            6) domain_menu ;;
            7) monitor_menu ;;
            8) security_menu ;;
            9) backup_menu ;;
            10) firewall_menu ;;
            11) logs_menu ;;
            12) tools_menu ;;
            13) msg_menu ;;
            14) brand_menu ;;
            15|0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}



install_autostart() {
    mkdir -p "$APP_DIR"
    cat > /etc/profile.d/eyadtech.sh <<'PEOF'
# EYAD TECH - open the panel automatically after every interactive root login
# turn off:  menu --autostart off      turn on:  menu --autostart on
if [ -n "$PS1" ] && [ "$(id -u)" = "0" ] && [ -t 0 ] && [ -t 1 ] \
   && [ -x /usr/local/bin/menu ] && [ ! -f /etc/eyadtech/.no_autostart ] && [ -z "$EYAD_MENU_RUNNING" ]; then
    export EYAD_MENU_RUNNING=1
    /usr/local/bin/menu
fi
PEOF
    chmod 644 /etc/profile.d/eyadtech.sh
}

tools_autostart() {
    ui_page "SERVER TOOLS  ›  AUTO-OPEN ON LOGIN"
    if [[ -f "$APP_DIR/.no_autostart" ]]; then
        info "Auto-open is OFF (type 'menu' to open the panel)."
        if confirm "Turn it ON?"; then rm -f "$APP_DIR/.no_autostart"; install_autostart; ok "ON - the panel opens after every login."; fi
    else
        info "Auto-open is ON: the panel opens after every login (0 leaves to the shell)."
        if confirm "Turn it OFF?"; then touch "$APP_DIR/.no_autostart"; ok "OFF - type 'menu' to open the panel."; fi
    fi
    pause
}

read_multiline() {   # -> REPLY_TEXT   (ENTER on an empty line, or END, finishes)
    local line n=0
    REPLY_TEXT=""
    while true; do
        read -rp "$(printf '%b' "  ${C}✎${N} ")" line || break
        if [[ -z "$line" || "$line" == "END" ]]; then
            if (( n == 0 )); then warn "Write your message first, then press ENTER on an EMPTY line."; continue; fi
            break
        fi
        REPLY_TEXT+="$line"$'\n'; n=$((n+1))
        (( n == 1 )) && info "Add more lines, or press ENTER on an EMPTY line to finish."
    done
}

msg_create_new() {
    mkdir -p "$MSG_DIR"
    ui_page "SERVER MESSAGE  ›  CREATE NEW MESSAGE"
    info "Type or paste your message (Arabic, English, symbols, emoji)."
    read_multiline
    if [[ -z "${REPLY_TEXT//[[:space:]]/}" ]]; then warn "Empty message - nothing created."; pause; return; fi
    printf '%s' "$REPLY_TEXT" > "$MSG_DIR/draft.txt"
    msg_saved_color > "$MSG_DIR/draft_color"
    msg_review
}


tls_up() {   # certificate present AND HAProxy (or the Nginx fallback) really listening on 443
    has_tls && ss -Htlnp "( sport = :443 )" 2>/dev/null | grep -qE 'haproxy|nginx'
}

_haproxy_try() {
    rm -f "$APP_DIR/.direct_failed"; EYAD_DIRECT_INCLUDED=0; EYAD_DIRECT_SKIP=""
    _haproxy_try_once && return 0
    if [[ "$EYAD_DIRECT_INCLUDED" == 1 ]]; then      # the Direct SSL port must never take 443 / 8443 down with it
        echo "HAProxy refused the Direct SSL frontend: retrying without it" >>"${LOG_FILE:-/dev/null}"
        EYAD_DIRECT_SKIP=1 _haproxy_try_once && { touch "$APP_DIR/.direct_failed"; return 0; }
    fi
    return 1
}

_haproxy_try_once() {
    command -v haproxy >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y haproxy || return 1
    build_haproxy_pem || return 1
    install_cert_hook
    write_haproxy_cfg || return 1
    if ! haproxy -c -q -f "$HAP_CFG.new"; then rm -f "$HAP_CFG.new"; return 1; fi
    mv -f "$HAP_CFG.new" "$HAP_CFG"
    systemctl enable haproxy >/dev/null 2>&1
    systemctl restart haproxy || return 1
    sleep 1
    systemctl is-active --quiet haproxy && ss -Htln "( sport = :443 )" 2>/dev/null | grep -q .
}

haproxy_apply() {   # (re)build the TLS front end; never leaves 443 closed when a certificate exists
    local names; names="$(domains_all | tr '\n' ' ')"
    if ! has_tls; then rm -f "$APP_DIR/.tls_fallback"; systemctl disable --now haproxy >/dev/null 2>&1; return 0; fi
    if [[ -f "$APP_DIR/.tls_fallback" ]]; then       # free port 443 before HAProxy tries to bind it
        rm -f "$APP_DIR/.tls_fallback"; write_nginx_conf "${names:-_}" >/dev/null 2>&1
    fi
    _haproxy_try && return 0
    systemctl stop haproxy >/dev/null 2>&1           # HAProxy unusable: keep TLS + WebSocket alive via Nginx
    touch "$APP_DIR/.tls_fallback"
    write_nginx_conf "${names:-_}" >/dev/null 2>&1
    return 1
}

# ============================================================================
#  CLOUDFLARE API (optional) - creates the DNS records for you.
#  The token is kept in memory only (never written to disk or to the log).
# ============================================================================
CF_TOKEN=""; CF_ZONE=""; CF_ZONE_NAME=""; CF_SKIPPED=0

cf_api() {   # cf_api METHOD /path [json-body]
    local m="$1" path="$2" body="${3:-}"
    local -a args=(-sS --max-time 25 -X "$m" -K - -H "Content-Type: application/json")
    [[ -n "$body" ]] && args+=(--data "$body")
    printf 'header = "Authorization: Bearer %s"\n' "$CF_TOKEN" | curl "${args[@]}" "https://api.cloudflare.com/client/v4$path"
}
cf_ok() { grep -q '"success":true' <<<"$1"; }
cf_first_id() { grep -oE '"id":"[a-f0-9]{32}"' <<<"$1" | head -1 | cut -d'"' -f4; }

cf_find_zone() {   # cf_find_zone <name>  -> CF_ZONE ; rc 0 found, 1 not found, 2 token rejected
    local d="$1" r id
    CF_ZONE=""; CF_ZONE_NAME=""
    while [[ "$d" == *.* ]]; do
        r="$(cf_api GET "/zones?name=$d&status=active")"
        cf_ok "$r" || return 2
        id="$(cf_first_id "$r")"
        if [[ -n "$id" ]]; then CF_ZONE="$id"; CF_ZONE_NAME="$d"; return 0; fi
        d="${d#*.}"
    done
    return 1
}

cf_upsert() {   # cf_upsert <A|NS> <name> <content>   (DNS only, never proxied)
    local type="$1" name="$2" content="$3" r id body
    body="$(printf '{"type":"%s","name":"%s","content":"%s","ttl":120,"proxied":false}' "$type" "$name" "$content")"
    r="$(cf_api GET "/zones/$CF_ZONE/dns_records?type=$type&name=$name")"
    cf_ok "$r" || { echo "Cloudflare: ${r:0:200}"; return 1; }
    id="$(cf_first_id "$r")"
    if [[ -n "$id" ]]; then r="$(cf_api PUT "/zones/$CF_ZONE/dns_records/$id" "$body")"
    else r="$(cf_api POST "/zones/$CF_ZONE/dns_records" "$body")"; fi
    cf_ok "$r" || { echo "Cloudflare: ${r:0:300}"; return 1; }
}

cf_setup_slowdns() {   # cf_setup_slowdns <tunnel-domain> <ns-host>
    local ip; ip="$(get_ip)"
    cf_upsert A  "$2" "$ip" || return 1
    cf_upsert NS "$1" "$2"  || return 1
}

cf_ask_token() {   # cf_ask_token <name>  -> 0 when connected (CF_ZONE set), 1 when skipped / failed
    local t rc
    [[ -n "$CF_TOKEN" && -n "$CF_ZONE" ]] && return 0
    (( CF_SKIPPED )) && return 1
    echo
    ui_top
    ui_row "${W}Optional: automatic DNS with Cloudflare${N}"
    ui_row "${D}Paste an API token (Zone > DNS > Edit) or press ENTER to skip.${N}"
    ui_row "${D}Create it: dash.cloudflare.com > Profile > API Tokens > Edit zone DNS${N}"
    ui_bot
    read -rsp "$(printf '%b' "  ${C}›${N} Cloudflare token ${Y}:${N} ")" t; echo
    t="${t//[[:space:]]/}"
    if [[ -z "$t" ]]; then CF_SKIPPED=1; return 1; fi
    CF_TOKEN="$t"
    cf_find_zone "$1"; rc=$?
    if (( rc == 0 )); then ok "Cloudflare connected  (zone: ${CF_ZONE_NAME})"; return 0; fi
    CF_TOKEN=""; CF_ZONE=""; CF_SKIPPED=1
    if (( rc == 2 )); then err "Cloudflare rejected the token (needs Zone Read + DNS Edit)."
    else err "Zone for $1 was not found in this Cloudflare account."; fi
    info "Continuing with the manual DNS method."
    return 1
}

cf_main_record() {   # cf_main_record <domain> : A record -> this server, then wait until it resolves
    local out i
    out="$(cf_upsert A "$1" "$(get_ip)")" || { warn "Could not create the A record: $out"; return 1; }
    ok "A record created:  $1 → $(get_ip)"
    for i in 1 2 3 4 5 6; do check_domain_dns "$1" >/dev/null 2>&1 && return 0; sleep 5; done
    return 0
}

# ============================================================================
#  UDP CUSTOM  -  client format  DOMAIN:1-65535@user:pass
#  Third-party closed-source binary (the same one every UDP-Custom script uses).
#  Users are the normal SSH accounts of this panel (the tunnel carries SSH).
#  The service is named "udp-custom" so udp_available() / ssh_formats() see it.
# ============================================================================
UDPC_DIR="$APP_DIR/udp-custom"
UDPC_BIN="$UDPC_DIR/udp-custom"
UDPC_CONF="$UDPC_DIR/config.json"
UDPC_UNIT="/etc/systemd/system/udp-custom.service"
UDPC_EXCL_FILE="$APP_DIR/udpc_exclude"      # extra excluded UDP ports (comma list)
UDPC_URL_FILE="$APP_DIR/udpc_url"           # optional custom download URL
UDPC_DEFAULT_PORT=36712
UDPC_URLS=(
    "https://github.com/noobconner21/UDP-Custom-Script/raw/main/udp-custom-linux-amd64"
    "https://github.com/Rerechan02/UDP/raw/main/bin/udp-custom-linux-amd64"
)

elf_ok() { [[ "$(head -c4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" == "7f454c46" ]]; }

udpc_installed() { [[ -x "$UDPC_BIN" && -f "$UDPC_UNIT" ]]; }
udpc_running()   { systemctl is-active --quiet udp-custom 2>/dev/null; }
udpc_port()      { grep -oE '"listen"[[:space:]]*:[[:space:]]*"[^"]*"' "$UDPC_CONF" 2>/dev/null | grep -oE '[0-9]+' | tail -1; }
udpc_write_conf() {   # udpc_write_conf <port>
    cat > "$UDPC_CONF" <<UEOF
{
  "listen": ":$1",
  "stream_buffer": 33554432,
  "receive_buffer": 83886080,
  "auth": {
    "mode": "passwords"
  }
}
UEOF
    chmod 644 "$UDPC_CONF"
}

udpc_exclude_list() {   # 53 and 5300 are always excluded (SlowDNS) + the extra ports, unique and sorted
    { echo 53; echo 5300; ovpn_port udp; ovpn_port xor-udp; cat "$UDPC_EXCL_FILE" 2>/dev/null | tr ',' '\n' | tr -d ' '; } \
        | awk '/^[0-9]+$/ && $1>=1 && $1<=65535 && !s[$1]++' | sort -n | paste -sd, -
}

udpc_write_unit() {
    local ex; ex="$(udpc_exclude_list)"
    cat > "$UDPC_UNIT" <<UEOF
[Unit]
Description=EYAD TECH UDP Custom
After=network.target

[Service]
User=root
Type=simple
ExecStart=$UDPC_BIN server -exclude $ex
WorkingDirectory=$UDPC_DIR/
Restart=always
RestartSec=2s
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
UEOF
    systemctl daemon-reload
}

udpc_firewall() {   # udpc_firewall open|close   (the client hops over the whole UDP range)
    command -v ufw >/dev/null 2>&1 || return 0
    ufw status 2>/dev/null | grep -q '^Status: active' || return 0
    if [[ "$1" == open ]]; then ufw allow 1:65535/udp >/dev/null 2>&1
    else ufw --force delete allow 1:65535/udp >/dev/null 2>&1; fi
    return 0
}

udpc_download() {   # tries: custom URL -> $UDPC_URL -> built-in mirrors; keeps only a real ELF binary
    local tmp="$UDPC_DIR/.dl.tmp" u size; local -a list=()
    mkdir -p "$UDPC_DIR"
    [[ -s "$UDPC_URL_FILE" ]] && list+=("$(head -1 "$UDPC_URL_FILE")")
    [[ -n "${UDPC_URL:-}" ]] && list+=("$UDPC_URL")
    list+=("${UDPC_URLS[@]}")
    for u in "${list[@]}"; do
        rm -f "$tmp"
        curl -fsSL --max-time 120 -o "$tmp" "$u" || continue
        size="$(stat -c %s "$tmp" 2>/dev/null || echo 0)"
        if (( size > 200000 )) && elf_ok "$tmp"; then
            chmod +x "$tmp"; mv -f "$tmp" "$UDPC_BIN"; echo "$u" > "$UDPC_DIR/.source"; return 0
        fi
    done
    rm -f "$tmp"; return 1
}

udpc_configure() {   # udpc_configure <port>
    mkdir -p "$UDPC_DIR"
    udpc_write_conf "$1" || return 1
    udpc_write_unit || return 1
    udpc_firewall open
}

udpc_start() {
    systemctl enable udp-custom >/dev/null 2>&1
    systemctl restart udp-custom || return 1
    sleep 3
    ovpn_nat_refresh
    [[ "$(systemctl show -p SubState --value udp-custom 2>/dev/null)" == "running" ]]
}

udpc_install() {   # udpc_install <port>
    local port="${1:-$UDPC_DEFAULT_PORT}"
    case "$(uname -m)" in x86_64|amd64) ;; *) err "The UDP Custom binary exists only for x86_64 (this server: $(uname -m))."; return 1 ;; esac
    mkdir -p "$UDPC_DIR"; : >> "$LOG_FILE"
    run_step "Downloading UDP Custom binary"   udpc_download   || { err "Download failed. Set a working URL with option 6, then retry."; return 1; }
    run_step "Writing config, service, firewall" udpc_configure "$port" || return 1
    run_step "Starting service"                 udpc_start      || { err "Service did not stay running:"; journalctl -u udp-custom --no-pager -n 8 2>/dev/null | sed 's/^/    /'; return 1; }
    return 0
}

udpc_auto_install() {   # used by the main installer: default port, no questions
    case "$(uname -m)" in x86_64|amd64) ;; *) echo "UDP Custom binary exists only for x86_64"; return 1 ;; esac
    ss -Hulnp "( sport = :${UDPC_DEFAULT_PORT} )" 2>/dev/null | grep -q . && { echo "UDP port ${UDPC_DEFAULT_PORT} is busy"; return 1; }
    udpc_download && udpc_configure "$UDPC_DEFAULT_PORT" && udpc_start
}

udpc_uninstall() {
    systemctl disable --now udp-custom >/dev/null 2>&1
    rm -f "$UDPC_UNIT"; rm -rf "$UDPC_DIR"; rm -f "$UDPC_EXCL_FILE" "$UDPC_URL_FILE"
    systemctl daemon-reload
    udpc_firewall close
}

udpc_do_install() {
    local port
    ui_page "UDP CUSTOM  ›  INSTALL"
    case "$(uname -m)" in x86_64|amd64) ;; *) err "The UDP Custom binary exists only for x86_64 (this server: $(uname -m))."; pause; return ;; esac
    if udp_available && ! udpc_installed; then
        warn "A UDP Custom service ($UDP_SVC) already exists and is not managed by this panel."
        confirm "Replace it with the panel-managed one?" || { pause; return; }
        [[ "$UDP_SVC" == "udp-custom" ]] || systemctl disable --now "$UDP_SVC" >/dev/null 2>&1
    fi
    udpc_installed && systemctl stop udp-custom >/dev/null 2>&1
    info "This is only the server's own UDP port. The client chooses the 1-65535 range by itself."
    ui_in "Server UDP port [${UDPC_DEFAULT_PORT}] (press ENTER)" port
    if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then
        [[ -n "$port" ]] && warn "\"$port\" is not a single port - using ${UDPC_DEFAULT_PORT}."
        port="${UDPC_DEFAULT_PORT}"
    fi
    if ss -Hulnp "( sport = :$port )" 2>/dev/null | grep -q .; then
        err "UDP port $port is already in use by another program."; pause; return
    fi
    echo
    if udpc_install "$port"; then
        echo; ok "UDP Custom is running on port ${port}/udp."
        info "Client (HTTP Custom): ${W}$(get_host):1-65535@user:pass${N}  - users are your SSH accounts."
    fi
    pause
}

udpc_do_port() {
    local port
    udpc_installed || { err "UDP Custom is not installed."; pause; return; }
    ask_num "New listen port (UDP)" "$(udpc_port)" 1 65535 || { pause; return; }; port="$NUM"
    if [[ "$port" != "$(udpc_port)" ]] && ss -Hulnp "( sport = :$port )" 2>/dev/null | grep -q .; then
        err "UDP port $port is already in use."; pause; return
    fi
    udpc_write_conf "$port"
    if udpc_start; then ok "Port changed to $port."; else err "Service failed to restart."; fi
    pause
}

udpc_do_exclude() {
    local cur v p bad=0 clean=""
    udpc_installed || { err "UDP Custom is not installed."; pause; return; }
    cur="$(cat "$UDPC_EXCL_FILE" 2>/dev/null)"
    info "Always excluded: 53 and 5300 (SlowDNS). Add other UDP ports used by OpenVPN/WireGuard/etc."
    info "Current extra ports: ${W}${cur:-none}${N}"
    ui_in "Extra ports, comma separated (empty = none)" v
    for p in ${v//,/ }; do
        valid_port "$p" || { bad=1; break; }
        clean+="${clean:+,}$p"
    done
    (( bad )) && { err "Invalid port list."; pause; return; }
    printf '%s' "$clean" > "$UDPC_EXCL_FILE"
    udpc_write_unit
    if udpc_start; then ok "Excluded ports: $(udpc_exclude_list)"; else err "Service failed to restart."; fi
    pause
}

udpc_do_url() {
    local u tmp size
    ui_page "UDP CUSTOM  ›  DOWNLOAD URL"
    info "Current: ${W}$(head -1 "$UDPC_URL_FILE" 2>/dev/null || echo 'built-in mirrors')${N}"
    info "Paste a direct link to a linux-amd64 udp-custom binary (empty = use the built-in mirrors)."
    ui_in "URL" u
    if [[ -z "$u" ]]; then rm -f "$UDPC_URL_FILE"; ok "Using the built-in mirrors."; pause; return; fi
    [[ "$u" =~ ^https?://[^[:space:]]+$ ]] || { err "Invalid URL."; pause; return; }
    mkdir -p "$UDPC_DIR"; tmp="$UDPC_DIR/.test.tmp"
    if curl -fsSL --max-time 120 -o "$tmp" "$u" && elf_ok "$tmp" && size="$(stat -c %s "$tmp")" && (( size > 200000 )); then
        printf '%s' "$u" > "$UDPC_URL_FILE"; ok "URL saved (valid Linux binary)."
    else
        err "That link is not a valid Linux binary. Nothing changed."
    fi
    rm -f "$tmp"; pause
}

udpc_menu() {
    local c
    while true; do
        ui_page "UDP CUSTOM"
        ui_top
        if udpc_installed; then
            if udpc_running; then ui_row "${G}● RUNNING${N}   port ${W}$(udpc_port)/udp${N}"
            else ui_row "${R}● STOPPED${N}   (installed)"; fi
            ui_row "${D}Excluded${N} ${W}$(udpc_exclude_list)${N}"
            ui_row "${D}Client  ${N} ${G}$(get_host):1-65535@user:pass${N}"
        elif udp_available; then
            ui_row "${Y}● External service${N}  ${W}${UDP_SVC}${N} is running (not managed here)"
        else
            ui_row "${D}○ Not installed${N}"
        fi
        ui_bot; echo
        info "Users = your SSH accounts (SSH Manager). Port range 1-65535 is chosen by the client."
        echo
        ui_opts "1:Install / Reinstall" "2:Restart" "3:Stop" "4:Change port" "5:Excluded ports" "6:Download URL" "7:Logs" "8:Uninstall" "0:Back"
        ui_select c
        case "$c" in
            1) udpc_do_install ;;
            2) if udpc_installed; then if udpc_start; then ok "Restarted."; else err "Failed to start."; fi; else err "Not installed."; fi; pause ;;
            3) if udpc_installed; then systemctl stop udp-custom && ok "Stopped."; else err "Not installed."; fi; pause ;;
            4) udpc_do_port ;;
            5) udpc_do_exclude ;;
            6) udpc_do_url ;;
            7) ui_page "UDP CUSTOM  ›  LOGS"; journalctl -u udp-custom --no-pager -n 40 -o short 2>/dev/null | cut -c1-150 | sed 's/^/  /'; pause ;;
            8) if confirm "Remove UDP Custom completely?"; then udpc_uninstall; ok "Removed."; fi; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# ============================================================================
#  SLOWDNS  (dnstt: DNS tunnel -> local SSH)   client needs: NS domain + public key
#  DNS:  A   <ns-host>  -> server IP      NS  <tunnel-domain> -> <ns-host>
#  UDP 53 is redirected to 127.0.0.1:5300 where dnstt-server listens as "nobody".
# ============================================================================
SDNS_DIR="/etc/eyadtech-slowdns"
SDNS_BIN="$SDNS_DIR/dnstt-server"
SDNS_KEY="$SDNS_DIR/server.key"
SDNS_PUB="$SDNS_DIR/server.pub"
SDNS_NS_FILE="$SDNS_DIR/ns_domain"
SDNS_HOST_FILE="$SDNS_DIR/ns_host"
SDNS_BINURL_FILE="$SDNS_DIR/bin_url"
SDNS_UNIT="/etc/systemd/system/eyad-slowdns.service"
SDNS_NAT_UNIT="/etc/systemd/system/eyad-slowdns-nat.service"
SDNS_NAT_SCRIPT="/usr/local/bin/eyad-slowdns-nat"
SDNS_PORT=5300
SDNS_GO_VERSION="1.22.5"
SDNS_REPOS=("https://www.bamsoftware.com/git/dnstt.git" "https://github.com/tladesignz/dnstt")

sdns_installed() { [[ -x "$SDNS_BIN" && -f "$SDNS_UNIT" && -s "$SDNS_PUB" ]]; }
sdns_running()   { systemctl is-active --quiet eyad-slowdns 2>/dev/null; }
sdns_available() { sdns_installed && sdns_running; }
sdns_ns()        { cat "$SDNS_NS_FILE" 2>/dev/null | tr -d '[:space:]'; }
sdns_nshost()    { cat "$SDNS_HOST_FILE" 2>/dev/null | tr -d '[:space:]'; }
sdns_pub()       { cat "$SDNS_PUB" 2>/dev/null | tr -d '[:space:]'; }
ssh_port_now()   { local p; p="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config 2>/dev/null)"; echo "${p:-22}"; }

sdns_bin_works() {   # sdns_bin_works <binary> : makes a throw-away key and checks the server really starts and keeps running
    local b="$1" d rc
    [[ -x "$b" ]] || return 1
    d="$(mktemp -d)"
    "$b" -gen-key -privkey-file "$d/k" -pubkey-file "$d/p" >/dev/null 2>&1 \
        || "$b" -gen-keypair -privkey-file "$d/k" -pubkey-file "$d/p" >/dev/null 2>&1
    [[ -s "$d/k" ]] || { rm -rf "$d"; return 1; }
    timeout 2 "$b" -udp 127.0.0.1:55300 -privkey-file "$d/k" test.example.com 127.0.0.1:22 >/dev/null 2>&1; rc=$?
    rm -rf "$d"
    (( rc == 124 ))     # 124 = still running when the timeout killed it = good
}

sdns_get_binary() {
    local goarch gobin tmp repo built=1 url
    case "$(uname -m)" in x86_64|amd64) goarch=amd64 ;; aarch64|arm64) goarch=arm64 ;; *) echo "unsupported CPU: $(uname -m)"; return 1 ;; esac
    mkdir -p "$SDNS_DIR"
    if [[ -s "$SDNS_BINURL_FILE" ]]; then       # 1) a prebuilt binary supplied by the owner
        url="$(head -1 "$SDNS_BINURL_FILE")"
        if curl -fsSL --max-time 180 -o "$SDNS_BIN.tmp" "$url" && elf_ok "$SDNS_BIN.tmp" && chmod +x "$SDNS_BIN.tmp" && sdns_bin_works "$SDNS_BIN.tmp"; then
            mv -f "$SDNS_BIN.tmp" "$SDNS_BIN"; return 0
        fi
        rm -f "$SDNS_BIN.tmp"
    fi
    export DEBIAN_FRONTEND=noninteractive       # 2) build the official dnstt-server with a private Go toolchain
    apt-get install -y git ca-certificates curl tar || return 1
    gobin=/usr/local/eyad-go/go/bin/go
    if [[ ! -x "$gobin" ]]; then
        mkdir -p /usr/local/eyad-go
        curl -fsSL --max-time 600 "https://go.dev/dl/go${SDNS_GO_VERSION}.linux-${goarch}.tar.gz" | tar -xz -C /usr/local/eyad-go
    fi
    if [[ ! -x "$gobin" ]]; then                # fallback: distro Go
        apt-get install -y golang-go || return 1
        gobin="$(command -v go)" || return 1
    fi
    tmp="$(mktemp -d)"
    for repo in "${SDNS_REPOS[@]}"; do
        rm -rf "$tmp/src"
        GIT_TERMINAL_PROMPT=0 timeout 240 git clone "$repo" "$tmp/src" || continue
        if ( cd "$tmp/src/dnstt-server" && HOME="${HOME:-/root}" GOPATH="$tmp/gopath" GOCACHE="$tmp/gocache" GOFLAGS=-mod=mod GOPROXY="https://proxy.golang.org,direct" "$gobin" build -o "$SDNS_BIN.tmp" . ) \
           && chmod +x "$SDNS_BIN.tmp" && sdns_bin_works "$SDNS_BIN.tmp"; then built=0; break; fi
        echo "built binary from $repo does not start correctly - trying the next source"
    done
    rm -rf "$tmp"
    (( built == 0 )) || return 1
    chmod +x "$SDNS_BIN.tmp"; mv -f "$SDNS_BIN.tmp" "$SDNS_BIN"
}

sdns_gen_keys() {
    local flag
    for flag in -gen-key -gen-keypair; do      # official dnstt uses -gen-key; some forks use -gen-keypair
        rm -f "$SDNS_KEY" "$SDNS_PUB"
        "$SDNS_BIN" "$flag" -privkey-file "$SDNS_KEY" -pubkey-file "$SDNS_PUB" && [[ -s "$SDNS_KEY" && -s "$SDNS_PUB" ]] && break
    done
    [[ -s "$SDNS_KEY" && -s "$SDNS_PUB" ]] || return 1
    chown nobody:nogroup "$SDNS_KEY" "$SDNS_PUB"; chmod 600 "$SDNS_KEY"; chmod 644 "$SDNS_PUB"
}

sdns_write_units() {   # sdns_write_units <ns-domain>
    local ns="$1" sp; sp="$(ssh_port_now)"
    cat > "$SDNS_UNIT" <<UEOF
[Unit]
Description=EYAD TECH SlowDNS (dnstt)
After=network.target eyad-slowdns-nat.service

[Service]
User=nobody
Group=nogroup
ExecStart=$SDNS_BIN -udp :$SDNS_PORT -privkey-file $SDNS_KEY $ns 127.0.0.1:$sp
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
UEOF
    cat > "$SDNS_NAT_SCRIPT" <<'UEOF'
#!/bin/bash
# EYAD TECH - redirect external UDP/53 to the SlowDNS server (port 5300)
for ipt in iptables ip6tables; do
    command -v "$ipt" >/dev/null 2>&1 || continue
    "$ipt" -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null \
        || "$ipt" -t nat -I PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null
    "$ipt" -C INPUT -p udp --dport 5300 -j ACCEPT 2>/dev/null \
        || "$ipt" -I INPUT -p udp --dport 5300 -j ACCEPT 2>/dev/null
done
exit 0
UEOF
    chmod +x "$SDNS_NAT_SCRIPT"
    cat > "$SDNS_NAT_UNIT" <<UEOF
[Unit]
Description=EYAD TECH SlowDNS NAT (53 -> $SDNS_PORT)
After=network-online.target
Wants=network-online.target
Before=eyad-slowdns.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$SDNS_NAT_SCRIPT

[Install]
WantedBy=multi-user.target
UEOF
    systemctl daemon-reload
}

sdns_firewall() {   # open|close
    command -v ufw >/dev/null 2>&1 || return 0
    ufw status 2>/dev/null | grep -q '^Status: active' || return 0
    if [[ "$1" == open ]]; then ufw allow 53/udp >/dev/null 2>&1; ufw allow "${SDNS_PORT}/udp" >/dev/null 2>&1
    else ufw --force delete allow 53/udp >/dev/null 2>&1; ufw --force delete allow "${SDNS_PORT}/udp" >/dev/null 2>&1; fi
    return 0
}

sdns_start() {
    systemctl enable eyad-slowdns-nat eyad-slowdns >/dev/null 2>&1
    systemctl restart eyad-slowdns-nat || return 1
    systemctl restart eyad-slowdns || return 1
    ovpn_nat_refresh
    sleep 2
    if [[ "$(systemctl show -p SubState --value eyad-slowdns 2>/dev/null)" == "running" ]]; then return 0; fi
    journalctl -u eyad-slowdns --no-pager -n 6 -o cat >>"$LOG_FILE" 2>&1
    return 1
}

sdns_dns_check() {   # sdns_dns_check <tunnel-domain> <ns-host>   (warnings only - DNS can take time)
    local t="$1" h="$2" ip a parent pns ref good=0
    ip="$(get_ip)"
    a="$(dig +short A "$h" 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -1)"
    if [[ "$a" == "$ip" ]]; then ok "A    $h → $ip"; else warn "A record of $h is '${a:-missing}' (must be $ip)"; good=1; fi
    parent="${t#*.}"; pns=""     # nearest parent that really is a DNS zone (vpn2.example.com is only a host, example.com is the zone)
    while [[ "$parent" == *.* ]]; do
        pns="$(dig +short NS "$parent" 2>/dev/null | head -1)"
        [[ -n "$pns" ]] && break
        parent="${parent#*.}"
    done
    ref=""
    [[ -n "$pns" ]] && ref="$(dig +norecurse +noall +authority NS "$t" @"$pns" 2>/dev/null | awk '$4=="NS"{print $5}' | head -1 | sed 's/\.$//')"
    if [[ "${ref,,}" == "${h,,}" && -n "$ref" ]]; then ok "NS   $t → $h"; else warn "NS record of $t is '${ref:-missing}' (must point to $h)"; good=1; fi
    return $good
}

sdns_records_box() {   # sdns_records_box <tunnel-domain> <ns-host>
    ui_top
    ui_row "${W}Create these 2 DNS records at your DNS provider${N}"
    ui_row "${D}(Cloudflare: set both to \"DNS only\", never proxied)${N}"
    ui_sep
    ui_row "${Y}A  ${N}  ${W}$2${N}   →  ${G}$(get_ip)${N}"
    ui_row "${Y}NS ${N}  ${W}$1${N}   →  ${G}$2${N}"
    ui_bot
}

sdns_show_info() {
    ui_top
    ui_row "${W}SlowDNS client settings${N}"
    ui_sep
    ui_row "${Y}NS DOMAIN ${N} ${G}$(sdns_ns)${N}"
    ui_row "${Y}PUBLIC KEY${N} ${G}$(sdns_pub)${N}"
    ui_row "${Y}DNS       ${N} ${W}8.8.8.8 / 1.1.1.1${N}  ${D}(or the operator's DNS)${N}"
    ui_row "${Y}LOGIN     ${N} ${W}any SSH account of this panel${N}"
    ui_bot
}

sdns_auto_install() {   # sdns_auto_install <main-domain>  -> tunnel t.<domain>, name-server tns.<domain>
    local ns="t.$1" host="tns.$1"
    valid_domain "$ns" && valid_domain "$host" || return 1
    mkdir -p "$SDNS_DIR"; chmod 755 "$SDNS_DIR"
    sdns_bin_works "$SDNS_BIN" || { rm -f "$SDNS_BIN"; sdns_get_binary || return 1; }
    [[ -s "$SDNS_KEY" && -s "$SDNS_PUB" ]] || sdns_gen_keys || return 1
    printf '%s' "$ns" > "$SDNS_NS_FILE"; printf '%s' "$host" > "$SDNS_HOST_FILE"
    sdns_write_units "$ns" || return 1
    sdns_firewall open
    sdns_start
}

sdns_do_install() {
    local ns host root def
    ui_page "SLOWDNS  ›  SETUP"
    ui_top
    ui_row "SlowDNS needs a domain you control and two DNS records."
    ui_row "${D}Example: tunnel domain ${W}t.example.com${D}, name-server host ${W}tns.example.com${N}"
    ui_bot; echo
    if sdns_installed; then
        warn "SlowDNS is already installed (NS: $(sdns_ns))."
        confirm "Reinstall / change the domain? (the public key is kept)" || { pause; return; }
    fi
    local dd def_ns; dd="$(get_domain)"; def_ns=""; [[ -n "$dd" ]] && def_ns="t.${dd}"
    ui_top
    ui_row "${R}Do NOT use your main domain${N} ${D}(${dd:-vpn.example.com})${N} - the tunnel needs its own sub-domain."
    ui_bot
    ui_in "Tunnel domain${def_ns:+ [$def_ns]}" ns
    ns="$(clean_domain "${ns:-$def_ns}")"
    valid_domain "$ns" || { err "Invalid domain."; pause; return; }
    if [[ -n "$dd" && ( "$ns" == "$dd" || "$dd" == *".$ns" ) ]]; then
        err "The tunnel domain must be a NEW sub-domain, e.g. ${W}t.${dd}${N}"
        info "Using $ns would send ALL its traffic to the DNS tunnel and break your VPN domain."
        pause; return
    fi
    root="${ns#*.}"; def="tns.${root}"
    ui_in "Name-server host [$def]" host
    host="${host:-$def}"; host="${host,,}"; host="${host// /}"
    valid_domain "$host" || { err "Invalid host name."; pause; return; }
    if [[ "$host" == *".$ns" || "$host" == "$ns" ]]; then
        err "The name-server host must NOT be inside the tunnel domain."; pause; return
    fi
    echo
    if cf_ask_token "$ns" && run_step "Creating DNS records in Cloudflare" cf_setup_slowdns "$ns" "$host"; then
        :
    else
        sdns_records_box "$ns" "$host"; echo
        confirm "Continue with the installation?" || { pause; return; }
    fi
    echo
    if ss -Hulnp "( sport = :53 )" 2>/dev/null | grep -vE '127\.0\.0\.(53|54)' | grep -q .; then
        warn "Another program listens on public UDP 53 - it will lose external queries (the redirect takes priority)."
    fi
    : >> "$LOG_FILE"; mkdir -p "$SDNS_DIR"; chmod 755 "$SDNS_DIR"
    if ! sdns_bin_works "$SDNS_BIN"; then
        rm -f "$SDNS_BIN"
        info "Building dnstt-server (Go toolchain + source) - 1 to 3 minutes."
        run_step "Getting dnstt-server" sdns_get_binary || { err "Could not get dnstt-server. See $LOG_FILE"; pause; return; }
    fi
    if [[ ! -s "$SDNS_KEY" || ! -s "$SDNS_PUB" ]]; then
        run_step "Generating key pair" sdns_gen_keys || { err "Key generation failed:"; tail -n 5 "$LOG_FILE" | cut -c1-110 | sed 's/^/      /'; pause; return; }
    fi
    printf '%s' "$ns" > "$SDNS_NS_FILE"; printf '%s' "$host" > "$SDNS_HOST_FILE"
    run_step "Writing services (dnstt + 53→${SDNS_PORT} NAT)" sdns_write_units "$ns" || { pause; return; }
    run_step "Opening firewall (UDP 53 / ${SDNS_PORT})" sdns_firewall open || true
    run_step "Starting SlowDNS" sdns_start || { err "Service failed:"; journalctl -u eyad-slowdns --no-pager -n 8 2>/dev/null | sed 's/^/    /'; pause; return; }
    echo; ok "SlowDNS is running."; echo
    sdns_show_info; echo
    sdns_dns_check "$ns" "$host" || info "DNS changes can take a few minutes - re-check with option 5."
    pause
}

sdns_do_uninstall() {
    local ipt
    systemctl disable --now eyad-slowdns eyad-slowdns-nat >/dev/null 2>&1
    for ipt in iptables ip6tables; do
        command -v "$ipt" >/dev/null 2>&1 || continue
        while "$ipt" -t nat -D PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null; do :; done
        while "$ipt" -D INPUT -p udp --dport 5300 -j ACCEPT 2>/dev/null; do :; done
    done
    rm -f "$SDNS_UNIT" "$SDNS_NAT_UNIT" "$SDNS_NAT_SCRIPT"; rm -rf "$SDNS_DIR"
    systemctl daemon-reload; sdns_firewall close
}

sdns_menu() {
    local c u
    while true; do
        ui_page "SLOWDNS"
        ui_top
        if sdns_installed; then
            if sdns_running; then ui_row "${G}● RUNNING${N}   ${W}$(sdns_ns)${N}  →  SSH :$(ssh_port_now)"
            else ui_row "${R}● STOPPED${N}   (installed)"; fi
            ui_row "${D}NS host   ${N} ${W}$(sdns_nshost)${N}"
            ui_row "${D}Public key${N} ${G}$(sdns_pub)${N}"
        else
            ui_row "${D}○ Not installed${N}"
        fi
        ui_bot; echo
        info "Engine: dnstt (DNS tunnel). Users = your SSH accounts. Needs UDP 53 free on this server."
        echo
        ui_opts "1:Install / Change domain" "2:Show client info" "3:Restart" "4:Stop" "5:Check DNS records" "6:Prebuilt binary URL" "7:Logs" "8:Uninstall" "0:Back"
        ui_select c
        case "$c" in
            1) sdns_do_install ;;
            2) if sdns_installed; then echo; sdns_show_info; else err "Not installed."; fi; pause ;;
            3) if sdns_installed; then if sdns_start; then ok "Restarted."; else err "Failed to start."; fi; else err "Not installed."; fi; pause ;;
            4) if sdns_installed; then systemctl stop eyad-slowdns && ok "Stopped."; else err "Not installed."; fi; pause ;;
            5) if sdns_installed; then echo; sdns_records_box "$(sdns_ns)" "$(sdns_nshost)"; echo; sdns_dns_check "$(sdns_ns)" "$(sdns_nshost)"; else err "Not installed."; fi; pause ;;
            6) ui_page "SLOWDNS  ›  PREBUILT BINARY"
               info "Optional: direct link to a linux dnstt-server binary (used instead of building from source)."
               ui_in "URL (empty = build from source)" u
               mkdir -p "$SDNS_DIR"
               if [[ -z "$u" ]]; then rm -f "$SDNS_BINURL_FILE"; ok "Will build from source."
               elif [[ "$u" =~ ^https?://[^[:space:]]+$ ]]; then printf '%s' "$u" > "$SDNS_BINURL_FILE"; ok "Saved (used on the next install)."
               else err "Invalid URL."; fi
               pause ;;
            7) ui_page "SLOWDNS  ›  LOGS"; journalctl -u eyad-slowdns --no-pager -n 40 -o short 2>/dev/null | cut -c1-150 | sed 's/^/  /'; pause ;;
            8) if confirm "Remove SlowDNS completely (keys included)?"; then sdns_do_uninstall; ok "Removed."; fi; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}


# ============================================================================
#  OPENVPN  (optional, UDP + TCP) - login = the panel's SSH accounts (PAM)
#  Keys live in $APP_DIR/openvpn so the existing backup/restore includes them.
# ============================================================================
OVPN_PKI="$APP_DIR/openvpn"
OVPN_DIR="/etc/openvpn/server"
OVPN_PAM="/etc/pam.d/eyad-openvpn"
OVPN_NAT_SCRIPT="/usr/local/bin/eyad-openvpn-nat"
OVPN_NAT_UNIT="/etc/systemd/system/eyad-openvpn-nat.service"
OVPN_SYSCTL="/etc/sysctl.d/99-eyad-openvpn.conf"
OVPN_NET_UDP="10.8.0.0"
OVPN_NET_TCP="10.9.0.0"

ovpn_installed() { [[ -f "$OVPN_DIR/eyad-udp.conf" && -f "$OVPN_DIR/eyad-tcp.conf" ]]; }
ovpn_port()      { awk '$1=="port"{print $2; exit}' "$OVPN_DIR/eyad-$1.conf" 2>/dev/null; }   # udp|tcp
ovpn_running()   { systemctl is-active --quiet "openvpn-server@eyad-$1" 2>/dev/null; }

# SlowDNS / UDP Custom add NAT rules of their own: keep the VPN exception on top
ovpn_nat_refresh() { ovpn_installed && systemctl restart eyad-openvpn-nat >/dev/null 2>&1; return 0; }

ovpn_make_keys() {   # idempotent: existing keys are kept, so old client files stay valid
    mkdir -p "$OVPN_PKI" && chmod 700 "$OVPN_PKI" || return 1
    [[ -s "$OVPN_PKI/ca.crt" && -s "$OVPN_PKI/server.crt" && -s "$OVPN_PKI/server.key" && -s "$OVPN_PKI/tc.key" ]] && return 0
    (
        umask 077
        cd "$OVPN_PKI" || exit 1
        openssl ecparam -genkey -name prime256v1 -noout -out ca.key &&
        openssl req -x509 -new -key ca.key -sha256 -days 3650 -subj "/CN=EYAD TECH CA" -out ca.crt &&
        openssl ecparam -genkey -name prime256v1 -noout -out server.key &&
        openssl req -new -key server.key -subj "/CN=eyad-server" -out server.csr &&
        printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature,keyAgreement\nextendedKeyUsage=serverAuth\n' > server.ext &&
        openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -sha256 -days 3650 -extfile server.ext -out server.crt &&
        rm -f server.csr server.ext &&
        { openvpn --genkey secret tc.key 2>/dev/null || openvpn --genkey --secret tc.key; }
    )
}

ovpn_write_pam() {   # only normal panel accounts (uid >= 1000); expiry and lock are enforced
    cat > "$OVPN_PAM" <<'EOF'
auth    requisite pam_succeed_if.so uid >= 1000 quiet
auth    required  pam_unix.so
account required  pam_unix.so
EOF
    chmod 644 "$OVPN_PAM"
}

ovpn_write_server() {   # ovpn_write_server <udp|tcp> <port>
    local proto="$1" port="$2" p net dev plugin ver ciph="ncp-ciphers"
    plugin="$(find /usr/lib -name openvpn-plugin-auth-pam.so 2>/dev/null | head -1)"
    [[ -n "$plugin" ]] || { echo "openvpn PAM plugin not found"; return 1; }
    ver="$(openvpn --version 2>/dev/null | awk 'NR==1{print $2}')"
    [[ -n "$ver" && "$(printf '%s\n2.5\n' "$ver" | sort -V | head -1)" == "2.5" ]] && ciph="data-ciphers"
    if [[ "$proto" == udp ]]; then p=udp; net="$OVPN_NET_UDP"; dev=eyadtun0
    else p=tcp-server; net="$OVPN_NET_TCP"; dev=eyadtun1; fi
    mkdir -p "$OVPN_DIR"
    cat > "$OVPN_DIR/eyad-$proto.conf" <<EOF
# generated by EYAD TECH
port $port
proto $p
dev $dev
dev-type tun
ca $OVPN_PKI/ca.crt
cert $OVPN_PKI/server.crt
key $OVPN_PKI/server.key
tls-crypt $OVPN_PKI/tc.key
dh none
ecdh-curve prime256v1
tls-version-min 1.2
cipher AES-256-GCM
$ciph AES-256-GCM:AES-128-GCM
auth SHA256
plugin $plugin eyad-openvpn
verify-client-cert none
username-as-common-name
topology subnet
server $net 255.255.255.0
push "redirect-gateway def1 bypass-dhcp"
push "dhcp-option DNS 1.1.1.1"
push "dhcp-option DNS 8.8.8.8"
keepalive 10 120
user nobody
group nogroup
persist-key
persist-tun
verb 3
EOF
    [[ "$proto" == udp ]] && echo "explicit-exit-notify 1" >> "$OVPN_DIR/eyad-$proto.conf"
    chmod 600 "$OVPN_DIR/eyad-$proto.conf"
}

ovpn_write_nat() {
    echo 'net.ipv4.ip_forward=1' > "$OVPN_SYSCTL"
    sysctl -q -w net.ipv4.ip_forward=1 || return 1
    cat > "$OVPN_NAT_SCRIPT" <<EOF
#!/bin/bash
# EYAD TECH - routing rules for OpenVPN clients ("up" or "down")
dev="\$(ip route show default | awk '{print \$5; exit}')"
for net in $OVPN_NET_UDP/24 $OVPN_NET_TCP/24 10.10.0.0/24 10.11.0.0/24; do
    while iptables -t nat -D PREROUTING -s "\$net" -j ACCEPT 2>/dev/null; do :; done
    while iptables -t nat -D POSTROUTING -s "\$net" -j MASQUERADE -o "\$dev" 2>/dev/null; do :; done
    while iptables -D FORWARD -s "\$net" -j ACCEPT 2>/dev/null; do :; done
    while iptables -D FORWARD -d "\$net" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null; do :; done
    [[ "\$1" == down ]] && continue
    # first rule: VPN client DNS/UDP must not be caught by the SlowDNS / UDP Custom redirects
    iptables -t nat -I PREROUTING 1 -s "\$net" -j ACCEPT || exit 1
    iptables -t nat -A POSTROUTING -s "\$net" -j MASQUERADE -o "\$dev" || exit 1
    iptables -I FORWARD 1 -s "\$net" -j ACCEPT || exit 1
    iptables -I FORWARD 1 -d "\$net" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT || exit 1
done
exit 0
EOF
    chmod +x "$OVPN_NAT_SCRIPT"
    cat > "$OVPN_NAT_UNIT" <<EOF
[Unit]
Description=EYAD TECH OpenVPN NAT
After=network-online.target ufw.service eyad-slowdns-nat.service udp-custom.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$OVPN_NAT_SCRIPT up
ExecStop=$OVPN_NAT_SCRIPT down

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload && systemctl enable eyad-openvpn-nat && systemctl restart eyad-openvpn-nat
}

ovpn_firewall() {   # ovpn_firewall open|close <udp-port> <tcp-port>
    command -v ufw >/dev/null 2>&1 || return 0
    if [[ "$1" == open ]]; then ufw allow "$2/udp" && ufw allow "$3/tcp"
    else ufw --force delete allow "$2/udp"; ufw --force delete allow "$3/tcp"; fi
    return 0
}

ovpn_packages() {
    DEBIAN_FRONTEND=noninteractive apt-get install -y openvpn openssl iptables \
        || { apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y openvpn openssl iptables; }
}

ovpn_start() {
    local p
    for p in udp tcp; do
        systemctl enable "openvpn-server@eyad-$p" && systemctl restart "openvpn-server@eyad-$p" || return 1
    done
    sleep 3
    ovpn_running udp && ovpn_running tcp
}

ovpn_client_text() {   # ovpn_client_text <udp|tcp>
    cat <<EOF
client
dev tun
proto $1
remote $(get_host) $(ovpn_port "$1")
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
auth-user-pass
setenv CLIENT_CERT 0
cipher AES-256-GCM
auth SHA256
verb 3
<ca>
$(cat "$OVPN_PKI/ca.crt")
</ca>
<tls-crypt>
$(cat "$OVPN_PKI/tc.key")
</tls-crypt>
EOF
}

ovpn_export() {
    local p
    for p in udp tcp; do save_export "$EXPORT_DIR/eyad-$p.ovpn" "$(ovpn_client_text "$p")" || return 1; done
    ovpn_xor_installed || return 0
    for p in udp tcp; do
        save_export "$EXPORT_DIR/eyad-xor-$p.ovpn" \
            "$(ovpn_client_text "$p" | sed "s/^remote \(.*\) [0-9]*$/remote \1 $(ovpn_port "xor-$p")/"; echo "scramble obfuscate $(ovpn_xor_pass)")" || return 1
    done
}

# ---------------------------------------------------------------------------
#  OPENVPN SCRAMBLE (XOR obfuscate) - separate patched binary and separate
#  instances; the normal OpenVPN is not touched. Needs a client with the patch.
# ---------------------------------------------------------------------------
OVPN_XOR_VER="${OVPN_XOR_VER:-2.6.23}"
OVPN_XOR_HOME="/usr/local/eyad-openvpn-xor"
OVPN_XOR_UNIT="/etc/systemd/system/eyad-ovpn-xor@.service"

ovpn_xor_installed() { [[ -x "$OVPN_XOR_HOME/openvpn" && -f "$OVPN_DIR/eyad-xor-udp.conf" && -f "$OVPN_DIR/eyad-xor-tcp.conf" ]]; }

ovpn_xor_build() {
    local tmp p base ok=1
    [[ -x "$OVPN_XOR_HOME/openvpn" && "$(cat "$OVPN_XOR_HOME/version" 2>/dev/null)" == "$OVPN_XOR_VER" ]] && return 0
    DEBIAN_FRONTEND=noninteractive apt-get install -y build-essential pkg-config patch curl \
        libssl-dev libpam0g-dev liblz4-dev liblzo2-dev libcap-ng-dev || return 1
    tmp="$(mktemp -d)" || return 1
    base="https://raw.githubusercontent.com/Tunnelblick/Tunnelblick/master/third_party/sources/openvpn/openvpn-$OVPN_XOR_VER/patches"
    (
        cd "$tmp" || exit 1
        curl -fsSL --max-time 300 "https://swupdate.openvpn.org/community/releases/openvpn-$OVPN_XOR_VER.tar.gz" | tar -xz || exit 1
        cd "openvpn-$OVPN_XOR_VER" || exit 1
        for p in 02:a 03:b 04:c 05:d 06:e; do
            curl -fsSL --max-time 60 "$base/${p%:*}-tunnelblick-openvpn_xorpatch-${p#*:}.diff" -o xor.diff || exit 1
            patch -p1 --forward < xor.diff || exit 1
        done
        ./configure --disable-dco && make -j"$(nproc)" || exit 1
        mkdir -p "$OVPN_XOR_HOME" &&
        install -m 755 src/openvpn/openvpn "$OVPN_XOR_HOME/openvpn" &&
        install -m 644 src/plugins/auth-pam/.libs/openvpn-plugin-auth-pam.so "$OVPN_XOR_HOME/auth-pam.so"
    ) && ok=0
    rm -rf "$tmp"
    (( ok == 0 )) && echo "$OVPN_XOR_VER" > "$OVPN_XOR_HOME/version"
}

ovpn_xor_pass() {   # kept across reinstalls so old client files stay valid
    [[ -s "$OVPN_PKI/xor.pass" ]] || ( umask 077; openssl rand -hex 16 > "$OVPN_PKI/xor.pass" )
    cat "$OVPN_PKI/xor.pass"
}

ovpn_xor_write() {   # ovpn_xor_write <udp|tcp> <port>   (based on the normal server config)
    local proto="$1" port="$2" dev net pass out="$OVPN_DIR/eyad-xor-$1.conf"
    if [[ "$proto" == udp ]]; then dev=eyadxor0; net=10.10.0.0; else dev=eyadxor1; net=10.11.0.0; fi
    pass="$(ovpn_xor_pass)"; [[ -n "$pass" ]] || return 1
    sed -e "s/^port .*/port $port/" -e "s/^dev eyadtun.*/dev $dev/" -e "s/^server .*/server $net 255.255.255.0/" \
        -e "s|^plugin .*|plugin $OVPN_XOR_HOME/auth-pam.so eyad-openvpn|" -e 's/^ncp-ciphers /data-ciphers /' \
        "$OVPN_DIR/eyad-$proto.conf" > "$out" || return 1
    echo "scramble obfuscate $pass" >> "$out"
    chmod 600 "$out"
}

ovpn_xor_start() {
    local p
    cat > "$OVPN_XOR_UNIT" <<EOF
[Unit]
Description=EYAD TECH OpenVPN Scramble (%i)
After=network-online.target
Wants=network-online.target

[Service]
WorkingDirectory=$OVPN_DIR
ExecStart=$OVPN_XOR_HOME/openvpn --suppress-timestamps --config $OVPN_DIR/eyad-xor-%i.conf
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload || return 1
    for p in udp tcp; do
        systemctl enable "eyad-ovpn-xor@$p" && systemctl restart "eyad-ovpn-xor@$p" || return 1
    done
    sleep 3
    systemctl is-active --quiet eyad-ovpn-xor@udp && systemctl is-active --quiet eyad-ovpn-xor@tcp
}

ovpn_xor_remove() {
    local p port
    for p in udp tcp; do
        port="$(ovpn_port "xor-$p")"
        systemctl disable --now "eyad-ovpn-xor@$p" >/dev/null 2>&1
        [[ -n "$port" ]] && ufw --force delete allow "$port/$p" >/dev/null 2>&1
        rm -f "$OVPN_DIR/eyad-xor-$p.conf" "$EXPORT_DIR/eyad-xor-$p.ovpn"
    done
    rm -f "$OVPN_XOR_UNIT"; rm -rf "$OVPN_XOR_HOME"
    systemctl daemon-reload
    if udpc_installed; then udpc_write_unit; udpc_start >/dev/null 2>&1; fi
}

ovpn_xor_install() {
    local uport tport
    ui_page "OPENVPN  ›  SCRAMBLE"
    ovpn_installed || { err "Install OpenVPN first (option 1)."; pause; return; }
    warn "Official OpenVPN apps cannot connect to a scramble port: use a client with the XOR patch."
    info "OpenVPN $OVPN_XOR_VER will be compiled on this server (several minutes)."
    ask_num "Scramble UDP port" "$(ovpn_port xor-udp | grep . || echo 1195)" 1 65535 || { pause; return; }; uport="$NUM"
    ask_num "Scramble TCP port" "$(ovpn_port xor-tcp | grep . || echo 1195)" 1 65535 || { pause; return; }; tport="$NUM"
    if [[ "$uport" != "$(ovpn_port xor-udp)" ]] && ss -Hulnp "( sport = :$uport )" 2>/dev/null | grep -q .; then
        err "UDP port $uport is already in use."; pause; return
    fi
    if [[ "$tport" != "$(ovpn_port xor-tcp)" ]] && ss -Htlnp "( sport = :$tport )" 2>/dev/null | grep -q .; then
        err "TCP port $tport is already in use."; pause; return
    fi
    : >> "$LOG_FILE"; STEP_T=0
    # build first: a failed build leaves everything as it was
    run_step "Building patched OpenVPN" ovpn_xor_build || { tail -n 8 "$LOG_FILE" | cut -c1-110; pause; return; }
    if ! { run_step "Writing UDP scramble config" ovpn_xor_write udp "$uport" &&
           run_step "Writing TCP scramble config" ovpn_xor_write tcp "$tport" &&
           run_step "Routing (NAT)"               ovpn_write_nat &&
           run_step "Opening firewall ports"      ovpn_firewall open "$uport" "$tport" &&
           run_step "Starting scramble service"   ovpn_xor_start; }; then
        err "Scramble setup failed - removing it. Normal OpenVPN is unchanged."
        journalctl -u eyad-ovpn-xor@udp -u eyad-ovpn-xor@tcp --no-pager -n 12 -o cat 2>/dev/null | cut -c1-110
        ovpn_xor_remove; pause; return
    fi
    if udpc_installed; then udpc_write_unit; udpc_start || warn "UDP Custom did not restart (menu → 7)."; fi
    ovpn_nat_refresh
    ovpn_export || warn "Could not write the client files."
    echo; ok "Scramble is running  (UDP $uport, TCP $tport)."
    info "Line already inside the client files: ${W}scramble obfuscate $(ovpn_xor_pass)${N}"
    pause
}

ovpn_remove_services() {
    local u t p
    u="$(ovpn_port udp)"; t="$(ovpn_port tcp)"
    for p in udp tcp; do systemctl disable --now "openvpn-server@eyad-$p" >/dev/null 2>&1; done
    systemctl disable --now eyad-openvpn-nat >/dev/null 2>&1
    [[ -n "$u" && -n "$t" ]] && ovpn_firewall close "$u" "$t" >/dev/null 2>&1
    rm -f "$OVPN_DIR/eyad-udp.conf" "$OVPN_DIR/eyad-tcp.conf" "$OVPN_PAM" \
          "$OVPN_NAT_UNIT" "$OVPN_NAT_SCRIPT" "$OVPN_SYSCTL" "$EXPORT_DIR/eyad-udp.ovpn" "$EXPORT_DIR/eyad-tcp.ovpn"
    systemctl daemon-reload
    if udpc_installed; then udpc_write_unit; udpc_start >/dev/null 2>&1; fi
}

ovpn_do_install() {
    local uport tport
    ui_page "OPENVPN  ›  INSTALL"
    [[ -c /dev/net/tun ]] || { err "TUN device is not available. Enable it at your VPS provider."; pause; return; }
    if ovpn_installed; then
        confirm "OpenVPN is installed. Reinstall? (keys are kept)" || return
    fi
    ask_num "UDP port" "$(ovpn_port udp | grep . || echo 1194)" 1 65535 || { pause; return; }; uport="$NUM"
    ask_num "TCP port" "$(ovpn_port tcp | grep . || echo 1194)" 1 65535 || { pause; return; }; tport="$NUM"
    if [[ "$uport" != "$(ovpn_port udp)" ]] && ss -Hulnp "( sport = :$uport )" 2>/dev/null | grep -q .; then
        err "UDP port $uport is already in use."; pause; return
    fi
    if [[ "$tport" != "$(ovpn_port tcp)" ]] && ss -Htlnp "( sport = :$tport )" 2>/dev/null | grep -q .; then
        err "TCP port $tport is already in use."; pause; return
    fi
    ovpn_installed && ovpn_remove_services
    : >> "$LOG_FILE"; STEP_T=0
    run_step "Installing OpenVPN"          ovpn_packages   || { pause; return; }
    run_step "Creating keys and certificate" ovpn_make_keys || { pause; return; }
    if ! { run_step "Writing login rules (SSH accounts)" ovpn_write_pam &&
           run_step "Writing UDP server config" ovpn_write_server udp "$uport" &&
           run_step "Writing TCP server config" ovpn_write_server tcp "$tport" &&
           run_step "Routing (NAT)"             ovpn_write_nat &&
           run_step "Opening firewall ports"    ovpn_firewall open "$uport" "$tport" &&
           run_step "Starting OpenVPN"          ovpn_start; }; then
        err "Installation failed - removing the OpenVPN services. See $LOG_FILE"
        journalctl -u openvpn-server@eyad-udp -u openvpn-server@eyad-tcp --no-pager -n 12 -o cat 2>/dev/null | cut -c1-110 | sed 's/^/      /'
        ovpn_remove_services; pause; return
    fi
    # UDP Custom must not capture the OpenVPN UDP port
    if udpc_installed; then udpc_write_unit; udpc_start || warn "UDP Custom did not restart (menu → 7)."; fi
    ovpn_nat_refresh
    ovpn_export || warn "Could not write the client files."
    echo; ok "OpenVPN is running  (UDP $uport, TCP $tport)."
    info "Client files: ${W}$EXPORT_DIR/eyad-udp.ovpn${N} and ${W}eyad-tcp.ovpn${N}"
    info "Login: any SSH account of this panel (username + password)."
    pause
}

ovpn_do_download() {
    local c f port tok
    ui_page "OPENVPN  ›  CLIENT FILE"
    ovpn_installed || { err "OpenVPN is not installed."; pause; return; }
    ui_opts "1:UDP file" "2:TCP file" "3:UDP scramble" "4:TCP scramble" "0:Back"
    ui_select c
    case "$c" in 1) c=udp ;; 2) c=tcp ;; 3) c=xor-udp ;; 4) c=xor-tcp ;; *) return ;; esac
    if [[ "$c" == xor-* ]] && ! ovpn_xor_installed; then err "Scramble is not installed."; pause; return; fi
    ovpn_export || { err "Could not write the client file."; pause; return; }
    f="$EXPORT_DIR/eyad-$c.ovpn"
    echo -e "\n  ${Y}Safest (from your PC/Termux):${N}\n  ${G}scp root@$(get_ip):$f .${N}\n"
    if confirm "Create a one-time download link (5 min, plain HTTP, not encrypted)?"; then
        port=$((RANDOM % 40000 + 20000)); tok="$(tr -d '-' < /proc/sys/kernel/random/uuid)"
        ufw allow "${port}/tcp" >/dev/null 2>&1
        echo -e "\n  ${G}http://$(get_ip):${port}/${tok}${N}"
        serve_once "$f" "$port" "$tok" 300
        ufw --force delete allow "${port}/tcp" >/dev/null 2>&1
        ok "Link closed."
    fi
    pause
}

ovpn_menu() {
    local c p
    while true; do
        ui_page "OPENVPN"
        ui_top
        if ovpn_installed; then
            for p in udp tcp; do
                if ovpn_running "$p"; then ui_row "${G}● RUNNING${N}   ${W}$(ovpn_port "$p")/$p${N}"
                else ui_row "${R}● STOPPED${N}   $(ovpn_port "$p")/$p"; fi
            done
        else
            ui_row "${D}○ Not installed${N}"
        fi
        if ovpn_xor_installed; then
            for p in udp tcp; do
                if systemctl is-active --quiet "eyad-ovpn-xor@$p"; then ui_row "${G}● SCRAMBLE${N}  ${W}$(ovpn_port "xor-$p")/$p${N}"
                else ui_row "${R}● SCRAMBLE STOPPED${N}  $p"; fi
            done
        fi
        ui_bot; echo
        info "Users = your SSH accounts. One OpenVPN session per account."
        echo
        ui_opts "1:Install / Reinstall" "2:Client file" "3:Restart" "4:Stop" "5:Logs" "6:Uninstall" "7:Add scramble" "8:Del scramble" "0:Back"
        ui_select c
        case "$c" in
            1) ovpn_do_install ;;
            2) ovpn_do_download ;;
            7) ovpn_xor_install ;;
            8) if confirm "Remove scramble only?"; then ovpn_xor_remove; ok "Removed."; fi; pause ;;
            3) if ovpn_installed; then if ovpn_start && systemctl restart eyad-openvpn-nat; then ok "Restarted."; else err "Failed to start."; fi; else err "Not installed."; fi; pause ;;
            4) if ovpn_installed; then systemctl stop openvpn-server@eyad-udp openvpn-server@eyad-tcp && ok "Stopped."; else err "Not installed."; fi; pause ;;
            5) ui_page "OPENVPN  ›  LOGS"; journalctl -u openvpn-server@eyad-udp -u openvpn-server@eyad-tcp --no-pager -n 40 -o short 2>/dev/null | cut -c1-150 | sed 's/^/  /'; pause ;;
            6) if confirm "Remove OpenVPN services (scramble too)?"; then
                   ovpn_xor_remove
                   ovpn_remove_services
                   confirm "Delete the keys too? (old client files will stop working)" && rm -rf "$OVPN_PKI"
                   ok "Removed."
               fi; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}


# ============================================================================
#  PRO TOOLS  -  Telegram / Encrypted backup / Migration / SSL / Watchdog
# ============================================================================
PRO_ENV="$APP_DIR/pro.env"                    # BOT_TOKEN / CHAT_ID / BACKUP_PASS (chmod 600)
PRO_DIR="/root"                               # encrypted backups: /root/eyadtech-backup-*.enc
PRO_KEEP=7
WD_SCRIPT="$APP_DIR/watchdog.sh"
WD_LOG="/var/log/eyadtech_watchdog.log"
WD_PAUSE="$APP_DIR/.watchdog_paused"
WD_CRON="/etc/cron.d/eyadtech-watchdog"
AB_CRON="/etc/cron.d/eyadtech-autobackup"
SSL_CRON="/etc/cron.d/eyadtech-ssl"
PRO_LOCK="/run/eyadtech-pro.lock"             # shared: the watchdog stays out during a restore
STUNNEL_PEM="/etc/stunnel/stunnel.pem"

# ------------------------------- TELEGRAM -----------------------------------
pro_load_env() {    # parsed, never sourced
    BOT_TOKEN=""; CHAT_ID=""; BACKUP_PASS=""; CHANNEL_ID=""; LIMIT_GRACE=""
    [[ -f "$PRO_ENV" ]] || return 1
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            BOT_TOKEN=*)   BOT_TOKEN="${line#*=}" ;;
            CHAT_ID=*)     CHAT_ID="${line#*=}" ;;
            BACKUP_PASS=*) BACKUP_PASS="${line#*=}" ;;
            CHANNEL_ID=*)  CHANNEL_ID="${line#*=}" ;;
            LIMIT_GRACE=*) LIMIT_GRACE="${line#*=}" ;;
        esac
    done < "$PRO_ENV"
}
pro_save_env() {
    mkdir -p "$APP_DIR"
    ( umask 077; printf 'BOT_TOKEN=%s\nCHAT_ID=%s\nBACKUP_PASS=%s\nCHANNEL_ID=%s\nLIMIT_GRACE=%s\n' \
        "$BOT_TOKEN" "$CHAT_ID" "$BACKUP_PASS" "$CHANNEL_ID" "${LIMIT_GRACE:-120}" > "$PRO_ENV" )
    chmod 600 "$PRO_ENV"
}
pro_tg_ready() { pro_load_env; [[ -n "$BOT_TOKEN" && -n "$CHAT_ID" ]]; }

pro_tg_api() {      # pro_tg_api <method> <curl args...>   (token goes through stdin, not visible in "ps")
    local method="$1" out; shift
    out="$(printf 'url = "https://api.telegram.org/bot%s/%s"\n' "$BOT_TOKEN" "$method" \
            | curl -sS -K - --connect-timeout 10 --max-time 300 "$@" 2>/dev/null)"
    [[ "$out" == *'"ok":true'* ]] && return 0
    PRO_TG_ERR="$(printf '%s' "$out" | jq -r '.description // empty' 2>/dev/null)"
    [[ -n "$PRO_TG_ERR" ]] || PRO_TG_ERR="no answer from api.telegram.org"
    return 1
}
pro_html() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
pro_tg_message() {  # <html text> [chat id]
    pro_tg_ready || { PRO_TG_ERR="Telegram is not configured"; return 1; }
    pro_tg_api sendMessage --data-urlencode "chat_id=${2:-$CHAT_ID}" --data-urlencode "parse_mode=HTML" --data-urlencode "text=$1"
}
pro_tg_document() { # <file> <html caption>
    pro_tg_ready || { PRO_TG_ERR="Telegram is not configured"; return 1; }
    pro_tg_api sendDocument --form-string "chat_id=$CHAT_ID" --form-string "parse_mode=HTML" \
        --form-string "caption=$2" -F "document=@$1"
}
pro_test_message() {
    if pro_tg_message "✅ <b>EYAD TECH</b> test message
Server: <code>$(get_ip)</code>
$(date '+%F %T %Z')"; then ok "Test message delivered."; else err "Telegram: $PRO_TG_ERR"; fi
}

pro_telegram_setup() {
    local v p1 p2
    ui_page "PRO TOOLS  ›  TELEGRAM & ENCRYPTION"
    pro_load_env
    info "Get the token from @BotFather, then send your bot one message before testing."
    info "Press ENTER to keep a value that is already saved."
    echo
    read -rsp "  Bot token   ${BOT_TOKEN:+[saved] }: " v; echo; v="${v:-$BOT_TOKEN}"
    [[ "$v" =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]] || { err "That does not look like a bot token."; pause; return; }
    BOT_TOKEN="$v"
    ui_in "Chat ID${CHAT_ID:+ [$CHAT_ID]}" v; v="${v:-$CHAT_ID}"
    [[ "$v" =~ ^(-?[0-9]+|@[A-Za-z0-9_]{4,})$ ]] || { err "Invalid chat ID."; pause; return; }
    CHAT_ID="$v"
    read -rsp "  Backup password ${BACKUP_PASS:+[saved] }: " p1; echo
    if [[ -n "$p1" ]]; then
        (( ${#p1} >= 8 )) || { err "Use at least 8 characters."; pause; return; }
        read -rsp "  Repeat password : " p2; echo
        [[ "$p1" == "$p2" ]] || { err "Passwords differ."; pause; return; }
        BACKUP_PASS="$p1"
    fi
    [[ -n "$BACKUP_PASS" ]] || { err "A backup password is required."; pause; return; }
    ui_in "Public channel for notices (@name or ID, '-' = none)${CHANNEL_ID:+ [$CHANNEL_ID]}" v
    v="${v:-$CHANNEL_ID}"; [[ "$v" == "-" ]] && v=""
    [[ -z "$v" || "$v" =~ ^(-?[0-9]+|@[A-Za-z0-9_]{4,})$ ]] || { err "Invalid channel."; pause; return; }
    CHANNEL_ID="$v"
    info "Seconds an account may stay over its limit before suspension (0 = instant)."
    ask_num "Limit grace seconds" "${LIMIT_GRACE:-120}" 0 3600 || { pause; return; }
    LIMIT_GRACE="$NUM"
    pro_save_env
    ok "Saved to $PRO_ENV (600)."
    warn "Write the backup password down somewhere else: you need it to restore on a new VPS."
    confirm "Send a test message now?" && pro_test_message
    pause
}

# ----------------------------- ENCRYPTED BACKUP -----------------------------
pro_users() { awk -F: '$3>=1000 && $3<65534 && $1!="nobody"{print $1}' /etc/passwd; }

pro_copy() {        # pro_copy <staging> <absolute path>
    [[ -e "$2" ]] || return 0
    cp -a --parents "$2" "$1/rootfs/"
}

pro_stage() {       # pro_stage <dir>
    local st="$1" u p
    mkdir -p "$st/rootfs" "$st/accounts" || return 1
    : > "$st/accounts/passwd"; : > "$st/accounts/shadow"
    while read -r u; do
        getent passwd "$u" >> "$st/accounts/passwd"
        getent shadow "$u" >> "$st/accounts/shadow"
        LC_ALL=C chage -l "$u" 2>/dev/null | sed "s/^/$u: /" >> "$st/accounts/chage.txt"
    done < <(pro_users)
    for p in "$APP_DIR" "$XRAY_CONF" "$DOMAIN_FILE" "$NGINX_CONF" "$BANNER_CONF" \
             "$SDNS_DIR" /etc/slowdns /etc/dnstt /etc/letsencrypt /etc/stunnel; do
        pro_copy "$st" "$p" || return 1
    done
    rm -f "$st/rootfs$APP_DIR"/{server_info,.installed,.version,.tls_fallback,watchdog.sh,.watchdog_paused,bw_state,tg_offset}
}

pro_backup() {      # -> PRO_LAST
    pro_load_env
    [[ -n "$BACKUP_PASS" ]] || { err "No backup password: PRO TOOLS -> 1 first."; return 1; }
    local st out
    st="$(mktemp -d)" || return 1
    out="$PRO_DIR/eyadtech-backup-$(date +%Y%m%d-%H%M).enc"
    if pro_stage "$st/data" && ( umask 077; tar -czf "$st/backup.tar.gz" -C "$st/data" . ) \
       && ( umask 077; printf '%s\n' "$BACKUP_PASS" | openssl enc -aes-256-cbc -pbkdf2 -salt \
                -in "$st/backup.tar.gz" -out "$out.part" -pass stdin ) \
       && mv -f "$out.part" "$out"; then
        chmod 600 "$out"; PRO_LAST="$out"; rm -rf "$st"
        ls -1t "$PRO_DIR"/eyadtech-backup-*.enc 2>/dev/null | tail -n +$((PRO_KEEP+1)) | xargs -r rm -f
        return 0
    fi
    rm -rf "$st" "$out.part"; return 1
}

pro_caption() {
    local x=0 t dom
    for t in vless-ws vmess-ws trojan-ws ss-ws; do x=$(( x + $(count_xray "$t") )); done
    dom="$(get_domain)"
    printf '🔐 <b>EYAD TECH backup</b>\n<b>Server IP:</b> <code>%s</code>\n<b>Domain:</b> %s\n<b>SSH users:</b> %s\n<b>Xray users:</b> %s\n<b>Date:</b> %s' \
        "$(get_ip)" "$(pro_html "${dom:-not set}")" "$(pro_users | wc -l)" "$x" "$(date '+%F %H:%M')"
}

pro_send_backup() {
    local size
    pro_backup || { PRO_TG_ERR="backup creation failed"; return 1; }
    size="$(stat -c %s "$PRO_LAST")"
    (( size < 50000000 )) || { PRO_TG_ERR="file is over Telegram's 50 MB bot limit: $PRO_LAST"; return 1; }
    pro_tg_document "$PRO_LAST" "$(pro_caption)"
}

pro_auto_backup() {     # CLI: menu --auto-backup
    if pro_send_backup; then echo "$(date '+%F %T') backup sent: $PRO_LAST" >> "$WD_LOG"; return 0; fi
    echo "$(date '+%F %T') AUTO-BACKUP FAILED: $PRO_TG_ERR" >> "$WD_LOG"
    pro_tg_message "❌ <b>Auto-backup failed</b> on <code>$(get_ip)</code>: $(pro_html "$PRO_TG_ERR")" || true
    return 1
}

pro_schedule_write() {  # pro_schedule_write 6|12|24
    local when
    case "$1" in 6) when="0 */6 * * *" ;; 12) when="0 */12 * * *" ;; 24) when="30 3 * * *" ;; *) return 1 ;; esac
    ensure_pkg cron crontab || return 1
    printf 'PATH=%s\n%s root /usr/local/bin/menu --auto-backup >/dev/null 2>&1\n' "$PATH" "$when" > "$AB_CRON"
    chmod 644 "$AB_CRON"; echo "$1" > "$APP_DIR/auto_backup_hours"
    systemctl enable --now cron >/dev/null 2>&1
    return 0
}

pro_backup_menu() {
    local c h
    while true; do
        ui_page "PRO TOOLS  ›  ENCRYPTED BACKUP"
        h="$(cat "$APP_DIR/auto_backup_hours" 2>/dev/null)"
        ui_top; ui_row "Auto-backup : ${W}$([[ -f "$AB_CRON" ]] && echo "every ${h}h" || echo off)${N}"; ui_bot; echo
        ui_opts "1:Backup + send now" "2:Every 6 hours" "3:Every 12 hours" "4:Every 24 hours" "5:Turn schedule off" "0:Back"
        ui_select c
        case "$c" in
            1) if pro_send_backup; then ok "Sent to Telegram: $PRO_LAST"; else err "$PRO_TG_ERR"; fi; pause ;;
            2|3|4) if ! pro_tg_ready || [[ -z "$BACKUP_PASS" ]]; then err "Configure Telegram first (PRO TOOLS -> 1)."
                   else
                       case "$c" in 2) h=6 ;; 3) h=12 ;; *) h=24 ;; esac
                       if pro_schedule_write "$h"; then ok "Auto-backup every ${h}h."; else err "Could not set the schedule."; fi
                   fi; pause ;;
            5) rm -f "$AB_CRON" "$APP_DIR/auto_backup_hours"; ok "Auto-backup off."; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# ------------------------------- MIGRATION ----------------------------------
pro_decrypt() {     # pro_decrypt <file.enc> <out.tar.gz> <pass>
    printf '%s\n' "$3" | openssl enc -d -aes-256-cbc -pbkdf2 -salt -in "$1" -out "$2" -pass stdin 2>/dev/null \
        && tar -tzf "$2" >/dev/null 2>&1
}

pro_restore_accounts() {    # pro_restore_accounts <dir with passwd + shadow>
    local dir="$1" u x uid gid gecos home shell hash last min max warnd inact ex n=0 skipped=0 cur
    while IFS=: read -r u x uid gid gecos home shell <&3; do
        [[ "$u" =~ ^[a-z_][A-Za-z0-9_.-]*\$?$ ]] || continue
        [[ "$uid" =~ ^[0-9]+$ ]] && (( uid >= 1000 && uid < 65534 )) || continue
        IFS=: read -r x hash last min max warnd inact ex x < <(awk -F: -v u="$u" '$1==u' "$dir/shadow")
        if id "$u" >/dev/null 2>&1; then
            cur="$(getent passwd "$u" | cut -d: -f7)"
            # never overwrite a login account that already exists on this server
            if (( $(id -u "$u") < 1000 )) || [[ "$cur" != /bin/false && "$cur" != /usr/sbin/nologin ]]; then
                warn "Kept existing login account: $u"; skipped=$((skipped+1)); continue
            fi
        else
            [[ -x "$shell" ]] || shell=/bin/false
            if [[ "$shell" == /bin/false || "$shell" == /usr/sbin/nologin ]]; then
                useradd -M -s "$shell" -c "$gecos" "$u" || { err "Could not create $u"; continue; }
            else
                useradd -m -s "$shell" -c "$gecos" "$u" || { err "Could not create $u"; continue; }
                warn "$u is a login account: sudo rights are not restored automatically."
            fi
        fi
        usermod -p "$hash" "$u" || { err "Password restore failed: $u"; continue; }
        [[ -n "$last" ]] && chage -d "$last" "$u" 2>/dev/null
        chage -m "${min:-0}" -M "${max:-99999}" -W "${warnd:-7}" -I "${inact:--1}" "$u" 2>/dev/null
        if [[ -n "$ex" ]]; then chage -E "$(date -u -d "@$((ex*86400))" +%F)" "$u"; else chage -E -1 "$u"; fi
        n=$((n+1))
    done 3< "$dir/passwd"
    ok "$n SSH accounts restored with their passwords and expiry dates ($skipped kept as they were)."
}

pro_base_install() {    # fresh VPS: everything except the domain / certificate questions
    : >> "$LOG_FILE"; STEP_N=0; STEP_T=7
    run_step "Preparing (curl, dig)"            pre_install_deps     || return 1
    run_step "Updating system & packages"       install_packages     || return 1
    run_step "Installing Xray-core"             install_xray         || return 1
    run_step "Configuring SSH (password login)" configure_ssh        || return 1
    run_step "Network tuning (BBR, limits)"     setup_network_tuning || true
    run_step "Installing SSH WebSocket bridge"  setup_ssh_ws         || return 1
    run_step "Configuring firewall (UFW)"       setup_firewall       || return 1
    STEP_T=0
}

pro_restore_files() {   # pro_restore_files <rootfs>
    local r="$1" p ts; ts="$(date +%s)"
    mkdir -p "$APP_DIR"
    [[ -d "$r$APP_DIR" ]] && { cp -a "$r$APP_DIR/." "$APP_DIR/" || return 1; }
    for p in /etc/letsencrypt /etc/stunnel "$SDNS_DIR" /etc/slowdns /etc/dnstt; do
        [[ -d "$r$p" ]] || continue
        [[ -d "$p" ]] && mv "$p" "$p.pre-restore.$ts"
        cp -a "$r$p" "$p" || return 1
    done
    for p in "$DOMAIN_FILE" "$NGINX_CONF" "$BANNER_CONF" "$XRAY_CONF"; do
        [[ -f "$r$p" ]] || continue
        mkdir -p "$(dirname "$p")"
        [[ -f "$p" ]] && cp -a "$p" "$p.pre-restore.$ts"
        cp -a "$r$p" "$p" || return 1
    done
    [[ -f "$XRAY_CONF" ]] && chmod 644 "$XRAY_CONF"
    [[ -f "$PRO_ENV" ]] && chmod 600 "$PRO_ENV"
    return 0
}

pro_restore_services() {
    local ns s h
    setup_ssh_ws >>"$LOG_FILE" 2>&1 || warn "SSH-WS bridge failed."
    setup_v2_components >>"$LOG_FILE" 2>&1
    if [[ -f "$XRAY_CONF" ]]; then
        if xray run -test -c "$XRAY_CONF" >>"$LOG_FILE" 2>&1; then ok "Xray config valid."; else err "Restored Xray config failed the test (see $LOG_FILE)."; fi
    fi
    install_cert_hook; pro_install_ssl_cron >/dev/null || warn "SSL renewal cron not installed."
    build_haproxy_pem || true
    refresh_nginx >>"$LOG_FILE" 2>&1 || warn "Nginx / HAProxy need attention (see $LOG_FILE)."

    if [[ -x "$UDPC_BIN" && -f "$UDPC_CONF" ]]; then
        if [[ "$(uname -m)" =~ ^(x86_64|amd64)$ ]] && udpc_write_unit && udpc_firewall open && udpc_start; then ok "UDP Custom restored."
        else warn "UDP Custom did not start (menu -> 7)."; fi
    fi
    ns="$(sdns_ns)"
    if [[ -n "$ns" && -s "$SDNS_KEY" ]]; then
        sdns_bin_works "$SDNS_BIN" || run_step "Building dnstt-server" sdns_get_binary
        chown nobody:nogroup "$SDNS_KEY" "$SDNS_PUB"
        if sdns_bin_works "$SDNS_BIN" && sdns_write_units "$ns" && sdns_firewall open && sdns_start; then ok "SlowDNS restored (same public key)."
        else warn "SlowDNS did not start (menu -> 8)."; fi
    fi
    if compgen -G "/etc/stunnel/*.conf" >/dev/null; then
        ensure_pkg stunnel4 stunnel4 && { systemctl enable stunnel4 >/dev/null 2>&1; [[ -f /etc/default/stunnel4 ]] && sed -i 's/^ENABLED=0/ENABLED=1/' /etc/default/stunnel4; }
    fi
    install_shortcut >>"$LOG_FILE" 2>&1 || warn "'menu' shortcut not installed."
    touch "$FLAG_FILE"; echo "$SCRIPT_BUILD" > "$APP_DIR/.version"
    for s in $(pro_services); do
        if systemctl restart "$s" 2>>"$LOG_FILE"; then ok "$s restarted"; else err "$s failed to restart"; fi
    done
    h="$(cat "$APP_DIR/auto_backup_hours" 2>/dev/null)"
    [[ -n "$h" ]] && pro_schedule_write "$h" && ok "Auto-backup schedule restored (every ${h}h)."
    [[ -f "$APP_DIR/.watchdog_on" ]] && pro_watchdog_install && ok "Watchdog restored."
    return 0
}

pro_restore() {     # pro_restore [file]
    local f="$1" i st pass n rc=1
    local -a list=()
    ui_page "PRO TOOLS  ›  MIGRATE / RESTORE"
    if [[ -z "$f" ]]; then
        mapfile -t list < <(ls -1t "$PRO_DIR"/*.enc 2>/dev/null)
        for i in "${!list[@]}"; do printf "  ${G}%2s) %s${N}  ${D}%s${N}\n" "$((i+1))" "${list[$i]}" "$(du -h "${list[$i]}" | cut -f1)"; done
        (( ${#list[@]} )) || info "No .enc files in $PRO_DIR (upload one with scp, or type its path)."
        echo; ui_in "Number or full file path (empty = cancel)" n
        [[ -z "$n" ]] && return 1
        if [[ "$n" =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#list[@]} )); then f="${list[$((n-1))]}"; else f="$n"; fi
    fi
    [[ -f "$f" ]] || { err "File not found: $f"; pause; return 1; }
    command -v openssl >/dev/null || { err "openssl is missing: apt-get install -y openssl"; pause; return 1; }
    st="$(mktemp -d)" || return 1
    pro_load_env; pass="$BACKUP_PASS"
    if [[ -z "$pass" ]] || ! pro_decrypt "$f" "$st/b.tar.gz" "$pass"; then
        read -rsp "  Backup password (BACKUP_PASS) : " pass; echo
        pro_decrypt "$f" "$st/b.tar.gz" "$pass" || { err "Wrong password or damaged file."; rm -rf "$st"; pause; return 1; }
    fi
    if tar -tzf "$st/b.tar.gz" | grep -qE '^/|(^|/)\.\.(/|$)'; then err "Unsafe paths in archive."; rm -rf "$st"; pause; return 1; fi
    mkdir "$st/x" && tar -xzf "$st/b.tar.gz" -C "$st/x" || { err "Cannot unpack."; rm -rf "$st"; pause; return 1; }
    [[ -f "$st/x/accounts/passwd" && -d "$st/x/rootfs" ]] || { err "This is not a PRO TOOLS backup."; rm -rf "$st"; pause; return 1; }
    warn "Only restore your own backups: this creates accounts and overwrites configs as root."
    confirm "Restore $(basename "$f") on this server?" || { rm -rf "$st"; return 1; }

    exec 9>"$PRO_LOCK"; flock -w 120 9
    if [[ -f "$FLAG_FILE" ]]; then
        BACKUP_PASS="$pass"
        create_backup full "$pass" >/dev/null 2>&1 && info "Safety backup of this server: $BACKUP_LAST"
        rc=0
    else
        pro_base_install; rc=$?
    fi
    if (( rc == 0 )); then
        pro_restore_accounts "$st/x/accounts"
        if pro_restore_files "$st/x/rootfs"; then
            pro_load_env
            [[ -n "$BACKUP_PASS" ]] || { BACKUP_PASS="$pass"; pro_save_env; }
            pro_restore_services
        else err "Copying files failed."; rc=1; fi
    else
        err "Base installation failed. Check $LOG_FILE"
    fi
    exec 9>&-
    rm -rf "$st"
    (( rc == 0 )) && pro_dns_reminder
    pause
    return $rc
}

pro_dns_reminder() {
    local d; d="$(get_domain)"
    echo
    ui_top
    ui_row "${W}RESTORE FINISHED - ONE LAST STEP${N}"
    ui_sep
    ui_row "Cloudflare A record of ${W}${d:-your domain}${N}  →  ${W}$(get_ip)${N}"
    ui_row "Keep it ${W}DNS only (grey cloud)${N} for SSH, V2Ray, UDP and SlowDNS."
    [[ -n "$(sdns_nshost)" ]] && ui_row "Also point ${W}$(sdns_nshost)${N} to the new IP."
    ui_row "${D}Keep the old VPS running until clients reach the new one.${N}"
    ui_row "Old VPS: ${W}systemctl disable --now eyadtech-tgbot${N} (one bot, one server)"
    [[ -d "$APP_DIR/openvpn" ]] && ui_row "${D}OpenVPN: menu → 9 → 1 to reinstall the service.${N}"
    ui_bot
}

# ---------------------------------- SSL -------------------------------------
pro_install_ssl_hooks() {
    mkdir -p /etc/letsencrypt/renewal-hooks/deploy
    cat > /etc/letsencrypt/renewal-hooks/deploy/eyad-reload.sh <<'HOOK'
#!/bin/sh
# EYAD TECH: graceful reload after a certificate renewal
nginx -t >/dev/null 2>&1 && systemctl try-reload-or-restart nginx
haproxy -c -f /etc/haproxy/haproxy.cfg >/dev/null 2>&1 && systemctl try-reload-or-restart haproxy
systemctl is-active --quiet stunnel4 && systemctl try-reload-or-restart stunnel4
# Xray sits behind HAProxy: restart it only if its own config reads the certificate
grep -q '/etc/letsencrypt' /usr/local/etc/xray/config.json 2>/dev/null && systemctl try-restart xray
exit 0
HOOK
    chmod +x /etc/letsencrypt/renewal-hooks/deploy/eyad-reload.sh
}

pro_install_ssl_cron() {
    ensure_pkg cron crontab || return 1
    install_cert_hook; pro_install_ssl_hooks
    printf 'PATH=%s\n0 3 * * * root /usr/local/bin/menu --renew-ssl >/dev/null 2>&1\n' "$PATH" > "$SSL_CRON"
    chmod 644 "$SSL_CRON"
    systemctl enable --now cron >/dev/null 2>&1
    return 0
}

pro_renew_ssl() {       # CLI: menu --renew-ssl
    origin_active && return 0
    command -v certbot >/dev/null || return 1
    if ! certbot renew --quiet >>"$LOG_FILE" 2>&1; then
        pro_tg_message "⚠️ <b>SSL renewal failed</b> on <code>$(get_ip)</code>. Check DNS (grey cloud) and port 80." || true
        return 1
    fi
}

pro_selfsigned() {
    local cn tmp
    ensure_pkg openssl openssl || return 1
    cn="$(get_host)"; mkdir -p /etc/stunnel
    tmp="$(mktemp -d)" || return 1
    openssl req -x509 -nodes -newkey rsa:2048 -days 3650 -sha256 -subj "/CN=$cn" \
        -keyout "$tmp/key" -out "$tmp/crt" >/dev/null 2>&1 || { rm -rf "$tmp"; return 1; }
    [[ -f "$STUNNEL_PEM" ]] && cp -a "$STUNNEL_PEM" "$STUNNEL_PEM.old"
    ( umask 077; cat "$tmp/key" "$tmp/crt" > "$STUNNEL_PEM" ); chmod 600 "$STUNNEL_PEM"
    rm -rf "$tmp"
    systemctl is-active --quiet stunnel4 && systemctl restart stunnel4
    return 0
}

pro_ssl_menu() {
    local c
    while true; do
        ui_page "PRO TOOLS  ›  LONG-TERM SSL"
        ui_top
        ui_row "Daily auto-renew (03:00) : ${W}$([[ -f "$SSL_CRON" ]] && echo on || echo off)${N}"
        ui_row "Stunnel certificate      : ${W}$([[ -f "$STUNNEL_PEM" ]] && openssl x509 -enddate -noout -in "$STUNNEL_PEM" 2>/dev/null | cut -d= -f2 || echo none)${N}"
        origin_active && ui_row "${D}Origin certificate mode: Certbot renewal is skipped.${N}"
        ui_bot; echo
        ui_opts "1:Enable daily auto-renew" "2:Test renewal (dry run)" "3:10-year self-signed cert" "0:Back"
        ui_select c
        case "$c" in
            1) if pro_install_ssl_cron; then ok "Daily renewal at 03:00 with reload hooks."; else err "Could not install."; fi
               has_tls || warn "No Let's Encrypt certificate yet: menu -> 6 -> 6 -> 1."; pause ;;
            2) certbot renew --dry-run 2>&1 | tail -10 | sed 's/^/  /'; pause ;;
            3) if [[ -f "$STUNNEL_PEM" ]] && ! confirm "Replace the current stunnel.pem?"; then continue; fi
               if pro_selfsigned; then ok "Created $STUNNEL_PEM (3650 days)."; info "Self-signed: TLS clients that verify certificates will reject it."
               else err "Failed."; fi; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# -------------------------------- WATCHDOG ----------------------------------
pro_has_unit() { systemctl cat "$1.service" >/dev/null 2>&1; }
pro_ssh_unit() { if systemctl cat ssh.service >/dev/null 2>&1; then echo ssh; else echo sshd; fi; }

pro_services() {    # installed AND wanted (enabled or running); a disabled service is left alone
    local s
    pro_ssh_unit
    for s in eyad-ws-ssh nginx haproxy xray udp-custom eyad-slowdns stunnel4 eyadtech-limiter eyadtech-tgbot; do
        pro_has_unit "$s" || continue
        [[ "$s" == stunnel4 ]] && ! compgen -G "/etc/stunnel/*.conf" >/dev/null && continue
        systemctl is-enabled --quiet "$s" 2>/dev/null || systemctl is-active --quiet "$s" || continue
        echo "$s"
    done
}

pro_ports() {       # pro_ports <service>  -> "tcp:22" / "udp:5300" lines
    local p f
    case "$1" in
        ssh|sshd)     echo "tcp:$(ssh_port_now)" ;;
        eyad-ws-ssh)  echo "tcp:$PORT_SSHWS" ;;
        nginx)        for p in 80 8081; do grep -qE "listen[[:space:]]+(127\.0\.0\.1:)?$p[ ;]" "$NGINX_CONF" 2>/dev/null && echo "tcp:$p"; done ;;
        haproxy)      for p in 443 $TLS_EXTRA_PORTS; do grep -qE "bind[[:space:]].*:$p([[:space:]]|$)" "$HAP_CFG" 2>/dev/null && echo "tcp:$p"; done ;;
        xray)         jq -r '.inbounds[]? | select(.port|type=="number") | "tcp:\(.port)"' "$XRAY_CONF" 2>/dev/null ;;
        udp-custom)   p="$(udpc_port)"; [[ -n "$p" ]] && echo "udp:$p" ;;
        eyad-slowdns) echo "udp:$SDNS_PORT" ;;
        stunnel4)     for f in /etc/stunnel/*.conf; do awk -F= '/^[[:space:]]*accept[[:space:]]*=/{gsub(/[[:space:]]/,"",$2); n=split($2,a,":"); print "tcp:" a[n]}' "$f"; done 2>/dev/null ;;
    esac
}

pro_listening() {   # <tcp|udp> <port>
    ss -tulpn 2>/dev/null | awk -v pr="$1" -v p="$2" '$1==pr { n=split($5,a,":"); if (a[n]==p) f=1 } END { exit !f }'
}

pro_probe() {       # is it answering, not only listening?
    case "$1" in
        ssh|sshd)    timeout 8 bash -c 'exec 3<>/dev/tcp/127.0.0.1/"$0" && head -c4 <&3 | grep -q SSH-' "$(ssh_port_now)" 2>/dev/null ;;
        nginx)       pro_listening tcp 8081 || return 0; curl -s -o /dev/null --max-time 8 --haproxy-protocol http://127.0.0.1:8081/ ;;
        eyad-ws-ssh) timeout 8 bash -c 'exec 3<>/dev/tcp/127.0.0.1/"$0" && printf "GET / HTTP/1.1\r\nUpgrade: websocket\r\n\r\n" >&3 && head -n1 <&3 | grep -q 101' "$PORT_SSHWS" 2>/dev/null ;;
        *)           return 0 ;;
    esac
}

pro_healthy() {     # <service>  -> WD_WHY on failure
    local s="$1" spec
    if ! systemctl is-active --quiet "$s"; then
        # newer Ubuntu starts sshd on demand through ssh.socket
        [[ "$s" == ssh ]] && systemctl is-active --quiet ssh.socket || { WD_WHY="not running"; return 1; }
    fi
    for spec in $(pro_ports "$s"); do
        pro_listening "${spec%%:*}" "${spec##*:}" || { WD_WHY="port ${spec/:/ } not listening"; return 1; }
    done
    pro_probe "$s" || { WD_WHY="not responding"; return 1; }
}

pro_config_ok() {   # never restart a service into a broken config
    case "$1" in
        ssh|sshd) mkdir -p /run/sshd; sshd -t ;;
        nginx)    nginx -t ;;
        haproxy)  haproxy -c -f "$HAP_CFG" ;;
        xray)     xray run -test -c "$XRAY_CONF" ;;
    esac >/dev/null 2>&1
}

pro_wd_log() { echo "$(date '+%F %T') $*" >> "$WD_LOG"; }
pro_wd_alert() {    # <key> <html>   at most one alert per key every 10 minutes
    local mark="/run/eyadtech-alert-$1"
    [[ -n "$(find "$mark" -mmin -10 2>/dev/null)" ]] && return 0
    touch "$mark"
    pro_tg_message "$2" || pro_wd_log "alert not sent: $PRO_TG_ERR"
}

pro_watchdog_run() {    # CLI: menu --watchdog
    local s why host
    [[ -f "$WD_PAUSE" ]] && return 0
    exec 9>"$PRO_LOCK"; flock -n 9 || return 0
    host="$(get_ip)"
    pro_choke_check
    for s in $(pro_services); do
        pro_healthy "$s" && continue
        sleep 3; pro_healthy "$s" && continue          # confirm before touching anything
        why="$WD_WHY"; pro_wd_log "$s: $why"
        if ! pro_config_ok "$s"; then
            pro_wd_log "$s: config test failed, not restarted"
            pro_wd_alert "$s" "🛑 <b>$s</b> on <code>$host</code>: $why and its config test fails. Fix it by hand."
            continue
        fi
        systemctl reset-failed "$s" 2>/dev/null
        systemctl restart "$s" 2>>"$WD_LOG"
        sleep 3
        if pro_healthy "$s"; then
            pro_wd_log "$s: restarted, OK"
            pro_wd_alert "$s" "♻️ <b>$s</b> on <code>$host</code> was $why. Restarted successfully."
        else
            pro_wd_log "$s: STILL FAILING ($WD_WHY)"
            pro_wd_alert "$s-down" "🚨 <b>$s</b> on <code>$host</code> is still down: $WD_WHY"
        fi
    done
    # SlowDNS also needs its 53 -> 5300 redirect (a firewall reload can drop it)
    if systemctl is-enabled --quiet eyad-slowdns-nat 2>/dev/null \
       && ! iptables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports "$SDNS_PORT" 2>/dev/null; then
        systemctl restart eyad-slowdns-nat && pro_wd_log "SlowDNS NAT rule restored"
    fi
    exec 9>&-
}

pro_dropins() {
    local s d
    for s in $(pro_services); do
        d="/etc/systemd/system/$s.service.d"; mkdir -p "$d" || return 1
        printf '# EYAD TECH auto-heal\n[Unit]\nStartLimitIntervalSec=0\n\n[Service]\nRestart=always\nRestartSec=3\n' > "$d/eyad-autoheal.conf"
    done
    systemctl daemon-reload
}

pro_watchdog_install() {
    ensure_pkg cron crontab || return 1
    command -v ss >/dev/null || ensure_pkg iproute2 ss || return 1
    mkdir -p "$APP_DIR"
    printf '#!/bin/sh\nexec /usr/local/bin/menu --watchdog\n' > "$WD_SCRIPT"; chmod 700 "$WD_SCRIPT"
    pro_dropins || return 1
    printf 'PATH=%s\n* * * * * root %s >/dev/null 2>&1\n' "$PATH" "$WD_SCRIPT" > "$WD_CRON"; chmod 644 "$WD_CRON"
    printf '%s {\n    weekly\n    rotate 4\n    compress\n    missingok\n    notifempty\n}\n' "$WD_LOG" > /etc/logrotate.d/eyadtech-watchdog
    systemctl enable --now cron >/dev/null 2>&1
    rm -f "$WD_PAUSE"; touch "$APP_DIR/.watchdog_on"
}

pro_watchdog_remove() {
    rm -f "$WD_CRON" "$WD_SCRIPT" "$APP_DIR/.watchdog_on" "$WD_PAUSE" /etc/systemd/system/*.service.d/eyad-autoheal.conf
    systemctl daemon-reload
}

pro_watchdog_menu() {
    local c s
    while true; do
        ui_page "PRO TOOLS  ›  24/7 WATCHDOG"
        ui_top
        if [[ ! -f "$WD_CRON" ]]; then ui_row "${D}○ Not installed${N}"
        elif [[ -f "$WD_PAUSE" ]]; then ui_row "${R}● PAUSED${N}"
        else ui_row "${G}● ACTIVE${N}  ${D}every minute${N}"; fi
        ui_sep
        for s in $(pro_services); do
            if pro_healthy "$s"; then ui_row "${C}●${N} $s"; else ui_row "${R}●${N} $s  ${D}$WD_WHY${N}"; fi
        done
        ui_bot; echo
        ui_opts "1:Install / update" "2:Run check now" "3:Pause / Resume" "4:Show log" "5:Remove" "0:Back"
        ui_select c
        case "$c" in
            1) if pro_watchdog_install; then ok "Watchdog + auto-heal installed."; pro_tg_ready || warn "No Telegram configured: events are only logged."
               else err "Install failed."; fi; pause ;;
            2) pro_watchdog_run; ok "Check finished."; pause ;;
            3) if [[ -f "$WD_PAUSE" ]]; then rm -f "$WD_PAUSE"; ok "Resumed."; else touch "$WD_PAUSE"; ok "Paused (use this before stopping a service by hand)."; fi; pause ;;
            4) tail -n 25 "$WD_LOG" 2>/dev/null | cut -c1-150 | sed 's/^/  /'; pause ;;
            5) confirm "Remove watchdog and auto-heal?" && { pro_watchdog_remove; ok "Removed."; }; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# -------------------------------- PRO MENU ----------------------------------
pro_migrate_menu() { pro_restore ""; }

pro_menu() {
    local c
    while true; do
        ui_page "PRO TOOLS"
        ui_opts "1:Telegram Bot & Encryption" "2:Send test message" "3:Encrypted backup / schedule" "4:Migrate / Restore (.enc)" "5:Long-term SSL" "6:24/7 Port Watchdog" "7:Device limits" "0:Back"
        ui_select c
        case "$c" in
            1) pro_telegram_setup ;;
            2) pro_test_message; pause ;;
            3) pro_backup_menu ;;
            4) pro_migrate_menu ;;
            5) pro_ssl_menu ;;
            6) pro_watchdog_menu ;;
            7) pro_limits_menu ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# ============================================================================
#  ACCOUNT ENGINE  -  suspend (never delete), device limits, Telegram bot
# ============================================================================
EG_CORE="/usr/local/bin/eyadtech-core.py"
EG_LOCK="/run/eyadtech-core.lock"            # shared by the menu, cron jobs and daemons

eg_write_core() {
    cat > "$EG_CORE.tmp" <<'EGCORE_EOF'
#!/usr/bin/env python3
# EYAD TECH account engine: limits, expiry, suspension, limiter and Telegram bot (standard library only)
import contextlib, fcntl, html, json, os, pwd, grp, re, shutil, subprocess, sys, time
import urllib.parse, urllib.request

APP = os.environ.get("EG_APP", "/etc/eyadtech")
XRAY_CONF = os.environ.get("EG_XRAY", "/usr/local/etc/xray/config.json")
LOCK = os.environ.get("EG_LOCK", "/run/eyadtech-core.lock")
ACCESS = os.environ.get("EG_ACCESS", "/var/log/xray/access.log")
NET = os.environ.get("EG_NET", "/sys/class/net")
LIMITS = APP + "/user_limits.db"            # proto|name|max_devices|status
XDB = APP + "/xray_users.db"                # proto|name|expiry|status
SUSP = APP + "/suspended_xray.json"         # {"proto:name": client}
PROTOS = ("vless", "vmess", "trojan", "ss")
NAME_RE = re.compile(r"^[A-Za-z0-9_-]{3,32}$")
LABEL = {"ssh": "SSH", "vless": "VLESS", "vmess": "VMess", "trojan": "Trojan", "ss": "Shadowsocks"}


class Fail(Exception):
    pass


def run(*cmd, stdin=None):
    try:
        return subprocess.run(list(cmd), input=stdin, capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        return subprocess.CompletedProcess(cmd, 127, "", str(e))


@contextlib.contextmanager
def locked():
    with open(LOCK, "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        yield


def read_lines(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return [x for x in f.read().split("\n") if x]
    except FileNotFoundError:
        return []


def write_file(path, text, mode=0o600):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def write_lines(path, lines, mode=0o600):
    write_file(path, "".join(x + "\n" for x in lines), mode)


def load_json(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return default


# ------------------------------- databases ----------------------------------
def limits():
    out = {}
    for line in read_lines(LIMITS):
        p = line.split("|")
        if len(p) >= 4 and p[2].isdigit():
            out[(p[0], p[1])] = [int(p[2]), p[3]]
    return out


def save_limits(d):
    write_lines(LIMITS, ["%s|%s|%d|%s" % (k[0], k[1], v[0], v[1]) for k, v in sorted(d.items())])


def set_limit(proto, name, maxdev=None, status=None):
    d = limits()
    rec = d.get((proto, name), [0, "active"])
    if maxdev is not None:
        rec[0] = maxdev
    if status is not None:
        rec[1] = status
    d[(proto, name)] = rec
    save_limits(d)


def status_of(proto, name):
    return limits().get((proto, name), [0, "active"])[1]


def xusers():
    out = {}
    for line in read_lines(XDB):
        p = line.split("|")
        if len(p) >= 3:
            out[(p[0], p[1])] = [p[2], p[3] if len(p) > 3 else "active"]
    return out


def xdb_status(proto, name, status):
    d = xusers()
    if (proto, name) in d:
        d[(proto, name)][1] = status
        write_lines(XDB, ["%s|%s|%s|%s" % (k[0], k[1], v[0], v[1]) for k, v in d.items()], 0o644)


def drop_row(path, proto, name):
    pre = "%s|%s|" % (proto, name)
    if os.path.exists(path):
        write_lines(path, [x for x in read_lines(path) if not x.startswith(pre)])


# ---------------------------------- SSH -------------------------------------
def ssh_managed(name):
    try:
        u = pwd.getpwnam(name)
    except KeyError:
        return False
    if not 1000 <= u.pw_uid < 65534 or u.pw_shell not in ("/bin/false", "/usr/sbin/nologin"):
        return False
    groups = {g.gr_name for g in grp.getgrall() if name in g.gr_mem}
    return not groups & {"sudo", "admin", "root"}


def ssh_users():
    return [u.pw_name for u in pwd.getpwall() if ssh_managed(u.pw_name)]


def ssh_expired(name):
    r = run("getent", "shadow", name)
    f = r.stdout.strip().split(":")
    if len(f) < 8 or not f[7].isdigit():
        return False
    return int(f[7]) <= int(time.time() // 86400)


def ssh_kill(name):
    run("pkill", "-KILL", "-u", name)


# --------------------------------- Xray -------------------------------------
def load_xray():
    with open(XRAY_CONF, encoding="utf-8") as f:
        return json.load(f)


def clients(cfg, proto):
    for ib in cfg.get("inbounds", []):
        if ib.get("tag") == proto + "-ws":
            return ib.setdefault("settings", {}).setdefault("clients", [])
    raise Fail("no %s inbound in the Xray config" % proto)


def apply_xray(cfg):
    """test -> replace -> restart; the old config comes back if anything fails"""
    tmp = XRAY_CONF[:-5] + ".new.json"
    write_file(tmp, json.dumps(cfg, indent=2), 0o644)
    t = run("xray", "run", "-test", "-c", tmp)
    if t.returncode != 0:
        os.unlink(tmp)
        raise Fail("Xray rejected the new config")
    shutil.copy2(XRAY_CONF, XRAY_CONF + ".bak")
    os.replace(tmp, XRAY_CONF)
    run("systemctl", "restart", "xray")
    time.sleep(float(os.environ.get("EG_SETTLE", "1")))
    if run("systemctl", "is-active", "--quiet", "xray").returncode != 0:
        shutil.copy2(XRAY_CONF + ".bak", XRAY_CONF)
        run("systemctl", "restart", "xray")
        raise Fail("Xray did not start; previous config restored")


def susp_load():
    return load_json(SUSP, {})


def susp_save(d):
    write_file(SUSP, json.dumps(d, indent=2))


def xray_park(cfg, susp, proto, name):
    """move one client out of cfg into susp; True if cfg changed"""
    email = "%s@%s" % (name, proto)
    lst = clients(cfg, proto)
    hit = [c for c in lst if c.get("email") == email]
    if not hit:
        return False
    susp["%s:%s" % (proto, name)] = hit[0]
    lst[:] = [c for c in lst if c.get("email") != email]
    return True


def commit_park(cfg, susp):
    old = susp_load()
    susp_save(susp)                 # saved first, so a client is never only in memory
    try:
        apply_xray(cfg)
    except Exception:
        susp_save(old)
        raise


# ------------------------------- operations ---------------------------------
def valid(proto, name):
    if proto not in LABEL or not NAME_RE.match(name):
        raise Fail("invalid account")


def is_expired(proto, name):
    if proto == "ssh":
        return ssh_expired(name)
    rec = xusers().get((proto, name))
    return bool(rec) and rec[0] < time.strftime("%Y-%m-%d")


def suspend(proto, name, reason):
    valid(proto, name)
    with locked():
        if proto == "ssh":
            if not ssh_managed(name):
                raise Fail("not a managed SSH account")
            if run("usermod", "-L", name).returncode != 0:
                raise Fail("usermod -L failed")
            set_limit(proto, name, status=reason)
            ssh_kill(name)
        else:
            cfg, susp = load_xray(), susp_load()
            if xray_park(cfg, susp, proto, name):
                commit_park(cfg, susp)
            elif "%s:%s" % (proto, name) not in susp:
                raise Fail("account not found")
            set_limit(proto, name, status=reason)
            xdb_status(proto, name, "expired" if reason == "expired" else "suspended")


def restore(proto, name):
    valid(proto, name)
    with locked():
        if is_expired(proto, name):
            raise Fail("account is expired: renew it first")
        if proto == "ssh":
            if not ssh_managed(name):
                raise Fail("account not found")
            if run("usermod", "-U", name).returncode != 0:
                raise Fail("usermod -U failed")
        else:
            cfg, susp = load_xray(), susp_load()
            key, email = "%s:%s" % (proto, name), "%s@%s" % (name, proto)
            lst = clients(cfg, proto)
            present = any(c.get("email") == email for c in lst)
            if not present:
                if key not in susp:
                    raise Fail("account not found")
                lst.append(susp[key])
                apply_xray(cfg)
            if susp.pop(key, None) is not None:
                susp_save(susp)
            xdb_status(proto, name, "active")
        set_limit(proto, name, status="active")


def delete(proto, name):
    valid(proto, name)
    with locked():
        if proto == "ssh":
            if ssh_exists(name):
                if not ssh_managed(name):
                    raise Fail("protected account")
                ssh_kill(name)
                if run("userdel", "-f", name).returncode != 0:
                    raise Fail("userdel failed")
            acc = APP + "/ssh_accounts.db"
            if os.path.exists(acc):
                write_lines(acc, [x for x in read_lines(acc) if not x.startswith(name + "|")])
        else:
            cfg, susp = load_xray(), susp_load()
            email = "%s@%s" % (name, proto)
            lst = clients(cfg, proto)
            if any(c.get("email") == email for c in lst):
                lst[:] = [c for c in lst if c.get("email") != email]
                apply_xray(cfg)
            if susp.pop("%s:%s" % (proto, name), None) is not None:
                susp_save(susp)
            drop_row(XDB, proto, name)
        d = limits()
        d.pop((proto, name), None)
        save_limits(d)
    if proto == "ssh" and os.path.exists("/usr/local/bin/menu"):
        run("/usr/local/bin/menu", "--msg-remove", name)


def ssh_exists(name):
    try:
        pwd.getpwnam(name)
        return True
    except KeyError:
        return False


def expire():
    """suspend every expired account (never delete); returns the newly expired ones"""
    new = []
    with locked():
        lim = limits()
        for name in ssh_users():
            if ssh_expired(name) and lim.get(("ssh", name), [0, ""])[1] != "expired":
                if run("usermod", "-L", name).returncode == 0:
                    set_limit("ssh", name, status="expired")
                    ssh_kill(name)
                    new.append(("ssh", name))
        if os.path.exists(XRAY_CONF):
            today = time.strftime("%Y-%m-%d")
            cfg, susp, changed, done = load_xray(), susp_load(), False, []
            for (proto, name), (exp, _) in xusers().items():
                if proto not in PROTOS or exp >= today:
                    continue
                moved = xray_park(cfg, susp, proto, name)
                changed = changed or moved
                if moved or ("%s:%s" % (proto, name) in susp and lim.get((proto, name), [0, ""])[1] != "expired"):
                    done.append((proto, name))
            if changed:
                commit_park(cfg, susp)
            for proto, name in done:
                set_limit(proto, name, status="expired")
                xdb_status(proto, name, "expired")
            new += done
    return new


def all_accounts():
    lim = limits()
    keys = [("ssh", n) for n in ssh_users()] + [k for k in xusers()]
    out = []
    for k in keys:
        m, s = lim.get(k, [0, "active"])
        if s == "active" and is_expired(*k):
            s = "expired"
        out.append((k[0], k[1], m, s))
    return out


def migrate():
    """one-time import of the older ssh_limits.db and suspended.db"""
    old_l, old_s = APP + "/ssh_limits.db", APP + "/suspended.db"
    if not (os.path.exists(old_l) or os.path.exists(old_s)):
        return
    with locked():
        for line in read_lines(old_l):
            p = line.split("|")
            if len(p) >= 2 and p[1].isdigit():
                set_limit("ssh", p[0], maxdev=int(p[1]))
        susp = susp_load()
        for line in read_lines(old_s):
            p = line.split("|", 2)
            if len(p) == 3:
                try:
                    susp["%s:%s" % (p[0], p[1])] = json.loads(p[2])
                except ValueError:
                    continue
                set_limit(p[0], p[1], status="suspended")
                xdb_status(p[0], p[1], "suspended")
        susp_save(susp)
        for f in (old_l, old_s):
            if os.path.exists(f):
                os.replace(f, f + ".migrated")


def ensure_log():
    """access log + trusted client IP header, needed to count Xray devices"""
    with locked():
        cfg = load_xray()
        before = json.dumps(cfg, sort_keys=True)
        cfg.setdefault("log", {})["access"] = ACCESS
        for ib in cfg.get("inbounds", []):
            ss = ib.get("streamSettings") or {}
            if ss.get("network") == "ws":
                ss.setdefault("sockopt", {})["trustedXForwardedFor"] = ["X-Eyad-Edge"]
        os.makedirs(os.path.dirname(ACCESS), exist_ok=True)
        open(ACCESS, "a").close()
        for p in (os.path.dirname(ACCESS), ACCESS):
            with contextlib.suppress(Exception):
                shutil.chown(p, "nobody", "nogroup")
        if json.dumps(cfg, sort_keys=True) != before:
            apply_xray(cfg)


# ------------------------------- bandwidth ----------------------------------
def default_iface():
    m = re.search(r"\bdev\s+(\S+)", run("ip", "-4", "route", "show", "default").stdout)
    return m.group(1) if m else os.environ.get("EG_IFACE", "eth0")


def bw_tick(reset=False):
    """add the traffic since the last tick; returns bytes of the current period"""
    path = APP + "/bw_state"
    with locked():
        st = load_json(path, {})
        iface = default_iface()
        try:
            base = "%s/%s/statistics/" % (NET, iface)
            rx = int(open(base + "rx_bytes").read())
            tx = int(open(base + "tx_bytes").read())
        except (OSError, ValueError):
            return st.get("acc", 0), st.get("since", time.time())
        try:
            boot = open("/proc/sys/kernel/random/boot_id").read().strip()
        except OSError:
            boot = ""
        acc, since = st.get("acc", 0), st.get("since", time.time())
        if st.get("iface") == iface:
            same = st.get("boot") == boot
            for cur, last in ((rx, st.get("rx", 0)), (tx, st.get("tx", 0))):
                acc += cur - last if same and cur >= last else cur
        total, start = acc, since
        if reset:
            acc, since = 0, time.time()
        write_file(path, json.dumps({"iface": iface, "rx": rx, "tx": tx, "boot": boot, "acc": acc, "since": since}))
    return total, start


# -------------------------------- Telegram ----------------------------------
def env():
    d = {}
    for line in read_lines(APP + "/pro.env"):
        k, sep, v = line.partition("=")
        if sep:
            d[k] = v
    return d


def api(method, params, timeout=20):
    token = env().get("BOT_TOKEN", "")
    if not token:
        raise Fail("Telegram is not configured")
    data = urllib.parse.urlencode(params).encode()
    url = "https://api.telegram.org/bot%s/%s" % (token, method)
    with urllib.request.urlopen(url, data=data, timeout=timeout) as r:
        return json.load(r).get("result")


def server_ip():
    lines = read_lines(APP + "/server_info")
    return lines[0] if lines else "unknown"


def alert_text(proto, name, maxdev, count, ips):
    return ("🚫 <b>Device limit exceeded: account suspended</b>\n"
            "<b>Server:</b> <code>%s</code>\n<b>Username:</b> <code>%s</code>\n<b>Protocol:</b> %s\n"
            "<b>Allowed:</b> %d   <b>Detected:</b> %d\n<b>Client IPs:</b> %s\n<b>Time:</b> %s") % (
        server_ip(), html.escape(name), LABEL[proto], maxdev, count,
        html.escape(", ".join(ips)) or "not visible (tunnelled)", time.strftime("%F %T"))


def alert_params(proto, name, text):
    kb = {"inline_keyboard": [
        [{"text": "🔄 إعادة تشغيل الكونفيغ", "callback_data": "reactivate:%s:%s" % (proto, name)}],
        [{"text": "🗑️ حذف الكونفيغ", "callback_data": "delete:%s:%s" % (proto, name)}]]}
    return {"chat_id": env().get("CHAT_ID", ""), "parse_mode": "HTML", "text": text,
            "reply_markup": json.dumps(kb, ensure_ascii=False)}


# -------------------------------- limiter -----------------------------------
def ssh_sessions():
    """{user: (session count, sorted non-loopback IPs)}"""
    pids = {}
    for line in run("ps", "-eo", "pid=,args=").stdout.split("\n"):
        m = re.match(r"\s*(\d+)\s+sshd(?:-session)?: ([A-Za-z0-9_-]+)(?:@\S+)?\s*$", line)
        if m:
            pids[m.group(1)] = m.group(2)
    peers = {}
    for line in run("ss", "-Htnp", "state", "established").stdout.split("\n"):
        f = line.split()
        if len(f) < 4 or "sshd" not in line:
            continue
        ip = f[3].rsplit(":", 1)[0].strip("[]").replace("::ffff:", "")
        if ip.startswith("127.") or ip == "::1":
            continue
        for pid in re.findall(r"pid=(\d+)", line):
            peers[pid] = ip
    out = {}
    for pid, user in pids.items():
        n, ips = out.get(user, (0, set()))
        if pid in peers:
            ips.add(peers[pid])
        out[user] = (n + 1, ips)
    return {u: (n, sorted(ips)) for u, (n, ips) in out.items()}


LOG_RE = re.compile(r"from (?:(?:tcp|udp):)?(\[[0-9A-Fa-f:.]+\]|[0-9A-Fa-f:.]+):\d+ accepted .*email: (\S+)")


class Limiter:
    WINDOW = 60          # an Xray IP counts for this long after its last new connection

    def __init__(self):
        self.seen, self.over, self.pos, self.inode = {}, {}, 0, None
        self.pending = []

    def read_log(self, now):
        try:
            st = os.stat(ACCESS)
        except OSError:
            return
        if self.inode is None:
            self.inode, self.pos = st.st_ino, st.st_size
        if st.st_ino != self.inode or st.st_size < self.pos:
            self.inode, self.pos = st.st_ino, 0
        with open(ACCESS, "rb") as f:
            f.seek(self.pos)
            chunk = f.read(8 * 1024 * 1024)
        end = chunk.rfind(b"\n") + 1
        self.pos += end
        for line in chunk[:end].decode("utf-8", "replace").split("\n"):
            m = LOG_RE.search(line)
            if not m:
                continue
            ip = m.group(1).strip("[]").replace("::ffff:", "")
            if ip.startswith("127.") or ip == "::1":
                continue
            self.seen.setdefault(m.group(2), {})[ip] = now
        if st.st_size > 50 * 1024 * 1024:
            os.truncate(ACCESS, 0)
            self.pos = 0

    def step(self, now=None):
        now = now or time.time()
        self.read_log(now)
        for email in list(self.seen):
            self.seen[email] = {i: t for i, t in self.seen[email].items() if now - t < self.WINDOW}
        g = env().get("LIMIT_GRACE", "")
        grace = int(g) if g.isdigit() else 120
        ssh, watched = None, set()
        for (proto, name), (maxdev, status) in limits().items():
            if status != "active" or maxdev <= 0:
                self.seen.pop("%s@%s" % (name, proto), None)
                continue
            if proto == "ssh":
                ssh = ssh_sessions() if ssh is None else ssh
                count, ips = ssh.get(name, (0, []))
            else:
                ips = sorted(self.seen.get("%s@%s" % (name, proto), {}))
                count = len(ips)
            key = (proto, name)
            if count <= maxdev:
                continue
            watched.add(key)
            first = self.over.setdefault(key, now)
            if now - first >= grace:
                try:
                    suspend(proto, name, "limit")
                except Exception as e:
                    print("suspend %s %s failed: %s" % (proto, name, e), flush=True)
                    continue
                print("suspended %s %s (%d > %d)" % (proto, name, count, maxdev), flush=True)
                self.pending.append(alert_params(proto, name, alert_text(proto, name, maxdev, count, ips)))
                self.seen.pop("%s@%s" % (name, proto), None)
                watched.discard(key)
        self.over = {k: v for k, v in self.over.items() if k in watched}

    def flush(self):
        while self.pending and env().get("BOT_TOKEN"):
            try:
                api("sendMessage", self.pending[0])
            except Exception as e:
                print("alert not sent yet: %s" % type(e).__name__, flush=True)
                return
            self.pending.pop(0)


def limiter_daemon():
    lim, last_bw = Limiter(), 0
    while True:
        try:
            lim.step()
            lim.flush()
            if time.time() - last_bw >= 60:
                bw_tick()
                last_bw = time.time()
        except Exception as e:
            print("limiter: %s" % e, flush=True)
        time.sleep(10)


# ---------------------------------- bot -------------------------------------
def authorised(cq):
    chat = cq.get("message", {}).get("chat", {})
    want = env().get("CHAT_ID", "")
    if not want:
        return False
    if want.startswith("@"):
        return "@" + str(chat.get("username", "")).lower() == want.lower()
    return str(chat.get("id")) == want


def handle(cq):
    def answer(text):
        with contextlib.suppress(Exception):
            api("answerCallbackQuery", {"callback_query_id": cq["id"], "text": text[:190]})

    if not authorised(cq):
        return answer("Not allowed")
    parts = str(cq.get("data", "")).split(":")
    if len(parts) != 3 or parts[0] not in ("reactivate", "delete") or parts[1] not in LABEL or not NAME_RE.match(parts[2]):
        return answer("Unknown button")
    action, proto, name = parts
    rec = limits().get((proto, name))
    if not rec or rec[1] != "limit":
        return answer("Already handled: nothing changed")
    try:
        if action == "reactivate":
            restore(proto, name)
            done = "✅ Reactivated by Admin"
        else:
            delete(proto, name)
            done = "🗑️ Deleted Permanently by Admin"
    except Exception as e:
        return answer("Failed: %s" % e)
    answer(done)
    msg = cq.get("message", {})
    api("editMessageText", {"chat_id": msg["chat"]["id"], "message_id": msg["message_id"],
                            "parse_mode": "HTML",
                            "text": html.escape(msg.get("text", "")) + "\n\n<b>%s</b>" % done})


def bot_daemon():
    offfile = APP + "/tg_offset"
    while True:
        if not (env().get("BOT_TOKEN") and env().get("CHAT_ID")):
            time.sleep(30)
            continue
        try:
            off = (read_lines(offfile) or ["0"])[0]
            updates = api("getUpdates", {"offset": off, "timeout": 50,
                                         "allowed_updates": json.dumps(["callback_query"])}, timeout=70)
            for u in updates or []:
                write_lines(offfile, [str(u["update_id"] + 1)])
                if "callback_query" in u:
                    try:
                        handle(u["callback_query"])
                    except Exception as e:
                        print("callback: %s" % type(e).__name__, flush=True)
        except Exception as e:
            print("bot: %s %s" % (type(e).__name__, getattr(e, "code", "")), flush=True)
            time.sleep(10)


def main(a):
    migrate()
    cmd = a[0] if a else ""
    if cmd == "limit-get":
        print(limits().get((a[1], a[2]), [0, ""])[0])
    elif cmd == "limit-set":
        valid(a[1], a[2])
        with locked():
            set_limit(a[1], a[2], maxdev=int(a[3]))
    elif cmd == "register":
        with locked():
            set_limit(a[1], a[2], maxdev=int(a[3]), status="active")
    elif cmd == "status":
        print(status_of(a[1], a[2]))
    elif cmd == "suspend":
        suspend(a[1], a[2], a[3])
    elif cmd == "restore":
        restore(a[1], a[2])
    elif cmd == "delete":
        delete(a[1], a[2])
    elif cmd == "expire":
        for p, n in expire():
            print(p, n)
    elif cmd == "list":
        for row in all_accounts():
            print("%s|%s|%d|%s" % row)
    elif cmd == "ensure-log":
        ensure_log()
    elif cmd == "bw":
        total, since = bw_tick(reset="--reset" in a)
        print("%.2f %.1f" % (total / 1e9, (time.time() - since) / 3600))
    elif cmd == "limiter":
        limiter_daemon()
    elif cmd == "bot":
        bot_daemon()
    else:
        raise Fail("unknown command")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Fail as e:
        print(e, file=sys.stderr)
        sys.exit(3)
EGCORE_EOF
    echo "# build: $SCRIPT_BUILD" >> "$EG_CORE.tmp"
    chmod 700 "$EG_CORE.tmp"; mv -f "$EG_CORE.tmp" "$EG_CORE"
}
eg() {
    [[ -f "$EG_CORE" && "$(tail -n1 "$EG_CORE")" == "# build: $SCRIPT_BUILD" ]] || eg_write_core
    python3 "$EG_CORE" "$@"
}

eg_unit() {     # eg_unit <name> <description> <command> [extra unit line]
    cat > "/etc/systemd/system/$1.service" <<EOF
[Unit]
Description=$2
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$3
${4:-Restart=always
RestartSec=3}
Environment=PYTHONUNBUFFERED=1

[Install]
WantedBy=multi-user.target
EOF
}

eg_setup() {
    mkdir -p "$APP_DIR" /var/lib/eyadtech
    eg_write_core || return 1
    if [[ -f "$XRAY_CONF" ]]; then eg ensure-log || echo "Xray access log not enabled: Xray device limits will not work"; fi
    # the old bash SSH limiter is replaced
    systemctl disable --now eyad-limiter >/dev/null 2>&1
    rm -f /etc/systemd/system/eyad-limiter.service /usr/local/bin/eyad-limiter.sh
    rm -rf /etc/systemd/system/eyad-limiter.service.d
    eg_unit eyadtech-limiter "EYAD TECH device limiter" "/usr/bin/python3 $EG_CORE limiter"
    eg_unit eyadtech-tgbot   "EYAD TECH Telegram bot"   "/usr/bin/python3 $EG_CORE bot"
    eg_unit eyadtech-postboot "EYAD TECH post-reboot confirmation" "/usr/local/bin/menu --post-boot" "Restart=no"
    systemctl daemon-reload
    systemctl enable eyadtech-limiter eyadtech-tgbot eyadtech-postboot >/dev/null 2>&1
    systemctl restart eyadtech-limiter eyadtech-tgbot
}

eg_haproxy_sync() {     # Nginx:8081 expects the PROXY header, so HAProxy must send it
    [[ -f "$HAP_CFG" ]] && grep -qE 'server nginx 127\.0\.0\.1:8081$' "$HAP_CFG" || return 0
    sed -i -E 's/(server nginx 127\.0\.0\.1:8081)$/\1 send-proxy/' "$HAP_CFG"
    haproxy -c -q -f "$HAP_CFG" && systemctl try-reload-or-restart haproxy
    return 0
}

eg_state_label() { case "$1" in limit) echo "over-limit" ;; *) echo "$1" ;; esac; }

# -------------------------- 03:00 VIP MAINTENANCE ---------------------------
pro_daily_maintenance() {   # CLI: menu --daily-vip-maintenance
    local gb hours newly s failed="" active=0 expired=0 susp=0 p n m st ram disk when
    exec 9>"$PRO_LOCK"; flock -w 300 9 || return 1
    read -r gb hours < <(eg bw --reset)
    newly="$(eg expire)" || pro_wd_log "maintenance: expiry check FAILED"
    sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
    for s in $(pro_services); do
        if ! pro_config_ok "$s"; then failed+="$s(config) "; continue; fi
        systemctl restart "$s" 2>>"$WD_LOG" || failed+="$s "
    done
    sleep 5
    for s in $(pro_services); do
        [[ " $failed" == *" $s "* ]] && continue
        pro_healthy "$s" || failed+="$s "
    done
    exec 9>&-
    while IFS='|' read -r p n m st; do
        case "$st" in active) active=$((active+1)) ;; expired) expired=$((expired+1)) ;; limit|suspended) susp=$((susp+1)) ;; esac
    done < <(eg list)
    ram="$(free -m | awk '/^Mem:/{printf "%d/%d MB (%d%%)", $3, $2, $3*100/$2}')"
    disk="$(df -h / | awk 'NR==2{print $3"/"$2" ("$5")"}')"
    when="$(date '+%F %H:%M %Z')"
    newly="$(printf '%s' "$newly" | grep -c .)"
    pro_wd_log "maintenance: ${gb:-?} GB, newly expired $newly, failed: ${failed:-none}"
    pro_tg_message "📊 <b>Daily Server Report</b>
<b>Server:</b> <code>$(get_ip)</code>
<b>Traffic (RX+TX, last ${hours:-?}h):</b> ${gb:-unknown} GB
<b>Active users:</b> $active
<b>Expired:</b> $expired  (newly: $newly)
<b>Suspended:</b> $susp
<b>RAM:</b> $ram
<b>Disk:</b> $disk
<b>Services:</b> ${failed:+⚠️ check: $failed}${failed:-all running ✅}" || pro_wd_log "report not sent: $PRO_TG_ERR"

    # the public notice goes out only when everything really came back
    [[ -z "$failed" ]] || return 1
    local notice="🛠 <b>VIP Maintenance &amp; Restart Notice</b>
Our servers were refreshed and restarted at $when for maximum VIP speed and stability ⚡
If your app disconnected, just reconnect. Your config is unchanged.

تمت صيانة الخوادم وإعادة تشغيلها لضمان أفضل سرعة واستقرار لمشتركي VIP ✅"
    pro_tg_message "$notice" || pro_wd_log "notice not sent: $PRO_TG_ERR"
    if [[ -n "$CHANNEL_ID" ]]; then pro_tg_message "$notice" "$CHANNEL_ID" || pro_wd_log "channel notice not sent: $PRO_TG_ERR"; fi
    return 0
}

# ------------------------------- ANTI-CHOKE ---------------------------------
CHOKE_MARK="/run/eyadtech-choke"
REBOOT_LOCK="/var/lib/eyadtech/reboot.lock"
REBOOT_PENDING="/var/lib/eyadtech/reboot.pending"

pro_choked() {      # -> CHOKE_WHY
    local ram load cpus
    ram="$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{if (t) printf "%d", (t-a)*100/t; else print 0}' "${MEMINFO:-/proc/meminfo}")"
    read -r load _ < "${LOADAVG:-/proc/loadavg}"
    cpus="$(nproc)"
    CHOKE_WHY="RAM ${ram}%, load ${load} on ${cpus} CPU"
    (( ram >= 92 )) || awk -v l="$load" -v c="$cpus" 'BEGIN{exit !(l >= 2*c)}'
}

pro_choke_check() {
    local s host up
    if ! pro_choked; then rm -f "$CHOKE_MARK"; return 0; fi
    read -r up _ < "${UPTIMEF:-/proc/uptime}"
    (( ${up%.*} >= 600 )) || return 0               # let a fresh boot settle
    host="$(get_ip)"
    if [[ -z "$(find "$CHOKE_MARK" -mmin -5 2>/dev/null)" ]]; then
        # Stage 1: soft recovery
        touch "$CHOKE_MARK"; pro_wd_log "CHOKED ($CHOKE_WHY): soft recovery"
        sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
        for s in xray nginx haproxy eyad-ws-ssh; do
            systemctl is-enabled --quiet "$s" 2>/dev/null && pro_config_ok "$s" && systemctl restart "$s" 2>>"$WD_LOG"
        done
        pro_tg_message "⚠️ <b>VPS overloaded</b> <code>$host</code>: $CHOKE_WHY. Cache flushed and heavy services restarted." || true
        return 0
    fi
    # Stage 2: still choked on the next check
    if [[ -n "$(find "$REBOOT_LOCK" -mmin -30 2>/dev/null)" ]]; then
        pro_wd_alert choke "⚠️ <code>$host</code> still overloaded ($CHOKE_WHY). Rebooted under 30 min ago, not rebooting again."
        return 0
    fi
    if pgrep -x 'apt-get|apt|dpkg' >/dev/null 2>&1; then pro_wd_log "reboot postponed: package install running"; return 0; fi
    mkdir -p /var/lib/eyadtech; touch "$REBOOT_LOCK" "$REBOOT_PENDING"
    pro_wd_log "CHOKED ($CHOKE_WHY): rebooting"
    pro_tg_message "🚨 <b>VPS Choked/Overloaded -&gt; Auto-Rebooting...</b>
<code>$host</code>: $CHOKE_WHY" || true
    eg bw >/dev/null 2>&1; sync
    reboot
}

pro_post_boot() {       # CLI: menu --post-boot (runs at every boot, speaks only after an auto-reboot)
    local i s bad
    [[ -f "$REBOOT_PENDING" ]] || return 0
    for (( i = 0; i < 18; i++ )); do
        bad=""
        for s in $(pro_services); do pro_healthy "$s" || bad+="$s "; done
        [[ -z "$bad" ]] && break
        sleep 10
    done
    for (( i = 0; i < 30; i++ )); do
        if [[ -z "$bad" ]]; then pro_tg_message "✅ <b>VPS Back Online &amp; All Services Running</b> <code>$(get_ip)</code>" && break
        else pro_tg_message "⚠️ <b>VPS back online</b> <code>$(get_ip)</code>, but still down: $bad" && break; fi
        sleep 10
    done
    rm -f "$REBOOT_PENDING"
}

# ----------------------------- DEVICE LIMITS --------------------------------
pro_limits_menu() {
    local i p n m st v
    local -a rows=()
    while true; do
        ui_page "PRO TOOLS  ›  DEVICE LIMITS"
        mapfile -t rows < <(eg list)
        printf "  ${W}%-4s %-7s %-18s %-9s %s${N}\n" "#" "Proto" "Username" "Devices" "State"
        for i in "${!rows[@]}"; do
            IFS='|' read -r p n m st <<< "${rows[$i]}"
            (( m > 0 )) || m="no limit"
            printf "  ${G}%-4s %-7s %-18s %-9s %s${N}\n" "$((i+1))" "$p" "$n" "$m" "$(eg_state_label "$st")"
        done
        (( ${#rows[@]} )) || info "No accounts yet."
        echo; ui_in "Number to edit (empty = back)" v
        [[ -z "$v" ]] && return
        [[ "$v" =~ ^[0-9]+$ ]] && (( v >= 1 && v <= ${#rows[@]} )) || { err "Invalid number."; sleep 1; continue; }
        IFS='|' read -r p n m st <<< "${rows[$((v-1))]}"
        info "0 = unlimited"
        ask_num "Max simultaneous devices" "$m" 0 100 || { pause; continue; }
        if eg limit-set "$p" "$n" "$NUM"; then ok "Saved for $n."; else err "Could not save."; fi
        sleep 1
    done
}

main "$@"
