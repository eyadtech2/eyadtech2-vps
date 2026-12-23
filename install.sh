#!/bin/bash
# ============================================================================
#  EYAD TECH - VPN Manager (SSH / VLESS / VMess / Trojan / Shadowsocks / UDP Custom / SlowDNS / OpenVPN XOR)
#  Supported: Ubuntu 20.04 / 22.04 (Debian 10+ also works)
#  Usage    : bash <(curl -sL https://raw.githubusercontent.com/eyadtech2/eyadtech2-vps/main/install.sh)
#  After install, type:  menu
# ============================================================================

SCRIPT_URL="https://raw.githubusercontent.com/eyadtech2/eyadtech2-vps/main/install.sh"
SCRIPT_VERSION="v4.1"
SCRIPT_BUILD="v4.1"
# box padding counts characters, so a UTF-8 locale is required
[[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]] || export LC_ALL=C.UTF-8   # bump to force the auto-update on existing servers
OWNER_NAME="EYAD TECH"      # يظهر فـ خانة OWNER (بدّلو بـ t.me/اسمك إلا بغيتي)

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"   # cron has a short PATH

# ---------------------------- Colors ----------------------------------------
# Cyber-Slate palette: cyan / emerald / gold / coral.  256-colour when supported, 16 colours otherwise.
if [[ "$(locale charmap 2>/dev/null)" != "UTF-8" ]] && locale -a 2>/dev/null | grep -qiE '^c\.utf-?8$'; then export LC_ALL=C.UTF-8; fi
_ncol="$(tput colors 2>/dev/null)"; [[ "$_ncol" =~ ^[0-9]+$ ]] || _ncol=8
if (( _ncol >= 256 )); then
    HC=1
    R='\033[1;38;5;203m'; G='\033[1;38;5;84m';   Y='\033[38;5;214m';   B='\033[1;38;5;39m'
    M='\033[38;5;220m';   C='\033[38;5;45m';     W='\033[1;38;5;255m'; N='\033[0m'
    D='\033[38;5;248m';   BD='\033[38;5;244m';   BGC='\033[48;5;24m\033[1;38;5;255m'
    BG_OK='\033[48;5;22m\033[1;38;5;84m';  BG_BAD='\033[48;5;52m\033[1;38;5;210m'
    BG_WARN='\033[48;5;58m\033[1;38;5;220m'; BG_OFF='\033[48;5;238m\033[38;5;252m'
else
    HC=0
    R='\033[1;31m'; G='\033[1;32m'; Y='\033[1;33m'; B='\033[1;34m'
    M='\033[0;33m'; C='\033[1;36m'; W='\033[1;37m'; N='\033[0m'
    D='\033[0;37m'; BD='\033[0;37m'; BGC='\033[44m\033[1;37m'
    BG_OK='\033[42m\033[1;37m';  BG_BAD='\033[41m\033[1;37m'
    BG_WARN='\033[43m\033[0;30m'; BG_OFF='\033[47m\033[0;30m'
fi
unset _ncol
_UI_RE=$'\033\\[[0-9;]*m'                 # matches one colour sequence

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
QUOTA_DB="$APP_DIR/user_quotas.db"        # proto|name|max_gb|used_bytes  (0 = unlimited)

# proto -> local port / ws path (Nginx proxies these on 80/443)
PORT_VLESS=10001; PORT_VMESS=10002; PORT_TROJAN=10003; PORT_SS=10004
PORT_SSHWS=10005                           # local SSH-over-WebSocket bridge
PORT_REALITY=10006; PORT_XHTTP=10007       # VLESS Reality / XHTTP
HAP_INNER_PORT=8444                        # local TLS terminator behind the SNI router
XRAY_VERSION="v25.12.8"                    # same core as the Android client ("" = latest)
REALITY_ENV="$APP_DIR/reality.env"
REALITY_DEFAULT_SNI="www.microsoft.com"
HY_DIR="$APP_DIR/hysteria"
HY_BIN="$HY_DIR/hysteria"
HY_CONF="$HY_DIR/config.json"
HY_UNIT="/etc/systemd/system/eyad-hysteria.service"
HY_URL="https://github.com/apernet/hysteria/releases/download/v1.3.5/hysteria-linux-amd64"
HY_DEFAULT_PORT=5667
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
        *) err "Unsupported OS. Use Ubuntu 20.04/22.04/24.04 or Debian."; exit 1 ;;
    esac
}

STEP_N=0; STEP_T=0
run_step() {
    local msg="$1"; shift
    local -a fr=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    local i=0 pid rc tag="" cols room short live=0
    if (( STEP_T > 0 )); then STEP_N=$(( STEP_N + 1 )); tag="$(printf '[%02d/%02d] ' "$STEP_N" "$STEP_T")"; fi
    cols="$(ui_cols)"; room=$(( cols - ${#tag} - 12 )); short="$msg"
    (( ${#short} > room )) && short="${short:0:room-1}…"
    "$@" >>"$LOG_FILE" 2>&1 </dev/null &
    pid=$!
    trap 'kill "$pid" 2>/dev/null; printf "\n\n"; exit 130' INT
    if [[ -t 1 ]]; then
        live=1
        while kill -0 "$pid" 2>/dev/null; do
            printf '\r\033[K  %b%s%b %b%s%b%s' "$C" "${fr[i % 10]}" "$N" "$D" "$tag" "$N" "$short"
            if (( STEP_T > 0 )); then
                printf '\n\033[K  %s\r\033[1A' "$(ui_progress $(( STEP_N - 1 )) "$STEP_T")"
            fi
            i=$(( i + 1 )); sleep 0.1
        done
    fi
    wait "$pid"; rc=$?
    trap - INT
    (( live )) && printf '\r\033[J'
    if (( rc == 0 )); then
        printf '  %b✔%b %b%s%b%s %b%s%b\n' "$G" "$N" "$D" "$tag" "$N" "$(_ui_pad "$short" "$room")" "$G" "DONE" "$N"
    else
        printf '  %b✖%b %b%s%b%s %b%s%b\n' "$R" "$N" "$D" "$tag" "$N" "$(_ui_pad "$short" "$room")" "$R" "FAIL" "$N"
        ui_note "see $LOG_FILE"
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
    [[ -n "$d" ]] && pem_cert_active && return 0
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
    bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install ${XRAY_VERSION:+--version "$XRAY_VERSION"} \
        && [[ -x /usr/local/bin/xray ]]
}

# ----------------------------------------------------------------------------
#  Stability tuning (r2): kernel network stack + sshd keep-alive
# ----------------------------------------------------------------------------
setup_network_tuning() {
    local f="/etc/sysctl.d/99-eyad-bbr.conf" bbr=0 kv k
    modprobe tcp_bbr >/dev/null 2>&1 || true
    modprobe nf_conntrack >/dev/null 2>&1 || true
    grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null && bbr=1
    local -a keys=(
        net.core.somaxconn=65535 net.ipv4.tcp_max_syn_backlog=8192 net.ipv4.tcp_tw_reuse=1
        net.ipv4.tcp_keepalive_time=60 net.ipv4.tcp_keepalive_intvl=10 net.ipv4.tcp_keepalive_probes=6
        net.ipv4.tcp_fastopen=3 net.netfilter.nf_conntrack_max=262144
        net.core.rmem_max=33554432 net.core.wmem_max=33554432
        net.ipv4.udp_rmem_min=16384 net.ipv4.udp_wmem_min=16384 net.core.netdev_max_backlog=16384
    )
    (( bbr )) && keys+=(net.core.default_qdisc=fq net.ipv4.tcp_congestion_control=bbr)
    {
        echo "# EYAD TECH - network tuning (managed by the script)"
        for kv in "${keys[@]}"; do
            k="${kv%%=*}"
            [[ -e "/proc/sys/${k//.//}" ]] && echo "$k = ${kv#*=}"   # skip keys this VPS kernel lacks
        done
    } > "$f"
    mkdir -p /etc/modules-load.d
    (( bbr )) && echo "tcp_bbr" > /etc/modules-load.d/eyad-bbr.conf
    [[ -e /proc/sys/net/netfilter/nf_conntrack_max ]] && echo "nf_conntrack" > /etc/modules-load.d/eyad-conntrack.conf
    sysctl -e -p "$f" >/dev/null 2>&1 || true     # a refused key must not stop the install
    return 0
}

setup_swap() {   # Auto 2GB swap: only if no active swap and >5GB free root disk
    local avail_kb avail_gb
    if swapon --show 2>/dev/null | grep -q .; then return 0; fi
    if [[ -s /proc/swaps ]] && awk 'NR>1{found=1} END{exit !found}' /proc/swaps; then return 0; fi
    avail_kb="$(df -Pk / | awk 'NR==2{print $4}')"
    [[ "$avail_kb" =~ ^[0-9]+$ ]] || return 0
    avail_gb=$(( avail_kb / 1024 / 1024 ))
    (( avail_gb > 5 )) || { echo "Skipping swap: only ${avail_gb}GB free."; return 0; }
    [[ -f /swapfile ]] && { swapon /swapfile 2>/dev/null; return 0; }
    if command -v fallocate >/dev/null 2>&1 && fallocate -l 2G /swapfile 2>/dev/null; then :
    else dd if=/dev/zero of=/swapfile bs=1M count=2048 >/dev/null 2>&1 || return 1; fi
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null 2>&1 || { rm -f /swapfile; return 1; }
    swapon /swapfile || { rm -f /swapfile; return 1; }
    grep -q '^/swapfile ' /etc/fstab 2>/dev/null || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    if [[ -w /etc/sysctl.d ]]; then
        echo 'vm.swappiness=10' > /etc/sysctl.d/99-eyad-swap.conf
        sysctl -q vm.swappiness=10 2>/dev/null || true
    fi
    return 0
}

setup_time_sync() {   # Keep the clock NTP-synced (VMess/VLESS Reality need accurate time)
    if ! command -v timedatectl >/dev/null 2>&1; then return 0; fi
    if ! timedatectl show -p NTP 2>/dev/null | grep -q .; then
        ensure_pkg systemd-timesyncd || true
    fi
    timedatectl set-ntp true >/dev/null 2>&1
    systemctl enable --now systemd-timesyncd >/dev/null 2>&1 || true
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
    ssh_allow_forwarding || return 1
    sshd -t && { systemctl restart ssh 2>/dev/null || systemctl restart sshd; } || return 1
    configure_ssh_tuning
}

write_xray_config() {
    save_on_change_backup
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
  ],
  "routing": {
    "rules": [
      { "type": "field", "protocol": ["bittorrent"], "outboundTag": "blocked" }
    ]
  }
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
    save_on_change_backup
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
            if pem_cert_active; then
                echo "    ssl_certificate $HAP_PEM;"; echo "    ssl_certificate_key $HAP_PEM;"
            else
                echo "    ssl_certificate /etc/letsencrypt/live/$(get_domain)/fullchain.pem;"
                echo "    ssl_certificate_key /etc/letsencrypt/live/$(get_domain)/privkey.pem;"
            fi
            echo "    ssl_protocols TLSv1.2 TLSv1.3;"
        fi
        echo "    server_name $sn;"
        echo '    location ^~ /.well-known/acme-challenge/ { root /var/www/eyad-acme; default_type text/plain; }'
        # "/" : WebSocket upgrade -> SSH bridge (HTTP Injector / HTTP Custom payloads), else banner
        printf '    location / {\n        default_type text/plain;\n        if ($http_upgrade !~* "websocket") { return 200 "EYAD TECH\\n"; }\n        proxy_pass http://127.0.0.1:%s;\n        proxy_http_version 1.1;\n        proxy_set_header Upgrade $http_upgrade;\n        proxy_set_header Connection "upgrade";\n        proxy_set_header Host $host;\n        proxy_read_timeout 86400s;\n        proxy_send_timeout 86400s;\n        proxy_buffering off;\n    }\n' "$PORT_SSHWS"
        for p in "/vless:$PORT_VLESS" "/vmess:$PORT_VMESS" "/trojan:$PORT_TROJAN" "= /ssh-ws:$PORT_SSHWS" "= /ss:$PORT_SS"; do
            printf '    location %s {\n        proxy_pass http://127.0.0.1:%s;\n        proxy_http_version 1.1;\n        proxy_set_header Upgrade $http_upgrade;\n        proxy_set_header Connection "upgrade";\n        proxy_set_header Host $host;\n        proxy_set_header X-Real-IP $remote_addr;\n        proxy_set_header X-Forwarded-For $remote_addr;\n        proxy_set_header X-Eyad-Edge 1;\n        proxy_read_timeout 86400s;\n        proxy_send_timeout 86400s;\n        proxy_buffering off;\n    }\n' "${p%%:*}" "${p##*:}"
        done
        cat <<XEOF
    location /xhttp {
        proxy_pass http://127.0.0.1:$PORT_XHTTP;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$remote_addr;
        proxy_set_header X-Eyad-Edge 1;
        proxy_buffering off;
        proxy_request_buffering off;
        proxy_read_timeout 86400s;
        proxy_send_timeout 86400s;
        client_max_body_size 0;
    }
XEOF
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
    ui_phase "UPDATE" "Applying the new version"
    : >> "$LOG_FILE"; STEP_N=0; STEP_T=10
    run_step "Network tuning (BBR, limits)"    setup_network_tuning || true
    run_step "SSH keep-alive tuning"           configure_ssh_tuning || true
    run_step "Installing SSH WebSocket bridge" setup_ssh_ws  || { sleep 3; return 1; }
    run_step "Opening ports (UFW)"             setup_firewall || true
    run_step "SSH TCP forwarding"              ssh_allow_forwarding || true
    run_step "VLESS Reality + XHTTP"           xray_upgrade_inbounds || warn "VLESS inbounds not added (see $LOG_FILE)."
    run_step "Updating Nginx (80/8080/443...)" refresh_nginx || { warn "Nginx update failed. Last log lines:"; tail -5 "$LOG_FILE"; sleep 4; return 1; }
    run_step "Installing extra tools (limiter/stats/msg)" setup_v2_components || true
    run_step "BadVPN UDPGW (first build takes a few min)" udpgw_setup || true
    run_step "Hysteria v1.3.5"                 hy_auto || warn "Hysteria skipped (menu → 9)."
    STEP_T=0
    echo "$SCRIPT_BUILD" > "$APP_DIR/.version"
    echo; ok "Update done: SSH + all protocols on 80 / 443 / 8080 ..."
    sleep 2
}

setup_antitorrent_fw() {   # block well-known BitTorrent ports (keeps the VPS IP off abuse blocklists)
    command -v ufw >/dev/null 2>&1 || return 0
    local p
    for p in 6881:6889 6969 51413; do
        ufw deny "${p}/tcp" >/dev/null 2>&1
        ufw deny "${p}/udp" >/dev/null 2>&1
    done
}

setup_firewall() {
    local sp p
    sp="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; sp="${sp:-22}"
    ufw allow "${sp}/tcp"
    for p in 22 80 443 8080 10000 $NGINX_EXTRA_PORTS $TLS_EXTRA_PORTS; do ufw allow "${p}/tcp"; done
    ufw allow "$(hy_port)/udp"
    setup_antitorrent_fw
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
    eyad_hooks_install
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
        ui_title "DOMAIN REQUIRED  (SSL / TLS on 443)"
        ui_row "Point an ${Y}A record${N} to this server:"
        ui_val "$W" "$(get_ip)"
        ui_row "${D}Cloudflare: use \"DNS only\" (grey cloud) until SSL is issued${N}"
        ui_bot
        if [[ -n "$cur" ]]; then
            ui_in "Domain [$cur]" d || { err "No input."; exit 1; }
            d="${d:-$cur}"
        else
            ui_in "Domain (e.g. vpn.example.com)" d || { err "No input."; exit 1; }
        fi
        d="$(clean_domain "$d")"
        if cf_ask_token "$d"; then cf_main_record "$d"; cf_issue_origin_cert "$d"
        elif [[ -s "$CF_TOKEN_FILE" ]]; then cf_issue_origin_cert "$d"; fi
        if check_domain_dns "$d"; then INSTALL_DOMAIN="$d"; break; fi
        echo; warn "Fix the DNS record then try again (Ctrl+C to cancel)."
    done
    INSTALL_EMAIL=""
    echo
}

full_install() {
    clear
    ui_banner
    echo
    : > "$LOG_FILE"; STEP_N=0; STEP_T=20
    ui_phase "PHASE 1 · SYSTEM & KERNEL TUNING" "Swap, clock, packages"
    run_step "Swap (2GB, if needed)"                  setup_swap || true
    run_step "Time sync (NTP)"                         setup_time_sync || true
    run_step "Preparing (curl, dig)" pre_install_deps || return 1
    ask_install_domain
    [[ -n "$CF_ZONE" ]] && STEP_T=$(( STEP_T + 1 ))
    run_step "Updating system & installing packages" install_packages || return 1
    ui_phase "PHASE 2 · CORE & PROTOCOL ENGINES" "Xray, SSH, bridges, firewall"
    run_step "Installing Xray-core"                  install_xray     || return 1
    run_step "Configuring SSH (password login)"      configure_ssh    || return 1
    run_step "Network tuning (BBR, limits)"          setup_network_tuning || true
    run_step "Installing SSH WebSocket bridge"       setup_ssh_ws     || return 1
    run_step "Writing Xray config"                   write_xray_config|| return 1
    run_step "VLESS Reality + XHTTP"                 xray_upgrade_inbounds || warn "VLESS inbounds not added."
    run_step "Configuring firewall (UFW)"            setup_firewall   || return 1
    run_step "Fail2Ban (SSH protection)"              f2b_install || warn "Fail2Ban skipped - retry from menu → 11 → 2."
    run_step "BadVPN UDPGW (compiling)"              udpgw_setup || true
    run_step "Installing extra tools (limiter/stats/msg)" setup_v2_components || true
    ui_phase "PHASE 3 · SSL, SECURITY & AUTOMATION" "Certificate, extra engines, shortcut"
    if ! run_step "Nginx + SSL certificate" issue_ssl "$INSTALL_DOMAIN" "$INSTALL_EMAIL"; then
        if ! ssl_fail_hint; then warn "SSL step failed. Last log lines:"; tail -8 "$LOG_FILE"; fi
        warn "Retry later: menu → 10 (check ports 80/443 at your VPS provider)."
    fi
    fallback_active && warn "Let's Encrypt is not ready: a temporary certificate is active, retried every 15 minutes."
    if ! udp_available || ! udpc_installed; then
        run_step "UDP Custom (HTTP Custom)" udpc_auto_install || { warn "UDP Custom skipped - retry from menu → 6."; tail -n 5 "$LOG_FILE" | cut -c1-110 | sed 's/^/      /'; }
    fi
    if [[ -n "$INSTALL_DOMAIN" ]] && ! sdns_installed; then
        run_step "SlowDNS (dnstt, takes 1-3 min)" sdns_auto_install "$INSTALL_DOMAIN" && [[ -n "$CF_ZONE" ]] && { run_step "Cloudflare DNS records (SlowDNS)" cf_setup_slowdns "$(sdns_ns)" "$(sdns_nshost)" || warn "Add the SlowDNS records manually (shown below)."; }
        sdns_installed || { warn "SlowDNS skipped - retry from menu → 7."; tail -n 6 "$LOG_FILE" | cut -c1-110 | sed 's/^/      /'; }
    fi
    if [[ -c /dev/net/tun ]] && ! ovpn_installed; then
        run_step "OpenVPN XOR 1194 (UDP+TCP, auto)" ovpn_auto_xor_setup \
            || warn "OpenVPN XOR skipped - retry from menu → 8 → 1 (see $LOG_FILE)."
    fi
    run_step "Hysteria v1.3.5" hy_auto || warn "Hysteria skipped - retry from menu → 9."
    vps_init
    if ! run_step "Installing 'menu' shortcut + cron" install_shortcut; then
        warn "Shortcut not installed (check SCRIPT_URL). You can still run this script directly."
    fi
    STEP_T=0
    touch "$FLAG_FILE"; echo "$SCRIPT_BUILD" > "$APP_DIR/.version"
    echo; ui_progress 1 1 | sed 's/^/  /'; echo
    ok "Installation finished. Type ${W}menu${N} any time to open the panel."
    install_summary
    if [[ -t 0 ]] && confirm "Enter this VPS's provider, renewal price and expiry date now?"; then vps_menu; fi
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

_row() { ui_kv "$1" "$2"; }

mem_bar() {   # mem_bar <used_mb> <total_mb>
    local used="${1:-0}" total="${2:-1}" w="${3:-14}" pct f i on="" off="" col="$C"
    [[ "$used" =~ ^[0-9]+$ ]] || used=0
    [[ "$total" =~ ^[0-9]+$ ]] && (( total > 0 )) || total=1
    pct=$(( used * 100 / total )); (( pct > 100 )) && pct=100
    f=$(( pct * w / 100 ))
    for (( i = 0; i < w; i++ )); do if (( i < f )); then on+="█"; else off+="░"; fi; done
    (( pct >= 70 )) && col="$Y"
    (( pct >= 90 )) && col="$R"
    printf '%b%s%b%s%b %s%%' "$col" "$on" "$BD" "$off" "$N" "$pct"
}

svc_chip() {   # svc_chip <label> <optional 0|1> <unit> [unit...]   green = running
    local label="$1" opt="$2" u; shift 2
    for u in "$@"; do
        if systemctl is-active --quiet "$u" 2>/dev/null; then printf '%b●%b %s' "$G" "$N" "$label"; return; fi
    done
    if [[ "$opt" == 1 ]]; then printf '%b○ %s%b' "$BD" "$label" "$N"; else printf '%b○%b %s' "$R" "$N" "$label"; fi
}

draw_header() {
    clear
    local os ru rt up dom la1 la2 la3 cols bw ncol i=0 line="" vps vcol badge spec label opt units
    load_server_info
    os="$(. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")"
    read -r rt ru < <(free -m | awk '/^Mem:/{print $2, $3}')
    read -r la1 la2 la3 _ < /proc/loadavg
    up="$(uptime -p | sed 's/^up //; s/ weeks\?/w/; s/ days\?/d/; s/ hours\?/h/; s/ minutes\?/m/; s/,//g')"
    dom="$(get_domain)"; badge="$(tls_badge)"; [[ -z "$dom" ]] && dom="Not Set"
    cpu_fast
    cols="$(ui_cols)"; bw=$(( cols - 28 )); (( bw > 30 )) && bw=30; (( bw < 10 )) && bw=10

    ui_banner
    ui_title "SYSTEM & HOST"
    ui_row "${D}${os} · up ${up}${N}"
    if (( cols >= 56 )); then ui_row "${D}CPU${N} $(mem_bar "$CPU_PCT" 100 "$bw") ${D}load ${la1} ${la2} ${la3}${N}"
    else ui_row "${D}CPU${N} $(mem_bar "$CPU_PCT" 100 "$bw")"; ui_row "${D}    load ${la1} ${la2} ${la3}${N}"; fi
    ui_row "${D}RAM${N} $(mem_bar "$ru" "$rt" "$bw") ${D}${ru}/${rt} MB${N}"
    ui_kv "IP" "$SERVER_IP"
    ui_kv "DOMAIN" "$dom"
    ui_row "           ${badge}"
    ui_kv "ISP · CITY" "$SERVER_ISP · $SERVER_CITY"
    vps="$(vps_short)"; vcol="$BG_OK"
    if [[ "$vps" == *EXPIRED* ]]; then vcol="$BG_BAD"
    elif [[ "$vps" == "Not set"* ]]; then vcol="$BG_OFF"
    elif [[ "$vps" =~ (^|\ )([0-9]+)d\  ]] && (( BASH_REMATCH[2] < 7 )); then vcol="$BG_WARN"; fi
    ui_row "${D}VPS EXPIRY${N} ${vcol} ${vps} ${N}"
    ui_kv "OWNER" "$OWNER_NAME"

    ui_sec "ENGINES"
    ncol=2; (( cols >= 45 )) && ncol=3; (( cols >= 71 )) && ncol=5
    for spec in "SSH|0|ssh sshd" "SSH-WS|0|eyad-ws-ssh" "NGINX|0|nginx" "XRAY|0|xray" "HAPROXY|1|haproxy" \
                "UDP-CUSTOM|1|udp-custom udp_custom udpcustom" "SLOWDNS|1|eyad-slowdns" \
                "OPENVPN|1|eyad-openvpn@udp eyad-openvpn@tcp openvpn-server@eyad-udp openvpn-server@eyad-tcp" \
                "UDPGW|1|eyad-udpgw" "HYSTERIA|1|eyad-hysteria"; do
        IFS='|' read -r label opt units <<< "$spec"
        # shellcheck disable=SC2086
        line+="$(svc_chip "$label" "$opt" $units)$(printf '%*s' $(( 11 - ${#label} )) '')"
        i=$(( i + 1 ))
        if (( i % ncol == 0 )); then _ui_line "$line"; line=""; fi
    done
    [[ -n "$line" ]] && _ui_line "$line"

    ui_sec "ACCOUNTS"
    ui_row "${BGC} ONLINE $(count_online) ${N}"
    ui_row "${D}SSH${N} ${G}$(count_ssh)${N} · ${D}VMESS${N} ${G}$(count_xray vmess-ws)${N} · ${D}VLESS${N} ${G}$(count_xray vless-ws)${N} · ${D}TROJAN${N} ${G}$(count_xray trojan-ws)${N} · ${D}SS${N} ${G}$(count_xray ss-ws)${N}"
    ui_bot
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
    local proto="$1" id="$2" name="$3" l
    echo
    if [[ "$proto" == vless ]]; then
        while IFS= read -r l; do
            if [[ "$l" == vless://* ]]; then ui_val "$G" "$l"; else ui_val "$C" "$l"; fi
        done < <(vless_links_text "$id" "$name")
        return
    fi
    if tls_up; then
        pem_cert_active && warn "The 443 certificate is not publicly trusted: clients may need 'allow insecure'."
        ui_head "${proto^^} · TLS · 443"
        ui_val "$G" "$(make_link "$proto" "$id" "$name" tls)"
        echo
    else
        warn "Port 443 is NOT available (no SSL certificate, or HAProxy is down)."
        info "Fix: menu → 10 → 1, then menu → 11 → 9 → 2 (self-test)."
    fi
    if [[ "$proto" == "trojan" ]] && ! tls_up; then warn "Trojan needs TLS - the port-80 link below usually does NOT work in v2ray apps."; fi
    ui_head "${proto^^} · NON-TLS · 80"
    ui_val "$G" "$(make_link "$proto" "$id" "$name" none)"
}

# ============================================================================
#  XRAY USER MANAGEMENT (generic for vless / vmess / trojan / ss)
# ============================================================================
xray_edit() { ( flock -w 60 8 && _xray_edit "$@" ) 8>"$EG_LOCK"; }
_xray_edit() {   # xray_edit <jq args...> <filter>
    local tmp
    tmp="$(mktemp "$XRAY_CONF.XXXXXX")" || return 1
    if jq "$@" "$XRAY_CONF" 2>/dev/null | jq "$VLESS_SYNC" > "$tmp" 2>/dev/null && [[ -s "$tmp" ]]; then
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
    save_on_change_backup
    local proto="$1" label="$2" tag="${1}-ws" name days exp id email client
    ui_page "${label^^} MANAGER › CREATE USER"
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
    ask_gb || { pause; return; }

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
    eg quota-set "$proto" "$name" "$GB" || warn "Data cap not saved."

    echo
    ok "$label user created"
    echo -e "  ${Y}Username :${N} $name"
    echo -e "  ${Y}Secret   :${N} $id"
    echo -e "  ${Y}Expires  :${N} $exp"
    echo -e "  ${Y}Devices  :${N} $([[ $lim -gt 0 ]] && echo "$lim" || echo unlimited)"
    echo -e "  ${Y}Data cap :${N} $([[ $GB -gt 0 ]] && echo "$GB GB" || echo unlimited)"
    print_links "$proto" "$id" "$name"
    print_eyad_uri "$proto" "$name" "$id"
    pause
}

xray_delete() {   # proto label
    save_on_change_backup
    local proto="$1" label="$2" name
    ui_page "${label^^} MANAGER › DELETE USER"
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
    ui_thead "#" "Username" "Expires"
    while read -r email; do
        [[ -z "$email" ]] && continue
        name="${email%@*}"
        exp="$(grep -F "${proto}|${name}|" "$DB_FILE" 2>/dev/null | head -1 | cut -d'|' -f3)"
        n=$((n+1)); ui_trow "$n" "$name" "" "expires ${exp:--}"
    done < <(jq -r --arg t "$tag" '.inbounds[] | select(.tag==$t) | .settings.clients[].email' "$XRAY_CONF" 2>/dev/null)
    [[ $n -eq 0 ]] && ui_note "(no users)"
    echo
}

xray_list() {
    ui_page "${2^^} MANAGER › USERS"
    xray_list_inline "$1"; pause
}

xray_show() {
    local proto="$1" tag="${1}-ws" name id
    ui_page "${2^^} MANAGER › SHOW LINK"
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
    save_on_change_backup
    local d email
    ui_page "DOMAIN & SSL  ›  SET MAIN DOMAIN"
    if origin_active && [[ ! -s "$CF_TOKEN_FILE" && -z "$CF_TOKEN" ]]; then
        info "Cloudflare Origin certificate mode is ON: Certbot is not used."
        info "To use Let's Encrypt: rm $APP_DIR/.origin_cert && touch $APP_DIR/.no_origin_ca"
        pause; return
    fi
    ui_in "Domain (e.g. vpn.example.com)" d
    d="$(clean_domain "$d")"
    if cf_ask_token "$d"; then cf_main_record "$d"; fi
    if cf_issue_origin_cert "$d"; then pause; return; fi
    check_domain_dns "$d" || { pause; return; }
    email=""
    info "Updating Nginx and requesting certificate (may take a minute)..."
    if issue_ssl "$d" "$email" >>"$LOG_FILE" 2>&1; then
        if fallback_active; then echo; warn "Temporary certificate installed: Let's Encrypt is retried every 15 minutes."
        else echo; ok "SSL installed for $d  (auto-renew is handled by certbot)"; fi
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
        ui_opts "@PROTOCOLS & ACCOUNTS" "1:SSH Manager" "2:VMess Manager" "3:VLESS Manager" "4:Trojan Manager" "5:Shadowsocks" \
            "@TUNNEL & UDP ENGINES" "6:UDP Custom" "7:SlowDNS" "8:OpenVPN XOR" "9:Hysteria v1.3.5" \
            "@SYSTEM & PRO TOOLS" "10:Domain & SSL" "11:Server & Security" "12:PRO TOOLS"
        ui_select c
        case "$c" in
            1) ssh_menu ;;
            2) xray_menu vmess  "VMess" ;;
            3) xray_menu vless  "VLESS" ;;
            4) xray_menu trojan "Trojan" ;;
            5) xray_menu ss     "Shadowsocks" ;;
            6) udpc_menu ;;
            7) sdns_menu ;;
            8) ovpn_menu ;;
            9) hy_menu ;;
            10) domain_menu ;;
            11) server_menu ;;
            12) pro_menu ;;
            exit|x) clear; exit 0 ;;
            menu) ;;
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
        --debounce-backup) debounce_run; exit $? ;;
        --shutdown-backup) shutdown_backup; exit $? ;;
        --vps-check)       vps_check; exit 0 ;;
        --ssl-retry)       ssl_retry_run; exit $? ;;
        --online-count)    count_online; exit 0 ;;
        --vps-short)       vps_short; exit 0 ;;
        --account-card)    valid_name "$3" && account_card "$2" "$3" "$4"; exit $? ;;
        --ovpn-export)     ovpn_installed && ovpn_export >&2 && { ovpn_client_file udp; ovpn_client_file tcp; }; exit $? ;;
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
        while true; do
            ui_welcome
            ui_select first
            [[ "$first" == exit || "$first" == x ]] && exit 0
            [[ "$first" == 2 ]] || break
            pro_migrate_menu && { main_menu; return; }
            confirm "Restore did not finish. Back to the first screen?" || exit 1
        done
        full_install || { err "Installation failed. Check $LOG_FILE"; exit 1; }
    else
        if [[ "$0" != /usr/local/bin/menu ]]; then
            install_shortcut >/dev/null 2>&1    # refresh 'menu' with this (latest) version
        fi
        if [[ "$(cat "$APP_DIR/.version" 2>/dev/null)" != "$SCRIPT_BUILD" ]]; then
            eyad_hooks_install >>"$LOG_FILE" 2>&1
            upgrade_ssh_ws
        fi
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
    ui_thead "#" "Username" "Status"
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
        ui_trow "$n" "${u}${mark}" "$st" "expires $(ssh_exp_text "$u") · online $on · limit ${lim:--}"
    done < <(ssh_users)
    [[ $n -eq 0 ]] && ui_note "(none)"
    ui_note "* = protected account (not managed by this script)"
}
ssh_list_inline() { ssh_table all; echo; }



ssh_bulk() {
    save_on_change_backup
    local prefix cnt days lim i u p out="" f
    ui_page "SSH MANAGER › BULK CREATE"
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
    save_on_change_backup
    local u
    ui_page "SSH MANAGER › DELETE USER"
    ssh_list_inline
    ui_in "Username to delete" u
    valid_name "$u" || { err "Invalid name."; pause; return; }
    ssh_is_managed "$u" || { err "User not found or protected."; pause; return; }
    confirm "Delete '$u' permanently?" || { warn "Cancelled."; pause; return; }
    if eg delete ssh "$u"; then ok "User '$u' deleted."; else err "Delete failed."; fi
    pause
}

ssh_edit() {
    save_on_change_backup
    local u c p
    ui_page "SSH MANAGER › EDIT USER"
    ssh_list_inline
    ui_in "Username" u
    if ! { valid_name "$u" && ssh_is_managed "$u"; }; then err "User not found or protected."; pause; return; fi
    ui_opts "1:Change password" "2:Set expiry (days from today)" "3:Connection limit" "4:Lock / Unlock"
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
        menu) return ;;
        *) warn "Invalid option" ;;
    esac
    pause
}

ssh_renew() {
    save_on_change_backup
    local u d t base
    ui_page "SSH MANAGER › RENEW USER"
    ssh_list_inline
    ui_in "Username" u
    if ! { valid_name "$u" && ssh_is_managed "$u"; }; then err "User not found or protected."; pause; return; fi
    ask_num "Add days" 30 1 3650 || { pause; return; }
    d="$(ssh_exp_days "$u")"; t=$(( $(date +%s) / 86400 ))
    if [[ -z "$d" || "$d" == "-1" || "$d" -lt "$t" ]]; then base="$t"; else base="$d"; fi
    if chage -E "$(date -u -d "@$(( (base + NUM) * 86400 ))" +%F)" "$u" && eg restore ssh "$u"; then
        ok "New expiry: $(ssh_exp_text "$u") - account active, same password."
    else err "Renewal failed."; quota_hint ssh "$u"; fi
    pause
}

ssh_search() {
    local q
    ui_page "SSH MANAGER › SEARCH"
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
    ui_thead "#" "Username" "State"
    while IFS='|' read -r p name exp _; do
        [[ "$p" == "$proto" ]] || continue
        st="${state[$name]:-active}"
        [[ "$mode" == "all" || "$st" == "$mode" || ( "$mode" == suspended && ( "$st" == limit || "$st" == quota ) ) ]] || continue
        n=$((n+1)); ui_trow "$n" "$name" "$(eg_state_label "$st")" "expires $exp"
    done < "$DB_FILE"
    [[ $n -eq 0 ]] && ui_note "(none)"
    echo
}

xray_account_text() {  # proto secret name
    local proto="$1" id="$2" name="$3"
    echo "EYAD TECH - ${proto^^} account"
    echo "Username : $name"
    echo "Secret   : $id"
    echo "Host     : $(get_host)"
    if [[ "$proto" == vless ]]; then echo; vless_links_text "$id" "$name"
    else
        if tls_up; then echo; echo "TLS (443):"; make_link "$proto" "$id" "$name" tls; fi
        echo; echo "Non-TLS (80):"; make_link "$proto" "$id" "$name" none
    fi
    if [[ -s "$MSG_DIR/proto_${proto}.txt" ]]; then echo; cat "$MSG_DIR/proto_${proto}.txt"; fi
}

xray_conn_info() {   # proto label
    local proto="$1" path host
    case "$proto" in vless) path=/vless ;; vmess) path=/vmess ;; trojan) path=/trojan ;; ss) path=/ss ;; esac
    host="$(get_host)"
    ui_page "${2^^} MANAGER › CONNECTION"
    ui_title "WEBSOCKET"
    ui_kv "Address" "$host"
    ui_kv "Port TLS" "443$(tls_up || echo ' (needs SSL)')"
    ui_kv "Port plain" "80 8080 8880 2052 2082 2086 2095"
    ui_kv "Path" "$path"
    ui_kv "Host/SNI" "$host"
    [[ "$proto" == "ss" ]] && ui_kv "Method" "$SS_METHOD"
    [[ "$proto" == "vmess" ]] && ui_kv "AlterId" "0 · security auto"
    [[ "$proto" == "vless" ]] && ui_kv "Encryption" "none"
    if [[ "$proto" == vless ]]; then
        ui_sec "XHTTP"
        ui_row "path ${W}/xhttp${N} on 443 / 80"
        ui_sec "REALITY"
        ui_kv "Address" "$(get_ip):443"
        ui_kv "SNI" "$(reality_get REALITY_SNI)"
        ui_kv "Flow" "xtls-rprx-vision"
        ui_kv "PublicKey" "$(reality_get REALITY_PUBLIC_KEY)"
        ui_kv "ShortId" "$(reality_get REALITY_SHORT_ID)"
    fi
    ui_bot
    pause
}

xray_edit_user() {   # proto label
    local proto="$1" label="$2" tag="${1}-ws" name email c today cur base exp id
    ui_page "${label^^} MANAGER › EDIT USER"
    xray_status_list "$proto" "$label" all
    ui_in "Username" name
    valid_name "$name" || { err "Invalid name."; pause; return; }
    email="${name}@${proto}"
    grep -q "^${proto}|${name}|" "$DB_FILE" || xray_user_exists "$tag" "$email" || { err "User not found."; pause; return; }
    ui_opts "1:Extend validity (add days)" "2:Regenerate secret"
    ui_select c
    case "$c" in
        1) ask_num "Add days" 30 1 3650 || { pause; return; }
           today="$(date +%F)"
           cur="$(grep "^${proto}|${name}|" "$DB_FILE" 2>/dev/null | head -1 | cut -d'|' -f3)"
           if [[ -z "$cur" || "$cur" < "$today" ]]; then base="$today"; else base="$cur"; fi
           exp="$(date -d "$base +${NUM} days" +%F)"
           sed -i "/^${proto}|${name}|/d" "$DB_FILE"; echo "${proto}|${name}|${exp}|expired" >> "$DB_FILE"
           backup_mark_dirty
           if eg restore "$proto" "$name"; then ok "New expiry: $exp - account active, same config."
           else err "Expiry saved ($exp) but the account could not be re-activated."; quota_hint "$proto" "$name"; fi ;;
        2) xray_user_exists "$tag" "$email" || { err "Renew / resume the account first."; pause; return; }
           case "$proto" in
               vless|vmess) id="$(cat /proc/sys/kernel/random/uuid)" ;;
               *)           id="$(tr -d '-' < /proc/sys/kernel/random/uuid)" ;;
           esac
           if xray_edit --arg t "$tag" --arg e "$email" --arg id "$id" \
                '(.inbounds[] | select(.tag==$t) | .settings.clients[] | select(.email==$e)) |= (if has("id") then .id=$id else .password=$id end)' \
              && restart_xray; then
               backup_mark_dirty
               ok "Secret regenerated (old links stop working)."; print_links "$proto" "$id" "$name"
           else err "Failed."; fi ;;
        menu) return ;;
        *) warn "Invalid option" ;;
    esac
    pause
}

xray_suspend() {     # proto label  (toggle suspend / resume)
    save_on_change_backup
    local proto="$1" label="$2" name
    ui_page "${label^^} MANAGER › SUSPEND"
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
    ui_page "${2^^} MANAGER › TRAFFIC"
    if ! xray_stats_enabled; then
        warn "Traffic stats are not enabled yet."
        confirm "Enable now (restarts Xray)?" && xray_enable_stats || { pause; return; }
    fi
    raw="$(eg traffic-json 2>/dev/null)"
    if [[ -z "$raw" ]]; then err "Could not read stats from Xray (is it running?)."; pause; return; fi
    ui_thead "#" "User" "Up/Down"
    while read -r email; do
        [[ -z "$email" ]] && continue
        up="$(jq -r --arg n "user>>>${email}>>>traffic>>>uplink"   '[.stat[]? | select(.name==$n) | (.value // 0 | tonumber)] | add // 0' <<<"$raw")"
        dn="$(jq -r --arg n "user>>>${email}>>>traffic>>>downlink" '[.stat[]? | select(.name==$n) | (.value // 0 | tonumber)] | add // 0' <<<"$raw")"
        tu=$((tu+up)); td=$((td+dn))
        ui_trow "•" "${email%@*}" "" "up $(mb "$up") · down $(mb "$dn")"
    done < <(jq -r --arg t "$tag" '.inbounds[] | select(.tag==$t) | .settings.clients[].email' "$XRAY_CONF")
    ui_rule; ui_trow "Σ" "TOTAL" "" "up $(mb "$tu") · down $(mb "$td")"
    echo
    confirm "Reset all counters?" && eg traffic-reset && ok "Counters reset."
    pause
}

xray_export_account() {   # proto label
    local proto="$1" tag="${1}-ws" name id txt f link
    ui_page "${2^^} MANAGER › EXPORT"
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
        [[ "$proto" == vless ]] && reality_up && link="$(link_reality "$id" "$name")"
        if ensure_pkg qrencode; then qrencode -t ansiutf8 "$link"; else warn "qrencode not available."; fi
    fi
    pause
}

xray_export_all() {   # proto label
    local proto="$1" tag="${1}-ws" email name id out="" f n=0
    ui_page "${2^^} MANAGER › EXPORT ALL"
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
    save_on_change_backup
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
    save_on_change_backup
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
    if origin_active; then info "Cloudflare Origin certificate: nothing to renew (option 10 shows its expiry)."; pause; return; fi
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
    for s in xray nginx haproxy ssh eyad-ws-ssh eyad-udpgw eyad-hysteria eyadtech-limiter fail2ban ufw cron certbot.timer; do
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
        ui_thead "UID" "User" "State"
        awk -F: '$3==0 || ($3>=1000 && $1!="nobody"){print $1, $3}' /etc/passwd | while read -r u id; do
            ui_trow "$id" "$u" "$(passwd -S "$u" 2>/dev/null | awk '{print ($2=="L")?"locked":"open"}')" "$(id -nG "$u" | tr ' ' ',')"
        done
        echo; ui_opts "1:Lock user" "2:Unlock user" "3:Add to sudo" "4:Remove from sudo"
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
            menu) return ;;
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
        ui_trow "$((i+1))" "$(basename "$f")" "" "$(du -h "$f" | cut -f1) · $(date -r "$f" '+%F %H:%M')"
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
    ui_opts "1:Everything" "2:Xray + database only" "3:SSH accounts only"
    if [[ -n "${EYAD_RESTORE_SCOPE:-}" ]]; then scope="$EYAD_RESTORE_SCOPE"; else ui_select scope; fi
    [[ "$scope" =~ ^[123]$ ]] || { warn "Cancelled."; rm -rf "$st"; pause; return; }
    warn "This overwrites current settings. A safety backup of the current state is made first."
    [[ -n "${EYAD_RESTORE_YES:-}" ]] || confirm "Continue with restore?" || { warn "Cancelled."; rm -rf "$st"; pause; return; }
    create_backup full "${EYAD_RESTORE_PASS:-}" >/dev/null 2>&1 && info "Safety backup: $BACKUP_LAST"
    local vps_local; vps_local="$(vps_keep_local)"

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
    [[ "$scope" != 3 ]] && { xray_upgrade_inbounds >>"$LOG_FILE" 2>&1 || warn "VLESS Reality / XHTTP not added."; }
    [[ "$scope" == 1 ]] && haproxy_apply >>"$LOG_FILE" 2>&1
    [[ "$scope" == 1 ]] && ovpn_restore
    [[ "$scope" != 3 ]] && vps_after_restore "$vps_local"
    backup_mark_dirty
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
    ui_opts "1:Daily 03:00" "2:Weekly (Sunday 03:00)" "3:Off" "4:Set copies to keep"
    ui_select c
    case "$c" in
        1) echo '0 3 * * * root /usr/local/bin/menu --backup >/dev/null 2>&1' > /etc/cron.d/eyadtech-backup; ok "Daily backup enabled (unencrypted, root-only folder)." ;;
        2) echo '0 3 * * 0 root /usr/local/bin/menu --backup >/dev/null 2>&1' > /etc/cron.d/eyadtech-backup; ok "Weekly backup enabled." ;;
        3) rm -f /etc/cron.d/eyadtech-backup; ok "Scheduled backups off." ;;
        4) ask_num "Copies to keep" 7 1 100 || { pause; return; }; k="$NUM"
           mkdir -p "$APP_DIR"; echo "KEEP=$k" > "$APP_DIR/backup.conf"; backup_prune; ok "Keeping the newest $k backups." ;;
        menu) return ;;
        *) warn "Invalid option" ;;
    esac
    pause
}

backup_manage() {
    local c
    ui_page "Manage old backups"
    backup_list || { pause; return; }
    echo; ui_opts "1:Delete one" "2:Delete all older than the newest $(backup_keep)"
    ui_select c
    [[ "$c" == menu ]] && return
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
    hy_installed && [[ "$1" == "$(hy_port)" ]] && return 0
    ovpn_installed && [[ "$1" == "$(ovpn_port udp)" || "$1" == "$(ovpn_port tcp)" ]] && return 0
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
    ui_opts "1:System" "2:SSH" "3:Xray" "4:Nginx error log"
    ui_select src
    [[ "$src" == menu ]] && return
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
    ui_opts "1:System" "2:SSH" "3:Xray" "4:Nginx"
    ui_select src
    [[ "$src" == menu ]] && return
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
    ui_opts "1:Xray" "2:Nginx" "3:SSH" "4:SSH-WS bridge" "5:All EYAD services"
    ui_select c
    case "$c" in
        1) s="xray" ;; 2) s="nginx" ;; 3) s="ssh" ;; 4) s="eyad-ws-ssh" ;;
        5) s="xray nginx haproxy eyad-ws-ssh eyad-udpgw eyad-hysteria eyadtech-limiter eyadtech-tgbot" ;;
        menu) return ;;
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
    ui_opts "1:start" "2:stop" "3:restart" "4:enable" "5:disable" "6:status"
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
    echo -e "  ${BD}╭──────────── Server Message ────────────${N}"
    sed 's/^/  │ /' "$1"
    echo -e "  ${BD}╰────────────────────────────────────────${N}"
}


msg_set_user() {
    local u
    ui_page "Per-account SSH message"
    ssh_list_inline
    ui_in "Username" u
    if ! { valid_name "$u" && ssh_is_managed "$u"; }; then err "User not found or protected."; pause; return; fi
    ui_opts "1:Set / edit message" "2:Remove message" "3:Turn on" "4:Turn off (no message for this user)"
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
        menu) return ;;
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
        echo -e "  ${BD}╭──────────── received banner ───────────${N}"; sed 's/^/  │ /' <<<"$out"
        echo -e "  ${BD}╰────────────────────────────────────────${N}"; ok "The server sends this message."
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
    ui_opts "1:VMess" "2:VLESS" "3:Trojan" "4:Shadowsocks"
    ui_in "Protocol" p
    case "$p" in 1) p=vmess ;; 2) p=vless ;; 3) p=trojan ;; 4) p=ss ;; menu) return ;; *) warn "Invalid option"; pause; return ;; esac
    ui_opts "1:Set / edit" "2:Delete"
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
#    ui_opts "1:Label" ...   framed option list (2 columns / 1 on narrow terminals)
#    ui_select VAR / ui_in "Label" VAR   styled prompts
#    ui_top / ui_sep / ui_bot / ui_row   frame pieces
#    ok / err / warn / info              SUCCESS green, ERROR red, WARNING yellow, INFO blue
#    confirm "Question?" / pause
# ============================================================================
ok()   { _ui_wrap "  ${G}✔${N} " "    " $(( $(ui_cols) - 4 )) "${G}SUCCESS${N} $*"; }
err()  { _ui_wrap "  ${R}✖${N} " "    " $(( $(ui_cols) - 4 )) "${R}ERROR${N} $*"; }
warn() { _ui_wrap "  ${Y}▲${N} " "    " $(( $(ui_cols) - 4 )) "${Y}WARNING${N} $*"; }
info() { _ui_wrap "  ${C}●${N} " "    " $(( $(ui_cols) - 4 )) "${C}INFO${N} $*"; }

_ui_strip() {   # -> _UI_PLAIN  (text without colour sequences)
    local s="$1"
    while [[ $s =~ $_UI_RE ]]; do s="${s//"${BASH_REMATCH[0]}"/}"; done
    _UI_PLAIN="$s"
}
_ui_pad() { local n=$(( $2 - ${#1} )); (( n < 0 )) && n=0; printf '%s%*s' "$1" "$n" ''; }   # character-aware padding
_ui_wrap() {   # <first prefix> <next prefix> <width> <text>   word wrap; words are never cut
    local first="$1" next="$2" room="$3" s word rest line="" len=0 wl carry="" start=""
    printf -v s '%b' "$4"
    _ui_strip "$s"
    if (( ${#_UI_PLAIN} <= room )); then printf '%b%s\033[0m\n' "$first" "$s"; return; fi
    local -a words=()
    read -ra words <<< "$s"
    for word in "${words[@]}"; do
        _ui_strip "$word"; wl=${#_UI_PLAIN}
        if (( len > 0 && len + 1 + wl > room )); then
            printf '%b%s%s\033[0m\n' "$first" "$start" "$line"
            first="$next"; start="$carry"; line=""; len=0
        fi
        if (( len > 0 )); then line+=" $word"; len=$(( len + 1 + wl )); else line="$word"; len=$wl; fi
        rest="$word"
        while [[ $rest =~ $_UI_RE ]]; do
            if [[ "${BASH_REMATCH[0]}" == $'\033[0m' ]]; then carry=""; else carry+="${BASH_REMATCH[0]}"; fi
            rest="${rest#*"${BASH_REMATCH[0]}"}"
        done
    done
    printf '%b%s%s\033[0m\n' "$first" "$start" "$line"
}
ui_note()  { _ui_wrap "  " "  " $(( $(ui_cols) - 2 )) "${D}$*${N}"; }
ui_title() { ui_top; ui_row "${B}$*${N}"; ui_sep; }
ui_sec()   { ui_sep; ui_row "${B}$*${N}"; }
ui_head()  { printf '  %b▌%b %b%s%b\n' "$C" "$N" "$W" "$1" "$N"; }
ui_pill() {   # ui_pill <state>
    local s="${1,,}" col="$BG_OFF"
    case "$s" in
        active|verified|running) col="$BG_OK" ;;
        expired|stopped)         col="$BG_BAD" ;;
        locked|suspended|over-limit|limit|quota) col="$BG_WARN" ;;
    esac
    printf '%b %s %b' "$col" "${s^^}" "$N"
}
ui_thead() {   # <#> <name heading> <right heading>
    printf '  %b%-3s %s %s%b\n' "$W" "$1" "$(_ui_pad "$2" $(( $(ui_cols) - 19 )))" "$3" "$N"
    ui_rule
}
ui_trow() {    # <number> <name> <state or empty> <detail>   long names are never cut
    local w=$(( $(ui_cols) - 19 )) pill=""
    [[ -n "$3" ]] && pill="$(ui_pill "$3")"
    if (( ${#2} <= w )); then printf '  %b%-3s%b %b%s%b %s\n' "$C" "$1" "$N" "$W" "$(_ui_pad "$2" "$w")" "$N" "$pill"
    else
        printf '  %b%-3s%b\n' "$C" "$1" "$N"
        ui_val "$W" "$2"
        [[ -n "$pill" ]] && printf '      %s\n' "$pill"
    fi
    _ui_wrap "      " "      " $(( $(ui_cols) - 6 )) "${D}$4${N}"
}
ui_progress() {   # <done> <total>
    local d="$1" t="$2" w pct f i on="" off=""
    (( t > 0 )) || t=1
    (( d > t )) && d=$t
    (( d < 0 )) && d=0
    w=$(( $(ui_cols) - 11 )); (( w > 50 )) && w=50
    pct=$(( d * 100 / t )); f=$(( d * w / t ))
    for (( i = 0; i < w; i++ )); do if (( i < f )); then on+="█"; else off+="░"; fi; done
    printf '%b[%b%s%b%s%b]%b %3d%%' "$BD" "$C" "$on" "$BD" "$off" "$BD" "$N" "$pct"
}
ui_phase() { echo; printf '  %b %s %b\n' "$BGC" "$1" "$N"; ui_note "$2"; }
tls_badge() {
    if [[ -z "$(get_domain)" ]] || ! has_tls; then printf '%b NO TLS %b' "$BG_BAD" "$N"
    elif fallback_active; then printf '%b TEMP CERT %b' "$BG_WARN" "$N"
    elif ! tls_up; then printf '%b TLS DOWN %b' "$BG_BAD" "$N"
    elif origin_active; then printf '%b ORIGIN TLS %b' "$BG_OK" "$N"
    else printf '%b TLS OK %b' "$BG_OK" "$N"; fi
}
ui_welcome() {   # first-boot hero card
    local os
    os="$(. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")"
    clear
    ui_banner
    ui_title "WELCOME TO THE VPN MANAGER"
    ui_row "${BGC} ${SCRIPT_VERSION} ${N}"
    ui_kv "OS" "${os:-unknown}"
    ui_kv "Kernel" "$(uname -r)"
    ui_kv "Arch" "$(uname -m)"
    ui_bot
    ui_top
    ui_row "${C}[1]${N} ${W}Fresh Zero-Touch Installation${N}"
    ui_row "${D}Set up every protocol on this server${N}"
    ui_bot
    ui_top
    ui_row "${C}[2]${N} ${W}Migrate & Restore from Encrypted Backup${N}"
    ui_row "${D}Move from another VPS with a .enc file or token${N}"
    ui_bot
}
install_summary() {
    echo; ui_head "INSTALL SUMMARY"
    if udpc_installed; then
        ui_title "UDP CUSTOM · client format"
        ui_val "$G" "${INSTALL_DOMAIN}:1-65535@user:pass"
        ui_bot
    fi
    if sdns_installed; then
        sdns_records_box "$(sdns_ns)" "$(sdns_nshost)"
        ui_title "SLOWDNS PUBLIC KEY (menu → 7)"
        ui_val "$G" "$(sdns_pub)"
        ui_bot
    fi
    if hy_installed; then
        ui_title "HYSTERIA v1 (menu → 9)"
        ui_kv "UDP port" "$(hy_port)"
        ui_kv "Obfs" "$(hy_obfs)"
        ui_bot
    fi
    if reality_up; then
        ui_title "VLESS REALITY"
        ui_kv "SNI" "$(reality_get REALITY_SNI)"
        ui_kv "PublicKey" "$(reality_get REALITY_PUBLIC_KEY)"
        ui_kv "ShortId" "$(reality_get REALITY_SHORT_ID)"
        ui_bot
    fi
    if ovpn_installed; then
        ui_title "OPENVPN XOR (menu → 8 → 2)"
        ui_kv "Ports" "$(ovpn_port udp)/udp · $(ovpn_port tcp)/tcp"
        ui_val "$G" "$(ovpn_client_file udp)"
        ui_val "$G" "$(ovpn_client_file tcp)"
        ui_bot
    fi
}
ui_cols() {
    local c=""
    { c="$(stty size </dev/tty)"; c="${c##* }"; } 2>/dev/null     # real terminal width, even inside $( )
    [[ "$c" =~ ^[0-9]+$ ]] && (( c > 0 )) || c="${COLUMNS:-}"
    [[ "$c" =~ ^[0-9]+$ ]] && (( c > 0 )) || c="$(tput cols 2>/dev/null)"
    [[ "$c" =~ ^[0-9]+$ ]] || c=60
    (( c > 84 )) && c=84
    (( c < 36 )) && c=36
    echo "$c"
}
_ui_dash() { local n="$1" s; (( n < 1 )) && return; printf -v s '%*s' "$n" ''; printf '%s' "${s// /─}"; }
ui_hr()   { _ui_dash $(( $(ui_cols) - 4 )); }
ui_rule() { printf "  %b%s%b\n" "$BD" "$(ui_hr)" "$N"; }
ui_top()  { printf "  %b╭%s╮%b\n" "$BD" "$(ui_hr)" "$N"; }
ui_sep()  { printf "  %b├%s┤%b\n" "$BD" "$(ui_hr)" "$N"; }
ui_bot()  { printf "  %b╰%s╯%b\n" "$BD" "$(ui_hr)" "$N"; }
_ui_line() {   # _ui_line <text>   one closed box row; the text must already fit (ui_cols - 6)
    local s cols pad
    printf -v s '%b' "$1"
    cols="$(ui_cols)"; _ui_strip "$s"
    pad=$(( cols - 6 - ${#_UI_PLAIN} )); (( pad < 0 )) && pad=0
    # the column jump keeps the right border in place even with double-width characters (emoji)
    printf '  %b│%b %s\033[0m%*s\033[%dG %b│%b\n' "$BD" "$N" "$s" "$pad" '' $(( cols - 1 )) "$BD" "$N"
}
_ui_fold() {   # <width> <text>   word wrap to lines of at most <width>; only over-long words are split
    local room="$1" s word line="" len=0 wl carry="" start="" rest head
    printf -v s '%b' "$2"
    _ui_strip "$s"
    if (( ${#_UI_PLAIN} <= room )); then printf '%s\n' "$s"; return; fi
    local -a words=()
    read -ra words <<< "$s"
    for word in "${words[@]}"; do
        _ui_strip "$word"; wl=${#_UI_PLAIN}
        if (( len > 0 && len + 1 + wl > room )); then
            printf '%s%s\033[0m\n' "$start" "$line"; start="$carry"; line=""; len=0
        fi
        if (( wl > room )); then    # a path or key longer than the box (colours dropped for this word)
            head="$_UI_PLAIN"
            while (( ${#head} > room )); do printf '%s%s\033[0m\n' "$start" "${head:0:room}"; head="${head:room}"; done
            word="$head"; wl=${#head}
        fi
        if (( len > 0 )); then line+=" $word"; len=$(( len + 1 + wl )); else line="$word"; len=$wl; fi
        rest="$word"
        while [[ $rest =~ $_UI_RE ]]; do
            if [[ "${BASH_REMATCH[0]}" == $'\033[0m' ]]; then carry=""; else carry+="${BASH_REMATCH[0]}"; fi
            rest="${rest#*"${BASH_REMATCH[0]}"}"
        done
    done
    printf '%s%s\033[0m\n' "$start" "$line"
}
ui_row()  {
    local l
    while IFS= read -r l; do _ui_line "${l//\\/\\\\}"; done < <(_ui_fold $(( $(ui_cols) - 6 )) "$*")
}

ui_gradient() {   # ui_gradient "plain text"  -> per-letter gradient (256 colours) or plain cyan
    local t="$1" i n=${#1} k
    local -a pal=(33 39 45 44 43 49 48 84)
    if (( HC == 1 && n > 0 )); then
        for (( i = 0; i < n; i++ )); do
            k=$(( i * ${#pal[@]} / n ))
            printf '\033[1;38;5;%sm%s' "${pal[$k]}" "${t:i:1}"
        done
        printf '\033[0m'
    else
        printf '%b%s%b' "$C" "$t" "$N"
    fi
}

_ui_boxline() {   # _ui_boxline "<plain text>" "<coloured text>"   centred line inside the banner box
    local plain="$1" colored="$2" iw lp rp
    iw=$(( $(ui_cols) - 4 )); lp=$(( (iw - ${#plain}) / 2 )); (( lp < 0 )) && lp=0
    rp=$(( iw - ${#plain} - lp )); (( rp < 0 )) && rp=0
    printf "  %b│%b%*s%b%*s%b│%b\n" "$BD" "$N" "$lp" "" "$colored" "$rp" "" "$BD" "$N"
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
    local iw row blank bar item line=""
    iw=$(( $(ui_cols) - 4 )); printf -v blank '%33s' ''
    printf "  %b╭%s╮%b\n" "$BD" "$(_ui_dash "$iw")" "$N"
    if (( iw >= 33 )) && [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then
        while IFS= read -r row; do _ui_boxline "$blank" "$(ui_gradient "$row")"; done < <(_ui_logo)
    else
        _ui_boxline "E Y A D   T E C H" "$(ui_gradient "E Y A D   T E C H")"
    fi
    bar="$(_ui_dash $(( iw - 4 )))"; bar="${bar//─/▀}"
    _ui_boxline "$bar" "$(ui_gradient "$bar")"
    for item in "SSH" "XRAY REALITY/XHTTP" "HYSTERIA" "OPENVPN XOR" "SLOWDNS" "UDP"; do
        if [[ -n "$line" ]] && (( ${#line} + 3 + ${#item} > iw - 2 )); then
            _ui_boxline "$line" "${D}${line}${N}"; line=""
        fi
        line+="${line:+ · }$item"
    done
    _ui_boxline "$line" "${D}${line}${N}"
    printf "  %b╰%s╯%b\n" "$BD" "$(_ui_dash "$iw")" "$N"
}

ui_page() {   # ui_page "SECTION › PAGE"
    local dom ip title="$1" crumb; dom="$(get_domain)"; [[ -z "$dom" ]] && dom="not set"
    ip="$(get_ip)"
    clear
    ui_top
    ui_row "${D}IP${N} ${W}${ip}${N}"
    ui_row "${D}DOMAIN${N} ${W}${dom}${N} $(tls_badge)"
    ui_bot
    crumb="EYAD TECH"
    title="${title//  ›  / › }"
    [[ "$title" != "EYAD TECH" ]] && crumb+=" › ${title^^}"
    _ui_wrap "  ${C}▌${N} " "  ${C}▌${N} " $(( $(ui_cols) - 4 )) "${W}${crumb}${N}"
    ui_rule
}
draw_header_mini() { ui_page "EYAD TECH"; }   # kept for old call sites

ui_opts() {   # ui_opts "@SECTION" "1:Create user" "2:Delete user" ...
    local cols inner half lw item k l cell left="" i=0 two=0 first w
    cols="$(ui_cols)"; inner=$(( cols - 6 ))
    half=$(( (inner - 2) / 2 )); lw=$(( half - 6 )); (( cols >= 56 )) && two=1
    _ui_flush() { [[ -n "$left" ]] && _ui_line "$left"; left=""; i=0; }
    ui_top
    for item in "$@"; do
        if [[ "$item" == @* ]]; then
            _ui_flush; ui_row "${B}${item#@}${N}"; continue
        fi
        k="${item%%:*}"; l="${item#*:}"
        if (( ! two || ${#l} > lw )); then
            _ui_flush
            first="${C}$(printf '%3s' "$k")${N} ${BD}▸${N} "
            while IFS= read -r w; do _ui_line "${first}${w}"; first="      "; done < <(_ui_fold $(( inner - 6 )) "$l")
            continue
        fi
        cell="${C}$(printf '%3s' "$k")${N} ${BD}▸${N} $(_ui_pad "$l" "$lw")"
        if (( i % 2 == 0 )); then left="$cell"; else _ui_line "${left}  ${cell}"; left=""; fi
        i=$((i+1))
    done
    _ui_flush
    unset -f _ui_flush
    ui_bot
}

ui_select() {   # "menu" = back in every submenu, "exit" / "x" = shell (main menu only)
    read -rp "$(printf '%b' "  ${C}❯${N} ${W}Select${N} ${BD}›${N} ")" "$1" || { echo; exit 0; }   # input closed
    local _v="${!1}"
    _v="${_v//[[:space:]]/}"
    case "${_v,,}" in menu|exit|x) _v="${_v,,}" ;; esac
    printf -v "$1" '%s' "$_v"
}
ui_in() {     # ui_in "Label" VAR     (locals are prefixed so they never shadow VAR)
    local __ui_p="  ${C}›${N} $1 ${BD}❯${N} "
    _ui_strip "$(printf '%b' "$__ui_p")"
    if (( ${#_UI_PLAIN} + 12 > $(ui_cols) )); then
        _ui_wrap "  ${C}›${N} " "    " $(( $(ui_cols) - 4 )) "$1" >&2
        __ui_p="  ${C}❯${N} "
    fi
    read -rp "$(printf '%b' "$__ui_p")" "$2"
}

confirm() {
    local a
    _ui_wrap "  ${Y}?${N} " "    " $(( $(ui_cols) - 4 )) "$1" >&2
    read -rp "$(printf '%b' "    ${D}[y/N]${N} ${BD}❯${N} ")" a
    [[ "${a,,}" == "y" || "${a,,}" == "yes" ]]
}
pause() { echo; read -rp "$(printf '%b' "  ${D}↵ Press ENTER to continue${N} ")" _; }

ui_rowr() {   # user text, printed literally
    local l w=$(( $(ui_cols) - 6 )) t="${*//$'\t'/    }"
    while IFS= read -r l; do _ui_line "${l//\\/\\\\}"; done < <(printf '%s\n' "$t" | fold -s -w "$w")
}
ui_kv() {     # ui_kv <label> <value>    a value that does not fit goes on its own clean line
    local v="${2//\\/\\\\}" cols; cols="$(ui_cols)"
    if (( ${#2} + 19 <= cols )); then
        _ui_line "${D}$(_ui_pad "$1" 10)${N} ${BD}›${N} ${W}${v}${N}"
    else
        _ui_line "${D}$1${N} ${BD}›${N}"
        if (( ${#2} + 8 <= cols )); then _ui_line "  ${W}${v}${N}"
        elif [[ "$2" == *" "* ]]; then ui_row "${W}$2${N}"      # plain text wraps inside the box
        else ui_val "$W" "$2"; fi                              # keys / links stay copy-ready
    fi
}
ui_val()  { printf '%b%s%b\n' "$1" "$2" "$N"; }   # copy-ready: no border, no indent

# ============================================================================
#  HAProxy front on 443 / 8443
#     TLS + WebSocket (VLESS / VMess / Trojan / SS / SSH-WS)  and  SSH over SSL
#     certbot only issues the certificate (webroot) - it never edits Nginx.
# ============================================================================
HAP_PEM="/etc/haproxy/certs/eyad.pem"
HAP_CFG="/etc/haproxy/haproxy.cfg"


build_haproxy_pem() {
    local d live; d="$(get_domain)"; live="/etc/letsencrypt/live/$d"
    if origin_active && [[ ! -s "$HAP_PEM" && -s "$APP_DIR/origin.pem" ]]; then      # restored server
        pem_install "$APP_DIR/origin.pem" /dev/null
    fi
    origin_active && [[ -f "$HAP_PEM" ]] && { pem_perms; return 0; }   # Origin mode: eyad.pem is the source of truth
    if fallback_active; then
        [[ -s "$HAP_PEM" ]] || ssl_selfsigned_pem "$d" || return 1
        pem_perms; return 0
    fi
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
rm -f /etc/eyadtech/.fallback_cert /etc/cron.d/eyadtech-ssl-retry
systemctl reload haproxy 2>/dev/null
exit 0
HOOKEOF
    chmod +x /etc/letsencrypt/renewal-hooks/deploy/eyad-haproxy.sh
}

write_haproxy_cfg() {   # -> $HAP_CFG.new
    save_on_change_backup
    local sp v6=0 p rsni=""
    sp="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; sp="${sp:-22}"
    [[ -e /proc/net/if_inet6 ]] && v6=1
    jq -e '.inbounds[] | select(.tag=="vless-reality")' "$XRAY_CONF" >/dev/null 2>&1 && rsni="$(reality_get REALITY_SNI)"
    valid_domain "$rsni" || rsni=""
    if [[ -f "$HAP_CFG" && ! -f "$HAP_CFG.orig" ]]; then cp -a "$HAP_CFG" "$HAP_CFG.orig"; fi
    {
        echo "# generated by EYAD TECH - do not edit by hand"
        echo "global"
        echo "    maxconn 40000"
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
        # front router: reads the SNI only, never decrypts
        echo "frontend ft_sni"
        for p in 443 $TLS_EXTRA_PORTS; do
            echo "    bind 0.0.0.0:$p"
            [[ $v6 -eq 1 ]] && echo "    bind :::$p v6only"
        done
        echo "    tcp-request inspect-delay 3s"
        echo "    tcp-request content accept if { req.ssl_hello_type 1 }"
        [[ -n "$rsni" ]] && echo "    use_backend bk_reality if { req.ssl_sni -i $rsni }"
        echo "    default_backend bk_tls"
        if [[ -n "$rsni" ]]; then
            echo "backend bk_reality"
            echo "    server xray 127.0.0.1:$PORT_REALITY send-proxy"
        fi
        echo "backend bk_tls"
        echo "    server local 127.0.0.1:$HAP_INNER_PORT send-proxy-v2"
        echo "frontend ft_tls"
        echo "    bind 127.0.0.1:$HAP_INNER_PORT ssl crt $HAP_PEM accept-proxy"
        echo "    tcp-request inspect-delay 2s"
        echo "    tcp-request content accept if { req.payload(0,4) -m str SSH- }"
        echo "    tcp-request content accept if HTTP"
        echo "    use_backend bk_ssh if { req.payload(0,4) -m str SSH- }"
        echo "    use_backend bk_http if HTTP"
        echo "    default_backend bk_ssh"
        echo "backend bk_http"
        echo "    server nginx 127.0.0.1:8081 send-proxy"
        echo "backend bk_ssh"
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
    save_on_change_backup
    local d="$1" email="$2" prev
    if origin_active; then      # Origin mode: switch the domain with the Origin certificate, never Certbot
        if { [[ -s "$HAP_PEM" || -s "$APP_DIR/origin.pem" ]] && build_haproxy_pem \
               && openssl x509 -noout -checkhost "$d" -in "$HAP_PEM" 2>/dev/null | grep -q 'does match'; } \
           || cf_issue_origin_cert "$d"; then
            write_nginx_conf "$d" && echo "$d" > "$DOMAIN_FILE" && { haproxy_apply; return $?; }
            return 1
        fi
        if [[ -f "$APP_DIR/origin.pem" ]]; then      # our own Origin certificate does not fit this domain
            rm -f "$APP_DIR/.origin_cert" "$APP_DIR/origin.pem"
            issue_ssl "$d" "$email"; return $?
        fi
        echo "Origin certificate mode is ON: Certbot is skipped (delete $APP_DIR/.origin_cert to use Let's Encrypt)"; return 1
    fi
    local -a mail_opt=(--register-unsafely-without-email)
    [[ -n "$email" ]] && mail_opt=(-m "$email")
    prev="$(get_domain)"
    mkdir -p /var/www/eyad-acme
    # a valid certificate for this exact domain already exists (e.g. earlier attempts): reuse it, no new request
    if [[ -s "/etc/letsencrypt/live/$d/fullchain.pem" ]] \
       && openssl x509 -checkend 604800 -noout -in "/etc/letsencrypt/live/$d/fullchain.pem" >/dev/null 2>&1; then
        write_nginx_conf "$d" && echo "$d" > "$DOMAIN_FILE" && { ssl_retry_off; haproxy_apply; return $?; }
    fi
    if write_nginx_conf "$d" &&
       certbot certonly --webroot -w /var/www/eyad-acme --cert-name "$d" -d "$d" \
           --non-interactive --agree-tos "${mail_opt[@]}"; then
        echo "$d" > "$DOMAIN_FILE"; ssl_retry_off
        certbot reconfigure --cert-name "$d" --authenticator webroot --installer none \
            --webroot-path /var/www/eyad-acme --non-interactive >/dev/null 2>&1 || true
        haproxy_apply
        return $?
    fi
    if [[ -n "$prev" && -f "/etc/letsencrypt/live/$prev/fullchain.pem" ]]; then
        write_nginx_conf "$prev"; haproxy_apply
        return 1                 # a working trusted certificate stays in place
    fi
    echo "Certbot failed: installing a temporary certificate, retrying every 15 minutes"
    ssl_fallback_cert "$d"
}

reissue_all() {   # Nginx server_name + one certificate for main + extra domains
    save_on_change_backup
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
    ssl_retry_off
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
    for spec in xray nginx ssh eyad-ws-ssh eyadtech-limiter eyad-udpgw; do
        if systemctl is-active --quiet "$spec" 2>/dev/null; then echo -e "  ${G}[OK]${N}   service $spec"
        else echo -e "  ${R}[FAIL]${N} service $spec"; bad=$((bad+1)); fi
    done
    if has_tls; then
        echo -e "  ${G}[OK]${N}   certificate: $(openssl x509 -enddate -noout -in "$(pem_cert_active && echo "$HAP_PEM" || echo "/etc/letsencrypt/live/$(get_domain)/cert.pem")" 2>/dev/null | sed 's/notAfter=/expires /')"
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
        echo -e "  ${Y}[--]${N}   no SSL certificate yet (443 is closed)  -> menu > 10 > 1"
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
    ui_page "SERVER & SECURITY  ›  SELF-TEST"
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
    backup_mark_dirty
}
ssh_acc_pass()    { grep "^${1}|" "$SSH_ACC_DB" 2>/dev/null | head -1 | cut -d'|' -f3-; }
ssh_acc_created() { grep "^${1}|" "$SSH_ACC_DB" 2>/dev/null | head -1 | cut -d'|' -f2; }
ssh_acc_forget()  { [[ -f "$SSH_ACC_DB" ]] && sed -i "/^${1}|/d" "$SSH_ACC_DB"; return 0; }

ssh_add_user() {     # user pass days limit
    save_on_change_backup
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

ssh_formats() {     # ssh_formats <user> <pass>  -> prints verified blocks, sets FMT_WS/FMT_SSL/FMT_UDP
    local u="$1" p="$2" dom host r1 r2 l
    dom="$(get_domain)"; host="${dom:-$(get_ip)}"
    FMT_WS="${host}:80@${u}:${p}"; FMT_SSL="${host}:443@${u}:${p}"; FMT_UDP=""; FMT_SDNS=""
    [[ -z "$dom" ]] && warn "No domain configured - the server IP is used (SSL needs a domain)."
    info "Verifying the connection paths on this server..."
    r1="$(ws_probe 127.0.0.1 80 plain "$host" /)"
    r2="$(ssl_ssh_probe 127.0.0.1 443 "$host" send)"
    echo
    ui_top
    if [[ "$r1" == OK* ]]; then ui_row "${W}SSH WS · 80${N} $(ui_pill verified)"
    else ui_row "${W}SSH WS · 80${N} ${BG_BAD} NOT WORKING ${N} ${r1}"; fi
    ui_val "$G" "$FMT_WS"
    ui_sep
    if [[ "$r2" == OK* ]]; then ui_row "${W}SSL · 443${N} $(ui_pill verified)"
    else ui_row "${W}SSL · 443${N} ${BG_BAD} NOT WORKING ${N} ${r2}"; ui_row "${Y}fix: menu → 10 → 7, then 11 → 9 → 2${N}"; fi
    ui_val "$G" "$FMT_SSL"
    ui_sep
    if udp_available; then
        FMT_UDP="${host}:1-65535@${u}:${p}"
        ui_row "${W}UDP CUSTOM${N} $(ui_pill active)"
        ui_val "$G" "$FMT_UDP"
        ui_row "${D}1-65535 is a port range for the client, not a list of open ports.${N}"
    else
        ui_row "${W}UDP CUSTOM${N} ${BG_OFF} NOT INSTALLED ${N}"
        ui_row "${D}Install it from the main menu → 6.${N}"
    fi
    ui_sep
    if sdns_available; then
        FMT_SDNS="NS: $(sdns_ns)"$'\n'"KEY: $(sdns_pub)"$'\n'"USER: ${u}"$'\n'"PASS: ${p}"
        ui_row "${W}SLOWDNS${N} $(ui_pill active)"
        while IFS= read -r l; do ui_val "$G" "$l"; done <<<"$FMT_SDNS"
    elif sdns_installed; then
        ui_row "${W}SLOWDNS${N} $(ui_pill stopped) menu → 7 → 3"
    else
        ui_row "${W}SLOWDNS${N} ${BG_OFF} NOT INSTALLED ${N} menu → 7"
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
        mo+=("5:Copy ALL")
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
            menu|"") return ;;
            *) warn "Invalid option" ;;
        esac
    done
}

ssh_create() {
    local u p days lim
    ui_page "SSH MANAGER › CREATE USER"
    ui_in "Username" u
    valid_name "$u" || { err "Invalid name (3-32 chars: letters, numbers, _ -)"; pause; return; }
    id "$u" &>/dev/null && { err "User already exists on the system."; pause; return; }
    ui_in "Password (empty = random)" p
    [[ -z "$p" ]] && p="$(rand_pass)"
    ask_num "Days valid" 30 1 3650 || { pause; return; }; days="$NUM"
    info "0 = unlimited devices"
    ask_num "Max simultaneous devices" 1 0 100 || { pause; return; }; lim="$NUM"
    ask_gb || { pause; return; }
    ssh_add_user "$u" "$p" "$days" "$lim" || { err "Failed to create the account."; pause; return; }
    eg quota-set ssh "$u" "$GB" || warn "Data cap not saved."
    echo; ok "SSH account created"
    ui_top
    ui_kv "Username" "$u"
    ui_kv "Password" "$p"
    ui_kv "Expires" "$(ssh_exp_text "$u")"
    ui_kv "Max conn" "$([[ $lim -gt 0 ]] && echo "$lim" || echo unlimited)"
    ui_kv "Data cap" "$([[ $GB -gt 0 ]] && echo "$GB GB" || echo unlimited)"
    ui_bot
    echo
    ssh_formats "$u" "$p"
    print_eyad_uri ssh "$u" "$p"
    ssh_copy_menu
}

ssh_account_details() {
    local u p lim card host
    ui_page "SSH  ›  ACCOUNT DETAILS"
    ssh_list_inline
    ui_in "Username" u
    if ! { valid_name "$u" && id "$u" &>/dev/null; }; then err "User not found."; pause; return; fi
    p="$(ssh_acc_pass "$u")"; lim="$(ssh_limit_get "$u")"
    ui_top
    ui_kv "Username" "$u"
    ui_kv "Created" "$(ssh_acc_created "$u")"
    ui_kv "Expires" "$(ssh_exp_text "$u") ($(ssh_is_expired "$u" && echo expired || echo active))"
    ui_kv "Limit" "${lim:-unlimited}"
    ui_kv "Online" "$(ssh_online "$u")"
    ui_bot
    if [[ -z "$p" ]]; then
        echo; warn "Password not stored. Set one: SSH → 4 → 1."
        pause; return
    fi
    host="$(get_host)"
    FMT_WS="${host}:80@${u}:${p}"; FMT_SSL="${host}:443@${u}:${p}"; FMT_UDP=""; FMT_SDNS=""
    udp_available && FMT_UDP="${host}:1-65535@${u}:${p}"
    sdns_available && FMT_SDNS="NS: $(sdns_ns)"$'\n'"KEY: $(sdns_pub)"$'\n'"USER: ${u}"$'\n'"PASS: ${p}"
    echo
    ui_top
    if [[ "$(ws_probe 127.0.0.1 80 plain "$host" /)" == OK* ]]; then ui_row "${W}SSH WS · 80${N} $(ui_pill verified)"
    else ui_row "${W}SSH WS · 80${N} ${BG_BAD} NOT WORKING ${N}"; fi
    if [[ "$(ssl_ssh_probe 127.0.0.1 443 "$host" send)" == OK* ]]; then ui_row "${W}SSL · 443${N} $(ui_pill verified)"
    else ui_row "${W}SSL · 443${N} ${BG_BAD} NOT WORKING ${N}"; fi
    ui_bot; echo
    card="$(client_card "$u" "$p")"
    ui_val "$G" "$card"
    printf '\033]52;c;%s\a' "$(printf '%s' "$card" | base64 -w0)"   # clipboard, where supported
    echo
    ssh_copy_menu
}

ssh_conn_info() {
    local port host
    host="$(get_host)"
    port="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config)"; port="${port:-22}"
    ui_title "SSH CONNECTION"
    ui_kv "Host" "$host"
    ui_kv "Direct" "$port"
    ui_kv "WebSocket" "80 · 8080"
    ui_kv "SSL/TLS" "443 · 8443"
    ui_sec "PAYLOAD (HTTP Injector / Custom)"
    ui_val "$G" "GET / HTTP/1.1[crlf]Host: ${host}[crlf]Upgrade: websocket[crlf][crlf]"
    echo
    ui_val "$G" "GET /ssh-ws HTTP/1.1[crlf]Host: ${host}[crlf]Upgrade: websocket[crlf]Connection: Upgrade[crlf][crlf]"
    ui_sep
    if tls_up; then
        ui_row "${G}●${N} 443 SSL/TLS (SNI = ${host}) → SSH directly, no payload needed"
        ui_row "${G}●${N} 443 SSL/TLS + payload above also works"
    else
        ui_row "${Y}▲ Port 443 is closed: no SSL certificate yet (menu → 10 → 1)${N}"
    fi
    ui_bot
}


udp_menu() {
    local c
    while true; do
        ui_page "SSH  ›  UDP"
        ui_top
        if udp_available; then ui_row "${G}●${N} UDP Custom service: ${W}${UDP_SVC}${N} (active)"
        else ui_row "${Y}○${N} UDP Custom (DOMAIN:1-65535@user:pass): ${Y}not installed${N}"
             ui_row "  Install it from the main menu → 6."; fi
        if systemctl is-active --quiet eyad-udpgw 2>/dev/null; then ui_row "${G}●${N} UDPGW: ${W}127.0.0.1:7300 / 7200 / 7100${N} (active)"
        else ui_row "${Y}○${N} UDPGW (UDP over SSH): not running"; fi
        ui_bot; echo
        ui_opts "1:Install / start UDPGW" "2:Stop & remove UDPGW"
        ui_select c
        case "$c" in
            1) if udpgw_setup; then ok "UDPGW running on 127.0.0.1:7300, 7200, 7100."; else err "UDPGW setup failed."; fi; pause ;;
            2) confirm "Stop and remove UDPGW?" && { systemctl disable --now eyad-udpgw >/dev/null 2>&1; rm -f /etc/systemd/system/eyad-udpgw.service; systemctl daemon-reload; ok "Removed."; }; pause ;;
            menu) return ;;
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
    local code line part esc
    code="${MSG_COLOR_ANSI[$(msg_color_idx "$1")]}"
    while IFS= read -r line || [[ -n "$line" ]]; do
        while IFS= read -r part; do
            esc="${part//\\/\\\\}"
            _ui_line "\033[${code}m${esc}\033[0m"
        done < <(printf '%s\n' "${line//$'\t'/    }" | fold -s -w $(( $(ui_cols) - 6 )))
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
        _ui_line "${G}$(printf '%3s' "$((i+1))")${N}${Y} ›${N} \033[${MSG_COLOR_ANSI[$i]}m${MSG_COLOR_NAMES[$i]}\033[0m"
    done
    ui_bot; echo
    ui_select n
    [[ "$n" == menu ]] && return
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
        ui_opts "1:Replace the whole message" "2:Edit one line" "3:Add a line" "4:Delete a line"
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
            menu) return ;;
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
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}


msg_edit_entry() {
    local c
    ui_page "SERVER MESSAGE  ›  EDIT MESSAGE"
    ui_opts "1:Global message (all SSH accounts)" "2:A single account" "3:Notes for VMess / VLESS / Trojan / SS"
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
    local l
    ui_page "SERVER MESSAGE  ›  PREVIEW"
    info "SAVED message (state: $([[ -f "$MSG_DIR/global_on" ]] && echo ENABLED || echo DISABLED))"
    if [[ -s "$MSG_DIR/ssh_raw.txt" ]]; then ui_top; ui_row "${W}color: $(msg_saved_color)${N}"; ui_sep; msg_paint "$(msg_saved_color)" "$MSG_DIR/ssh_raw.txt"; ui_bot
    else warn "No saved message yet."; fi
    if [[ -s "$MSG_DIR/draft.txt" ]]; then echo; info "UNSAVED draft:"; msg_draft_preview; fi
    if [[ -s "$MSG_DIR/ssh_default.txt" ]]; then
        echo; info "Exact text sent to the app (HTML tags are rendered by HTTP Custom):"
        ui_top; while IFS= read -r l || [[ -n "$l" ]]; do ui_rowr "$l"; done < "$MSG_DIR/ssh_default.txt"; ui_bot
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
        ui_opts "1:CREATE NEW MESSAGE" "2:EDIT MESSAGE" "3:CHANGE COLORS" "4:PREVIEW MESSAGE" "5:SAVE MESSAGE" "6:DELETE MESSAGE" "7:ENABLE / DISABLE"
        ui_select c
        case "$c" in
            1) msg_create_new ;;
            2) msg_edit_entry ;;
            3) msg_colors_entry ;;
            4) msg_preview ;;
            5) msg_save; pause ;;
            6) msg_delete ;;
            7) msg_toggle ;;
            menu) return ;;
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
        ui_opts "1:Create user" "2:Bulk create" "3:Delete user" "4:Edit user" "5:Renew user" "6:List all" "7:Active" "8:Expired" "9:Online now" "10:Search" "11:Connection info" "12:Account details" "13:UDP / UDPGW"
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
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

xray_menu() {   # proto label
    local proto="$1" label="$2" c T
    T="${label^^}"
    while true; do
        ui_page "$T MANAGER"
        local -a extra=()
        [[ "$proto" == vless ]] && extra=("12:Reality SNI / keys")
        ui_opts "1:Create user" "2:Delete user" "3:List users" "4:Active / Expired" "5:Edit (renew / secret)" "6:Suspend / Resume" "7:Show link" "8:Export account" "9:Export all" "10:Connection settings" "11:Traffic usage" "${extra[@]}"
        ui_select c
        case "$c" in
            1) xray_create "$proto" "$label" ;;
            2) xray_delete "$proto" "$label" ;;
            3) ui_page "$T MANAGER › USERS"; xray_status_list "$proto" "$label" all; pause ;;
            4) ui_page "$T MANAGER › ACTIVE"; xray_status_list "$proto" "$label" active
               ui_page "$T MANAGER › EXPIRED"; xray_status_list "$proto" "$label" expired; pause ;;
            5) xray_edit_user "$proto" "$label" ;;
            6) xray_suspend "$proto" "$label" ;;
            7) xray_show "$proto" "$label" ;;
            8) xray_export_account "$proto" "$label" ;;
            9) xray_export_all "$proto" "$label" ;;
            10) xray_conn_info "$proto" "$label" ;;
            11) xray_traffic "$proto" "$label" ;;
            12) if [[ "$proto" == vless ]]; then reality_menu; else warn "Invalid option"; sleep 1; fi ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

domain_menu() {
    local c
    while true; do
        ui_page "DOMAIN & SSL"
        ui_opts "1:Set main domain + SSL" "2:Add extra domain" "3:Remove extra domain" "4:List domains" "5:Check DNS records" "6:Verify domain → server" "7:Install / re-issue SSL" "8:Renew SSL now" "9:Auto-renew" "10:Certificate expiry" "11:Check HTTPS"
        ui_select c
        case "$c" in
            1) domain_setup ;; 2) dm_add ;; 3) dm_remove ;; 4) dm_list ;;
            5) dm_dns ;; 6) dm_verify ;; 7) dm_install ;; 8) dm_renew ;;
            9) dm_auto ;; 10) dm_expiry ;; 11) dm_https ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

monitor_menu() {
    local c
    while true; do
        ui_page "SYSTEM MONITOR"
        ui_opts "1:Overview" "2:Network traffic" "3:Running services" "4:Active connections" "5:Speed test" "6:Live monitor"
        ui_select c
        case "$c" in
            1) mon_overview ;; 2) mon_network ;; 3) mon_services ;;
            4) mon_connections ;; 5) mon_speed ;; 6) mon_live ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

security_menu() {
    local c
    while true; do
        ui_page "SECURITY & FAIL2BAN"
        ui_opts "1:Protection status" "2:Failed login attempts" "3:SSH login history" "4:Suspicious attempts" "5:Fail2Ban" "6:Security updates" "7:Open ports" "8:Users & permissions" "9:Update Ubuntu packages"
        ui_select c
        case "$c" in
            1) sec_status ;; 2) sec_failed ;; 3) sec_history ;; 4) sec_suspicious ;;
            5) sec_f2b ;; 6) sec_updates ;; 7) sec_ports ;; 8) sec_users ;; 9) tools_update ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

sec_f2b() {
    local c ip mr bt
    while true; do
        ui_page "SECURITY  ›  FAIL2BAN"
        ui_top; ui_row "${Y}Status${N} : ${W}$(systemctl is-active fail2ban 2>/dev/null || echo 'not installed')${N}"; ui_bot; echo
        ui_opts "1:Install / enable (SSH jail)" "2:Status + banned IPs" "3:Unban IP" "4:Ban IP" "5:Change maxretry / bantime" "6:Disable"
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
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

backup_menu() {
    local c
    while true; do
        ui_page "BACKUP & RESTORE"
        ui_opts "1:Backup everything" "2:Backup database only" "3:Restore" "4:List backups" "5:Download" "6:Schedule / retention" "7:Manage old backups"
        ui_select c
        case "$c" in
            1) backup_create_ui full ;; 2) backup_create_ui db ;; 3) backup_restore ;;
            4) ui_page "BACKUP & RESTORE  ›  LIST"; backup_list; pause ;;
            5) backup_download ;; 6) backup_schedule ;; 7) backup_manage ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

firewall_menu() {
    local c
    while true; do
        ui_page "FIREWALL"
        ui_opts "1:Status" "2:Rules (numbered)" "3:Open port" "4:Close port" "5:Allow IP" "6:Block IP" "7:Delete rule" "8:Enable / Disable" "9:Listening ports"
        ui_select c
        case "$c" in
            1) ui_page "FIREWALL  ›  STATUS"; ufw status verbose | sed 's/^/  /'; pause ;;
            2) ui_page "FIREWALL  ›  RULES"; ufw status numbered | sed 's/^/  /'; pause ;;
            3) fw_open ;; 4) fw_close ;; 5) fw_ip allow ;; 6) fw_ip deny ;;
            7) fw_delete ;; 8) fw_toggle ;; 9) sec_ports ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

logs_menu() {
    local c
    while true; do
        ui_page "LOGS"
        ui_opts "1:System logs" "2:SSH logs" "3:Authentication logs" "4:Service errors" "5:Search in logs" "6:Recent events" "7:Live logs" "8:Xray logs" "9:Nginx error log" "10:Installer log"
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
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# ----------------------------- LIVE ONLINE & KICK ---------------------------
live_ssh_list() {   # lines: pid|user|source
    local pid user ip
    ps -eo pid=,args= 2>/dev/null |
    sed -nE 's/^ *([0-9]+) +sshd(-session)?: ([A-Za-z0-9_-]+)(@[^ ]+)? *$/\1 \3/p' |
    while read -r pid user; do
        [[ "$user" == root ]] && continue
        ip="$(ss -Htnp state established 2>/dev/null | grep -E "pid=${pid}," | head -1 | awk '{print $4}')"
        ip="${ip%:*}"; ip="${ip#\[}"; ip="${ip%\]}"; ip="${ip#::ffff:}"
        case "$ip" in
            "") ip="unknown" ;;
            127.*|::1) ip="local (WS / SSL tunnel)" ;;
        esac
        echo "${pid}|${user}|${ip}"
    done
}

live_xray_list() {  # lines: name@proto|ip,ip   (accepted connections of the last 2 minutes)
    local log=/var/log/xray/access.log cut
    [[ -r "$log" ]] || return 0
    cut="$(date -d '-2 min' '+%Y/%m/%d %H:%M:%S')"
    tail -n 4000 "$log" | awk -v c="$cut" '
        ($1" "$2)>=c && / accepted .*email: / {
            u=$NF; ip=""
            for (i=3; i<NF; i++) if ($i=="from") { ip=$(i+1); break }
            sub(/^(tcp|udp):/, "", ip); sub(/:[0-9]+$/, "", ip)
            if (!((u,ip) in seen)) { seen[u,ip]=1; ips[u]=ips[u] (ips[u]=="" ? "" : ",") ip }
        }
        END { for (u in ips) print u "|" ips[u] }' | sort
}

live_kick_xray() {  # live_kick_xray <name@proto>
    local name="${1%@*}" proto="${1##*@}" c
    echo
    ui_opts "1:Disconnect now (restarts Xray, all users reconnect)" "2:Block account (until resumed)"
    ui_select c
    case "$c" in
        1) if xray -test -config "$XRAY_CONF" >>"$LOG_FILE" 2>&1 || /usr/local/bin/xray -test -config "$XRAY_CONF" >>"$LOG_FILE" 2>&1; then
               if systemctl restart xray; then ok "Xray restarted: $1 disconnected (it can reconnect)."; else err "Restart failed."; fi
           else err "Xray config test failed - not restarting."; fi ;;
        2) if eg suspend "$proto" "$name" suspended; then ok "$1 blocked. Resume: ${proto^^} manager → 6."; else err "Failed."; fi ;;
        *) return 1 ;;
    esac
    return 0
}

live_online_menu() {
    local v n i pid user ip email
    local -a ssh_rows=() x_rows=()
    while true; do
        mapfile -t ssh_rows < <(live_ssh_list)
        mapfile -t x_rows < <(live_xray_list)
        ui_page "SERVER & SECURITY  ›  LIVE ONLINE"
        n=0
        ui_title "SSH SESSIONS (${#ssh_rows[@]})"
        for i in "${!ssh_rows[@]}"; do
            IFS='|' read -r pid user ip <<< "${ssh_rows[$i]}"
            n=$(( n + 1 ))
            ui_row "${C}${n}${N} ${BD}▸${N} ${W}${user}${N}  ${D}pid ${pid} · ${ip}${N}"
        done
        (( ${#ssh_rows[@]} )) || ui_row "${D}none${N}"
        ui_sec "XRAY USERS, last 2 min (${#x_rows[@]})"
        for i in "${!x_rows[@]}"; do
            IFS='|' read -r email ip <<< "${x_rows[$i]}"
            n=$(( n + 1 ))
            ui_row "${C}${n}${N} ${BD}▸${N} ${W}${email}${N}  ${D}${ip}${N}"
        done
        (( ${#x_rows[@]} )) || ui_row "${D}none${N}"
        ui_bot; echo
        ui_in "Number to kick (ENTER = refresh)" v
        [[ "${v,,}" == menu ]] && return
        [[ -z "$v" ]] && continue
        [[ "$v" =~ ^[0-9]{1,4}$ ]] && (( 10#$v >= 1 && 10#$v <= n )) || { err "Invalid number."; sleep 1; continue; }
        v=$(( 10#$v ))
        if (( v <= ${#ssh_rows[@]} )); then
            IFS='|' read -r pid user ip <<< "${ssh_rows[$((v-1))]}"
            confirm "Kick SSH session of $user (pid $pid)?" || continue
            # the PID must still be that user's sshd (it may have been reused)
            if ps -o args= -p "$pid" 2>/dev/null | grep -qE "^sshd(-session)?: ${user}(@| |$)"; then
                if kill -KILL "$pid" 2>/dev/null; then ok "Disconnected $user."; else err "Could not kill pid $pid."; fi
            else warn "That session already ended."; fi
        else
            IFS='|' read -r email ip <<< "${x_rows[$((v - 1 - ${#ssh_rows[@]}))]}"
            live_kick_xray "$email" || continue
        fi
        pause
    done
}

server_restart_menu() {
    local c
    ui_page "SERVER & SECURITY  ›  RESTART SERVICES"
    ui_opts "1:Restart panel services" "2:Manage system services"
    ui_select c
    case "$c" in 1) tools_restart ;; 2) tools_services ;; esac
}

server_health_menu() {
    local c
    while true; do
        ui_page "SERVER & SECURITY  ›  HEALTH & SELF-TEST"
        ui_opts "1:Server health" "2:End-to-end self-test" "3:Check ports" "4:Check DNS" "5:Check SSL"
        ui_select c
        case "$c" in
            1) tools_health ;; 2) tools_selftest ;; 3) tools_ports ;; 4) tools_dns ;; 5) tools_ssl ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

server_report_menu() {
    local c
    ui_page "SERVER & SECURITY  ›  REPORT & CLEAN"
    ui_opts "1:Generate server report" "2:Clean temp files"
    ui_select c
    case "$c" in 1) tools_report ;; 2) tools_clean ;; esac
}

server_menu() {
    local c
    while true; do
        ui_page "SERVER & SECURITY"
        ui_opts "1:System Monitor" "2:Security & Fail2Ban" "3:Firewall (UFW)" "4:Logs" "5:Server Message" "6:Powered-By Banner" \
            "7:Live Online & Kick" "8:Restart Services" "9:Health & Self-Test" "10:Server Report & Clean" "11:Auto-Open on Login"
        ui_select c
        case "$c" in
            1) monitor_menu ;;
            2) security_menu ;;
            3) firewall_menu ;;
            4) logs_menu ;;
            5) msg_menu ;;
            6) brand_menu ;;
            7) live_online_menu ;;
            8) server_restart_menu ;;
            9) server_health_menu ;;
            10) server_report_menu ;;
            11) tools_autostart ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

brand_menu() {
    local c cur txt
    ui_page "SERVER & SECURITY  ›  POWERED-BY BANNER"
    cur="$(get_brand)"
    ui_top
    if [[ -n "$cur" ]]; then ui_row "${G}Showing (custom)${N} : ${W}${cur}${N}"
    else ui_row "${G}Showing (default)${N} : ${W}${OWNER_NAME}${N}"; fi
    ui_bot; echo
    ui_opts "1:Set / change (this server only)" "2:Reset to OWNER_NAME"
    ui_select c
    case "$c" in
        1) ui_in "Text to show (e.g. POWERED BY CHANNEL : t.me/yourchannel)" txt
           [[ -z "${txt//[[:space:]]/}" ]] && { warn "Empty - nothing changed."; pause; return; }
           mkdir -p "$APP_DIR"; printf '%s' "$txt" > "$BRAND_FILE"
           ok "Saved - applies to new connections right away (no restart needed)." ;;
        2) rm -f "$BRAND_FILE"; ok "Reset - will show OWNER_NAME (${OWNER_NAME})." ;;
        menu) return ;;
        *) warn "Invalid option" ;;
    esac
    pause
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
    ui_page "SERVER & SECURITY  ›  AUTO-OPEN ON LOGIN"
    if [[ -f "$APP_DIR/.no_autostart" ]]; then
        info "Auto-open is OFF (type 'menu' to open the panel)."
        if confirm "Turn it ON?"; then rm -f "$APP_DIR/.no_autostart"; install_autostart; ok "ON - the panel opens after every login."; fi
    else
        info "Auto-open is ON: the panel opens after every login (x leaves to the shell)."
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
    save_on_change_backup
    local names; names="$(domains_all | tr '\n' ' ')"
    hy_sync_cert >/dev/null 2>&1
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
#  r2: CLOUDFLARE ORIGIN CA (15 years) + FALLBACK CERTIFICATE
#     Origin CA certificates are trusted by Cloudflare's edge only. With a "DNS only"
#     record, clients that verify TLS will reject them.
#     To stay on Let's Encrypt:  touch /etc/eyadtech/.no_origin_ca
# ============================================================================
SSL_RETRY_CRON="/etc/cron.d/eyadtech-ssl-retry"

fallback_active() { [[ -f "$APP_DIR/.fallback_cert" ]]; }
pem_cert_active() { { origin_active || fallback_active; } && [[ -s "$HAP_PEM" ]]; }

pem_perms() {
    if getent group haproxy >/dev/null 2>&1; then chgrp haproxy "$HAP_PEM" /etc/haproxy/certs; fi
    chmod 640 "$HAP_PEM"; chmod 750 /etc/haproxy/certs
}

pem_install() {   # pem_install <cert> <key>
    mkdir -p /etc/haproxy/certs || return 1
    ( umask 027; { cat "$1"; echo; cat "$2"; } | sed '/^$/d' > "$HAP_PEM.new" ) || return 1
    mv -f "$HAP_PEM.new" "$HAP_PEM" || return 1
    pem_perms
}

pem_apply() {   # <domain> : point Nginx + HAProxy at the new certificate (only once the server is installed)
    command -v nginx >/dev/null 2>&1 && [[ -f "$FLAG_FILE" ]] || return 0   # full_install does it later
    write_nginx_conf "$({ echo "$1"; cat "$APP_DIR/domains" 2>/dev/null; } | tr '\n' ' ')" >>"$LOG_FILE" 2>&1
    haproxy_apply >>"$LOG_FILE" 2>&1 || warn "HAProxy did not start (see $LOG_FILE)."
}

ssl_retry_off() { rm -f "$APP_DIR/.fallback_cert" "$SSL_RETRY_CRON"; }

cf_issue_origin_cert() {   # cf_issue_origin_cert <domain>  -> 0 issued and installed
    local d="$1" tmp body r
    valid_domain "$d" || return 1
    [[ -f "$APP_DIR/.no_origin_ca" ]] && return 1
    [[ -z "$CF_TOKEN" && -s "$CF_TOKEN_FILE" ]] && CF_TOKEN="$(cat "$CF_TOKEN_FILE")"
    [[ -n "$CF_TOKEN" ]] || return 1
    command -v openssl >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || return 1
    tmp="$(mktemp -d)" || return 1
    if ! ( umask 077
           openssl ecparam -name prime256v1 -genkey -noout -out "$tmp/key" &&
           openssl req -new -sha256 -key "$tmp/key" -subj "/CN=$d" -out "$tmp/csr" ) >/dev/null 2>&1; then
        rm -rf "$tmp"; return 1
    fi
    body="$(python3 -c 'import json,sys
d=sys.argv[1]
print(json.dumps({"hostnames":[d,"*."+d],"requested_validity":5475,"request_type":"origin-ecc","csr":open(sys.argv[2]).read()}))' "$d" "$tmp/csr")"
    r="$(cf_api POST /certificates "$body")"
    if ! printf '%s' "$r" | python3 -c 'import json,sys
r=json.load(sys.stdin)
if not r.get("success"):
    sys.stderr.write("; ".join(str(e.get("message")) for e in r.get("errors",[]))[:300]+"\n"); sys.exit(1)
print(r["result"]["certificate"].strip())' > "$tmp/crt" 2>"$tmp/err"; then
        warn "Origin CA not issued: $(tail -n1 "$tmp/err")"
        info "The token needs: Zone > SSL and Certificates > Edit. Using Let's Encrypt instead."
        rm -rf "$tmp"; return 1
    fi
    openssl x509 -noout -in "$tmp/crt" >/dev/null 2>&1 && pem_install "$tmp/crt" "$tmp/key" || { rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"
    mkdir -p "$APP_DIR"
    ( umask 077; cp -f "$HAP_PEM" "$APP_DIR/origin.pem" )    # travels inside backups / migrations
    touch "$APP_DIR/.origin_cert"; ssl_retry_off
    echo "$d" > "$DOMAIN_FILE"
    ok "Cloudflare Origin certificate installed for $d and *.$d (15 years)"
    warn "Only Cloudflare trusts it. With 'DNS only', TLS clients need 'allow insecure'."
    save_on_change_backup
    pem_apply "$d"
    return 0
}

ssl_selfsigned_pem() {   # <domain> : 10-year ECDSA certificate straight into $HAP_PEM
    local d="$1" tmp
    tmp="$(mktemp -d)" || return 1
    ( umask 077
      openssl ecparam -name prime256v1 -genkey -noout -out "$tmp/key" &&
      openssl req -x509 -new -sha256 -key "$tmp/key" -days 3650 -subj "/CN=$d" -out "$tmp/crt" ) >/dev/null 2>&1 \
        && pem_install "$tmp/crt" "$tmp/key"
    local rc=$?
    rm -rf "$tmp"; return $rc
}

ssl_fallback_cert() {   # <domain> : keep 443 open and retry Let's Encrypt every 15 minutes
    local d="$1"
    ssl_selfsigned_pem "$d" || return 1
    mkdir -p "$APP_DIR"; touch "$APP_DIR/.fallback_cert"
    echo "$d" > "$DOMAIN_FILE"
    printf 'PATH=%s\n*/15 * * * * root /usr/local/bin/menu --ssl-retry >/dev/null 2>&1\n' "$PATH" > "$SSL_RETRY_CRON"
    chmod 644 "$SSL_RETRY_CRON"
    write_nginx_conf "$d" && haproxy_apply
}

ssl_retry_run() {   # CLI: menu --ssl-retry
    local d
    exec 8>/run/eyadtech-ssl-retry.lock; flock -n 8 || return 0
    fallback_active || { rm -f "$SSL_RETRY_CRON"; return 0; }
    d="$(get_domain)"; [[ -n "$d" ]] || return 1
    check_domain_dns "$d" >/dev/null 2>&1 || return 1     # do not burn Let's Encrypt attempts before DNS is ready
    issue_ssl "$d" "" >>"$LOG_FILE" 2>&1
    fallback_active && return 1
    pro_tg_ready && pro_tg_message "✅ <b>SSL ready</b>: Let's Encrypt replaced the temporary certificate for <code>$(pro_html "$d")</code>"
    return 0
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
    ui_row "${D}For a 15-year Origin certificate also add: Zone > SSL and Certificates > Edit${N}"
    ui_bot
    read -rsp "$(printf '%b' "  ${C}›${N} Cloudflare token ${Y}:${N} ")" t; echo
    t="${t//[[:space:]]/}"
    if [[ -z "$t" ]]; then CF_SKIPPED=1; return 1; fi
    CF_TOKEN="$t"
    cf_find_zone "$1"; rc=$?
    if (( rc == 0 )); then
        mkdir -p "$APP_DIR" && ( umask 077; printf '%s\n' "$CF_TOKEN" > "$CF_TOKEN_FILE" )
        ok "Cloudflare connected  (zone: ${CF_ZONE_NAME})"; return 0
    fi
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

udpc_exclude_list() {   # 53, 5300 (SlowDNS) and 1194 (OpenVPN) are always excluded + the extra ports
    { echo 53; echo 5300; echo 1194; echo "$HY_DEFAULT_PORT"; hy_port; ovpn_port udp; ovpn_port xor-udp; cat "$UDPC_EXCL_FILE" 2>/dev/null | tr ',' '\n' | tr -d ' '; } \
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
    [[ "$port" == 1194 ]] && { err "UDP 1194 is reserved for OpenVPN."; return 1; }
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
    ui_in "Server UDP port [${UDPC_DEFAULT_PORT}] (press ENTER)" port
    if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then
        [[ -n "$port" ]] && warn "\"$port\" is not a single port - using ${UDPC_DEFAULT_PORT}."
        port="${UDPC_DEFAULT_PORT}"
    fi
    [[ "$port" == 1194 ]] && { err "UDP 1194 is reserved for OpenVPN."; pause; return; }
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
    [[ "$port" == 1194 ]] && { err "UDP 1194 is reserved for OpenVPN."; pause; return; }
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
    info "Always excluded: 53, 5300, 1194. Extra: ${W}${cur:-none}${N}"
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
    info "Direct linux-amd64 binary link (empty = built-in mirrors)."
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
        ui_opts "1:Install / Reinstall" "2:Restart" "3:Stop" "4:Change port" "5:Excluded ports" "6:Download URL" "7:Logs" "8:Uninstall"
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
            menu) return ;;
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
    backup_mark_dirty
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
    ui_title "CREATE THESE 2 DNS RECORDS"
    ui_row "${D}Cloudflare: \"DNS only\", never proxied${N}"
    ui_sec "A record: name, then value"
    ui_val "$W" "$2"
    ui_val "$G" "$(get_ip)"
    ui_sec "NS record: name, then value"
    ui_val "$W" "$1"
    ui_val "$G" "$2"
    ui_bot
}

sdns_show_info() {
    ui_title "SLOWDNS CLIENT SETTINGS"
    ui_row "${D}NS DOMAIN${N}"
    ui_val "$G" "$(sdns_ns)"
    ui_row "${D}PUBLIC KEY${N}"
    ui_val "$G" "$(sdns_pub)"
    ui_sep
    ui_kv "DNS" "8.8.8.8 / 1.1.1.1"
    ui_kv "Login" "any SSH account"
    ui_bot
}

sdns_auto_install() {   # sdns_auto_install <main-domain>  -> tunnel t.<domain>, name-server tns.<domain>
    local ns="t.$1" host="tns.$1"
    valid_domain "$ns" && valid_domain "$host" || return 1
    mkdir -p "$SDNS_DIR"; chmod 755 "$SDNS_DIR"
    sdns_bin_works "$SDNS_BIN" || { rm -f "$SDNS_BIN"; sdns_get_binary || return 1; }
    [[ -s "$SDNS_KEY" && -s "$SDNS_PUB" ]] || sdns_gen_keys || return 1
    printf '%s' "$ns" > "$SDNS_NS_FILE"; printf '%s' "$host" > "$SDNS_HOST_FILE"
    backup_mark_dirty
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
    backup_mark_dirty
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
    backup_mark_dirty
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
            ui_row "${D}Public key${N}"
            ui_val "$G" "$(sdns_pub)"
        else
            ui_row "${D}○ Not installed${N}"
        fi
        ui_bot; echo
        ui_opts "1:Install / Change domain" "2:Show client info" "3:Restart" "4:Stop" "5:Check DNS records" "6:Prebuilt binary URL" "7:Logs" "8:Uninstall"
        ui_select c
        case "$c" in
            1) sdns_do_install ;;
            2) if sdns_installed; then echo; sdns_show_info; else err "Not installed."; fi; pause ;;
            3) if sdns_installed; then if sdns_start; then ok "Restarted."; else err "Failed to start."; fi; else err "Not installed."; fi; pause ;;
            4) if sdns_installed; then systemctl stop eyad-slowdns && ok "Stopped."; else err "Not installed."; fi; pause ;;
            5) if sdns_installed; then echo; sdns_records_box "$(sdns_ns)" "$(sdns_nshost)"; echo; sdns_dns_check "$(sdns_ns)" "$(sdns_nshost)"; else err "Not installed."; fi; pause ;;
            6) ui_page "SLOWDNS  ›  PREBUILT BINARY"
               ui_in "URL (empty = build from source)" u
               mkdir -p "$SDNS_DIR"
               if [[ -z "$u" ]]; then rm -f "$SDNS_BINURL_FILE"; ok "Will build from source."
               elif [[ "$u" =~ ^https?://[^[:space:]]+$ ]]; then printf '%s' "$u" > "$SDNS_BINURL_FILE"; ok "Saved (used on the next install)."
               else err "Invalid URL."; fi
               pause ;;
            7) ui_page "SLOWDNS  ›  LOGS"; journalctl -u eyad-slowdns --no-pager -n 40 -o short 2>/dev/null | cut -c1-150 | sed 's/^/  /'; pause ;;
            8) if confirm "Remove SlowDNS completely (keys included)?"; then sdns_do_uninstall; ok "Removed."; fi; pause ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}


# ============================================================================
#  OPENVPN  (XOR-patched 2.6, UDP 1194 + TCP 1194) - login = SSH accounts (PAM)
#  Built from source with the Tunnelblick "scramble" patch and --disable-dco.
#  Keys and scramble settings live in $APP_DIR/openvpn so backups include them.
# ============================================================================
OVPN_PKI="$APP_DIR/openvpn"
OVPN_DIR="/etc/openvpn/server"
OVPN_PAM="/etc/pam.d/eyad-openvpn"
OVPN_NAT_SCRIPT="/usr/local/bin/eyad-openvpn-nat"
OVPN_NAT_UNIT="/etc/systemd/system/eyad-openvpn-nat.service"
OVPN_UNIT="/etc/systemd/system/eyad-openvpn@.service"
OVPN_SYSCTL="/etc/sysctl.d/99-eyad-openvpn.conf"
OVPN_NET_UDP="10.8.0.0"
OVPN_NET_TCP="10.9.0.0"
OVPN_PORT=1194
OVPN_VER="${OVPN_VER:-}"                     # empty = automatic (optional pin)
OVPN_PATCH_VERS="${OVPN_PATCH_VERS:-2.6.24 2.6.23 2.6.22 2.6.21 2.6.20 2.6.19 2.6.18 2.6.17 2.6.16 2.6.15 2.6.14 2.6.13 2.6.12}"   # newest first
OVPN_PATCH_VERS_25="${OVPN_PATCH_VERS_25:-2.5.11 2.5.10 2.5.9 2.5.8 2.5.7 2.5.6 2.5.5 2.5.4 2.5.3 2.5.2 2.5.1}"   # Ubuntu 22.04 line, newest first
OVPN_PATCH_VERS_24="${OVPN_PATCH_VERS_24:-2.4.12 2.4.11 2.4.10 2.4.9 2.4.8 2.4.7}"   # Ubuntu 20.04 line, newest first
OVPN_BIN="/usr/local/sbin/openvpn"            # outside apt: upgrades never overwrite it
OVPN_LIB="/usr/local/lib/eyad-openvpn"        # PAM plugin + build version
OVPN_MARK="$OVPN_PKI/.enabled"                # travels inside backups
OVPN_STOCK="$OVPN_LIB/stock"                  # set when Ubuntu's own openvpn is used (no scramble)
OVPN_PATCH_INDEX="https://api.github.com/repos/Tunnelblick/Tunnelblick/contents/third_party/sources/openvpn"
OVPN_MODE_FILE="$OVPN_PKI/scramble_mode"
OVPN_KEY_FILE="$OVPN_PKI/xor.pass"
# older releases of this panel used a second scramble build (cleaned up on upgrade)
OVPN_OLD_XOR_HOME="/usr/local/eyad-openvpn-xor"
OVPN_OLD_XOR_UNIT="/etc/systemd/system/eyad-ovpn-xor@.service"

ovpn_installed() { [[ -f "$OVPN_DIR/eyad-udp.conf" && -f "$OVPN_DIR/eyad-tcp.conf" ]]; }
ovpn_modern()    { [[ -f "$OVPN_MARK" && -x "$OVPN_BIN" ]] && ovpn_installed; }
ovpn_port()      { awk '$1=="port"{print $2; exit}' "$OVPN_DIR/eyad-$1.conf" 2>/dev/null; }   # udp|tcp
ovpn_unit()      { if ovpn_modern; then echo "eyad-openvpn@$1"; else echo "openvpn-server@eyad-$1"; fi; }
ovpn_running()   { systemctl is-active --quiet "$(ovpn_unit "$1")" 2>/dev/null; }

# SlowDNS / UDP Custom add NAT rules of their own: keep the VPN exceptions on top
ovpn_nat_refresh() { ovpn_installed && systemctl restart eyad-openvpn-nat >/dev/null 2>&1; return 0; }

# ------------------------------ SCRAMBLE SETTINGS ---------------------------
ovpn_valid_mode() { case "$1" in obfuscate|xormask|xorptrpos|reverse|off) return 0 ;; *) return 1 ;; esac; }
ovpn_valid_key()  { [[ "$1" =~ ^[A-Za-z0-9._~!@%^+=:-]{8,64}$ ]]; }   # no spaces, quotes, # ; or backslash
ovpn_rand_key()   { openssl rand -hex 16; }
ovpn_mode() { local m; m="$(cat "$OVPN_MODE_FILE" 2>/dev/null)"; ovpn_valid_mode "$m" && echo "$m" || echo obfuscate; }
ovpn_key()  { cat "$OVPN_KEY_FILE" 2>/dev/null; }

ovpn_save_scramble() {   # ovpn_save_scramble <mode> <key>
    ovpn_valid_mode "$1" && ovpn_valid_key "$2" || return 1
    mkdir -p "$OVPN_PKI" && chmod 700 "$OVPN_PKI" || return 1
    ( umask 077; printf '%s\n' "$1" > "$OVPN_MODE_FILE" && printf '%s\n' "$2" > "$OVPN_KEY_FILE" ) || return 1
    backup_mark_dirty
}

ovpn_stock() { [[ -f "$OVPN_STOCK" ]]; }

ovpn_scramble_line() {   # identical on server and client; empty when mode is off
    ovpn_stock && return 0
    case "$(ovpn_mode)" in
        obfuscate) echo "scramble obfuscate $(ovpn_key)" ;;
        xormask)   echo "scramble xormask $(ovpn_key)" ;;
        xorptrpos) echo "scramble xorptrpos" ;;
        reverse)   echo "scramble reverse" ;;
    esac
}

# ---------------------------------- BUILD -----------------------------------
ovpn_ubuntu() { . /etc/os-release 2>/dev/null; echo "${VERSION_ID:-unknown}"; }

ovpn_series() {     # -> 2.4 | 2.5 | 2.6 : the OpenVPN line this server needs
    # 1) the OpenVPN binary already on the server  2) apt's candidate  3) the Ubuntu release
    local v
    v="$(openvpn --version 2>/dev/null | head -1)"
    [[ "$v" =~ ^OpenVPN\ (2\.[0-9]+)\. ]] && { echo "${BASH_REMATCH[1]}"; return; }
    v="$(apt-cache policy openvpn 2>/dev/null | awk '/Candidate:/{print $2; exit}')"
    [[ "$v" =~ ^(2\.[0-9]+)\. ]] && { echo "${BASH_REMATCH[1]}"; return; }
    case "$(ovpn_ubuntu)" in
        20.04) echo 2.4 ;;
        22.04) echo 2.5 ;;
        *)     echo 2.6 ;;
    esac
}

ovpn_candidates() { # ovpn_candidates <series> -> versions to try, newest first (a pinned OVPN_VER wins)
    [[ -n "$OVPN_VER" ]] && { echo "$OVPN_VER"; return; }
    local list published
    case "$1" in
        2.4) list="$OVPN_PATCH_VERS_24" ;;
        2.5) list="$OVPN_PATCH_VERS_25" ;;
        *)   list="$OVPN_PATCH_VERS" ;;
    esac
    # also try whatever Tunnelblick publishes today (best effort: the fixed list still works offline)
    published="$(curl -fsSL --connect-timeout 10 --max-time 20 "$OVPN_PATCH_INDEX" 2>/dev/null |
                 grep -oE "\"openvpn-${1//./\\.}\.[0-9]+\"" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')"
    # shellcheck disable=SC2086
    printf '%s\n' $list $published | grep . | sort -rVu | tr '\n' ' '
}

ovpn_binary_ok() {   # the binary must accept every scramble mode (parse test, opens nothing)
    local bin="$1" m
    for m in "obfuscate testkey123" "xormask testkey123" "xorptrpos" "reverse"; do
        # shellcheck disable=SC2086
        "$bin" --scramble $m --version 2>&1 | grep -q '^OpenVPN 2\.' || return 1
    done
}

ovpn_have_ver() {   # version of the working build already on this server (empty = none)
    [[ -x "$OVPN_BIN" && -f "$OVPN_LIB/auth-pam.so" ]] && ovpn_binary_ok "$OVPN_BIN" && cat "$OVPN_LIB/version" 2>/dev/null
}

ovpn_packages() {
    local -a pk=(build-essential pkg-config patch curl ca-certificates openssl iptables
                 libssl-dev libpam0g-dev liblz4-dev liblzo2-dev libcap-ng-dev)
    DEBIAN_FRONTEND=noninteractive apt-get install -y "${pk[@]}" \
        || { apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y "${pk[@]}"; }
}

ovpn_fetch_source() {   # ovpn_fetch_source <version> <out.tar.gz>
    curl -fsSL --connect-timeout 15 --max-time 300 -o "$2" "https://swupdate.openvpn.org/community/releases/openvpn-$1.tar.gz" ||
    curl -fsSL --connect-timeout 15 --max-time 300 -o "$2" "https://github.com/OpenVPN/openvpn/releases/download/v$1/openvpn-$1.tar.gz"
}

ovpn_patch_source() {   # ovpn_patch_source <series> [installed-version]  (run inside <tmp>) -> OVPN_SEL
    # newest first: a version is chosen only if its tarball AND all 5 patch parts download and apply
    local v p base cand ref got have="${2:-}"
    OVPN_SEL=""
    cand="$(ovpn_candidates "$1")"
    for v in $cand; do
        if [[ "$v" == "$have" ]]; then OVPN_SEL="$v"; return 0; fi   # nothing newer works: keep it
        rm -rf "openvpn-$v" patches src.tar.gz; mkdir patches || return 1
        got=0
        for ref in main master; do      # "main" is current; "master" still holds older releases
            base="https://raw.githubusercontent.com/Tunnelblick/Tunnelblick/$ref/third_party/sources/openvpn/openvpn-$v/patches"
            got=1
            for p in 02:a 03:b 04:c 05:d 06:e; do
                curl -fsSL --connect-timeout 15 --max-time 60 -o "patches/${p%:*}.diff" \
                    "$base/${p%:*}-tunnelblick-openvpn_xorpatch-${p#*:}.diff" || { got=0; break; }
            done
            (( got )) && break
        done
        (( got )) || { echo "OpenVPN $v: XOR patch set not available"; continue; }
        ovpn_fetch_source "$v" src.tar.gz || { echo "OpenVPN $v: source not available"; continue; }
        tar -xzf src.tar.gz && [[ -d "openvpn-$v" ]] || { echo "OpenVPN $v: bad source archive"; continue; }
        for p in patches/*.diff; do
            patch -d "openvpn-$v" -p1 --forward --batch < "$p" || { echo "OpenVPN $v: patch does not apply"; continue 2; }
        done
        echo "Selected OpenVPN $v with its Tunnelblick XOR patch set"
        OVPN_SEL="$v"; return 0
    done
    echo "No OpenVPN $1.x version with a complete, applying XOR patch set was found"
    return 1
}

ovpn_use_stock() {   # fallback: Ubuntu's own openvpn (UDP + TCP work, scramble is off)
    local bin=/usr/sbin/openvpn plugin ver
    if [[ ! -x "$bin" ]] || ! dpkg -s openvpn >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y openvpn \
            || { apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y openvpn; } || return 1
    fi
    plugin="$(dpkg -L openvpn 2>/dev/null | grep -m1 '/openvpn-plugin-auth-pam\.so$')"
    [[ -x "$bin" && -f "$plugin" ]] || { echo "Stock openvpn or its PAM plugin is missing"; return 1; }
    ver="$("$bin" --version 2>/dev/null | awk 'NR==1{print $2}')"
    mkdir -p "$OVPN_LIB" "$(dirname "$OVPN_BIN")" &&
    ln -sfn "$bin" "$OVPN_BIN" && ln -sfn "$plugin" "$OVPN_LIB/auth-pam.so" &&
    echo "$ver" > "$OVPN_LIB/version" && touch "$OVPN_STOCK" || return 1
    echo "Using Ubuntu's OpenVPN $ver WITHOUT scramble (XOR build unavailable)"
}

ovpn_build() {   # patched build first; a new install that cannot build falls back to stock OpenVPN
    ovpn_build_xor && return 0
    [[ -n "$OVPN_VER" ]] && return 1          # a pinned version was asked for: do not substitute
    ovpn_use_stock
}

ovpn_build_xor() {   # nothing on the system changes unless the whole build and its test pass
    local tmp ok=1 have first series cand
    series="$(ovpn_series)"; cand="$(ovpn_candidates "$series")"
    echo "Ubuntu $(ovpn_ubuntu) · OpenVPN $series line · Tunnelblick scramble patch"
    have="$(ovpn_have_ver)"
    read -r first _ <<< "$cand"
    [[ -n "$have" && "$have" == "$first" ]] && return 0
    ovpn_packages || return 1
    tmp="$(mktemp -d)" || return 1
    (
        cd "$tmp" || exit 1
        if ! ovpn_patch_source "$series" "$have"; then
            [[ -n "$have" && -z "$OVPN_VER" ]] && { echo "Keeping the installed OpenVPN $have"; exit 0; }
            exit 1
        fi
        [[ "$OVPN_SEL" == "$have" ]] && exit 0
        cd "openvpn-$OVPN_SEL" || exit 1
        local -a cfg=(--enable-lzo --enable-lz4 --sysconfdir=/etc/openvpn)
        [[ "$series" == 2.6 ]] && cfg=(--disable-dco "${cfg[@]}")     # DCO option exists from 2.6 on
        ./configure "${cfg[@]}" || exit 1
        make -j"$(nproc)" || make || exit 1
        ovpn_binary_ok "$PWD/src/openvpn/openvpn" || { echo "Built binary rejects 'scramble'"; exit 1; }
        mkdir -p "$OVPN_LIB" "$(dirname "$OVPN_BIN")" &&
        rm -f "$OVPN_LIB/auth-pam.so" &&      # may be a link to the stock plugin
        install -m 644 src/plugins/auth-pam/.libs/openvpn-plugin-auth-pam.so "$OVPN_LIB/auth-pam.so" &&
        install -m 755 src/openvpn/openvpn "$OVPN_BIN.new" &&
        mv -f "$OVPN_BIN.new" "$OVPN_BIN" &&
        echo "$OVPN_SEL" > "$OVPN_LIB/version" &&
        rm -f "$OVPN_STOCK"
    ) && ok=0
    rm -rf "$tmp"
    return "$ok"
}

# --------------------------------- CONFIG -----------------------------------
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
        { "$OVPN_BIN" --genkey secret tc.key || "$OVPN_BIN" --genkey --secret tc.key; }
    )
}

ovpn_write_pam() {   # only normal panel accounts (uid >= 1000); expiry and lock are enforced
    mkdir -p "$(dirname "$OVPN_PAM")"
    cat > "$OVPN_PAM" <<'EOF'
auth    requisite pam_succeed_if.so uid >= 1000 quiet
auth    required  pam_unix.so
account required  pam_unix.so
EOF
    chmod 644 "$OVPN_PAM"
}

ovpn_write_server() {   # ovpn_write_server <udp|tcp>
    local proto="$1" p net dev out="$OVPN_DIR/eyad-$1.conf"
    if [[ "$proto" == udp ]]; then p=udp; net="$OVPN_NET_UDP"; dev=eyadtun0
    else p=tcp-server; net="$OVPN_NET_TCP"; dev=eyadtun1; fi
    mkdir -p "$OVPN_DIR"
    cat > "$out" <<EOF
# generated by EYAD TECH
port $OVPN_PORT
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
ignore-unknown-option data-ciphers
data-ciphers AES-256-GCM:AES-128-GCM
auth SHA256
plugin $OVPN_LIB/auth-pam.so eyad-openvpn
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
    [[ "$proto" == udp ]] && echo "explicit-exit-notify 1" >> "$out"
    ovpn_scramble_line >> "$out"
    chmod 600 "$out"
}

ovpn_config_ok() {   # ovpn_config_ok <udp|tcp> : option parse test before any restart
    ovpn_modern || return 0
    "$OVPN_BIN" --config "$OVPN_DIR/eyad-$1.conf" --version 2>&1 | grep -q '^OpenVPN '
}

ovpn_write_unit() {
    mkdir -p "$(dirname "$OVPN_UNIT")"
    cat > "$OVPN_UNIT" <<EOF
[Unit]
Description=EYAD TECH OpenVPN XOR (%i $OVPN_PORT)
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
WorkingDirectory=$OVPN_DIR
ExecStart=$OVPN_BIN --suppress-timestamps --config $OVPN_DIR/eyad-%i.conf
Restart=always
RestartSec=3
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
}

ovpn_write_nat() {
    mkdir -p "$(dirname "$OVPN_SYSCTL")"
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
# UDP $OVPN_PORT aimed at this server is OpenVPN's: no DNAT / REDIRECT may take it
while iptables -t nat -D PREROUTING -p udp --dport $OVPN_PORT -m addrtype --dst-type LOCAL -j ACCEPT 2>/dev/null; do :; done
if [[ "\$1" != down ]]; then
    iptables -t nat -I PREROUTING 1 -p udp --dport $OVPN_PORT -m addrtype --dst-type LOCAL -j ACCEPT || exit 1
fi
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

ovpn_start() {   # (re)start BOTH instances and confirm they stay up
    local p
    for p in udp tcp; do
        ovpn_config_ok "$p" || { echo "eyad-$p.conf failed the option test"; return 1; }
        systemctl reset-failed "$(ovpn_unit "$p")" 2>/dev/null
        systemctl enable "$(ovpn_unit "$p")" && systemctl restart "$(ovpn_unit "$p")" || return 1
    done
    sleep 3
    ovpn_running udp && ovpn_running tcp
}

ovpn_client_text() {   # ovpn_client_text <udp|tcp>
    cat <<EOF
client
dev tun
proto $1
remote $(get_host) $OVPN_PORT
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
auth-user-pass
setenv CLIENT_CERT 0
cipher AES-256-GCM
ignore-unknown-option data-ciphers
data-ciphers AES-256-GCM:AES-128-GCM
auth SHA256
verb 3
$(ovpn_scramble_line)
<ca>
$(cat "$OVPN_PKI/ca.crt")
</ca>
<tls-crypt>
$(cat "$OVPN_PKI/tc.key")
</tls-crypt>
EOF
}

ovpn_client_file() { echo "$EXPORT_DIR/client-$1-$OVPN_PORT.ovpn"; }

ovpn_export() {
    local p
    for p in udp tcp; do save_export "$(ovpn_client_file "$p")" "$(ovpn_client_text "$p")" || return 1; done
}

ovpn_udpc_refresh() {   # rewrite UDP Custom's exclude list, then put our rules back on top
    if udpc_installed; then udpc_write_unit; udpc_start >/dev/null 2>&1 || warn "UDP Custom did not restart (menu → 6)."; fi
    ovpn_nat_refresh
}

# ------------------------------ APPLY / ROLLBACK ----------------------------
ovpn_all_units() { echo eyad-openvpn@udp eyad-openvpn@tcp openvpn-server@eyad-udp openvpn-server@eyad-tcp eyad-ovpn-xor@udp eyad-ovpn-xor@tcp; }

ovpn_stop_all() { local u; for u in $(ovpn_all_units); do systemctl disable --now "$u" >/dev/null 2>&1; done; return 0; }

ovpn_snapshot() {   # ovpn_snapshot <dir> : configs, scramble settings and the running units
    local f u
    for f in "$OVPN_DIR"/eyad-*.conf "$OVPN_MODE_FILE" "$OVPN_KEY_FILE" "$OVPN_MARK"; do
        [[ -f "$f" ]] && cp -a --parents "$f" "$1/"
    done
    for u in $(ovpn_all_units); do systemctl is-active --quiet "$u" 2>/dev/null && echo "$u" >> "$1/active"; done
    return 0
}

ovpn_rollback() {   # ovpn_rollback <dir>
    local u
    ovpn_stop_all
    rm -f "$OVPN_DIR"/eyad-*.conf "$OVPN_MODE_FILE" "$OVPN_KEY_FILE" "$OVPN_MARK"
    for u in "$OVPN_DIR" "$OVPN_PKI"; do
        [[ -d "$1$u" ]] && { mkdir -p "$u"; cp -a "$1$u/." "$u/"; }
    done
    [[ -f "$1/active" ]] || return 0
    while read -r u; do systemctl enable "$u" >/dev/null 2>&1; systemctl restart "$u" >/dev/null 2>&1; done < "$1/active"
}

ovpn_cleanup_legacy() {   # remove the old second build and its client files after a good upgrade
    local p port
    for p in udp tcp; do
        systemctl disable --now "openvpn-server@eyad-$p" "eyad-ovpn-xor@$p" >/dev/null 2>&1
        port="$(ovpn_port "xor-$p")"
        if [[ -n "$port" && "$port" != "$OVPN_PORT" ]] && command -v ufw >/dev/null 2>&1; then
            ufw --force delete allow "$port/$p" >/dev/null 2>&1
        fi
        rm -f "$OVPN_DIR/eyad-xor-$p.conf" "$EXPORT_DIR/eyad-xor-$p.ovpn" "$EXPORT_DIR/eyad-$p.ovpn"
    done
    rm -f "$OVPN_OLD_XOR_UNIT"; rm -rf "$OVPN_OLD_XOR_HOME"
    systemctl daemon-reload
}

ovpn_auto_xor_setup() {   # called once from full_install: OpenVPN XOR 1194 out-of-the-box, no menu needed
    local saved_t=$STEP_T saved_n=$STEP_N rc
    STEP_T=0
    ovpn_apply obfuscate "$(ovpn_rand_key)"
    rc=$?
    STEP_T=$saved_t; STEP_N=$saved_n
    return $rc
}

ovpn_apply() {   # ovpn_apply <mode> <key> : build first, switch over, roll back on failure
    local mode="$1" key="$2" snap oldu oldt
    run_step "Installing OpenVPN (XOR build, auto version)" ovpn_build || return 1
    run_step "Keys and certificate"               ovpn_make_keys || return 1
    snap="$(mktemp -d)" || return 1
    ovpn_snapshot "$snap"
    oldu="$(ovpn_port udp)"; oldt="$(ovpn_port tcp)"
    ovpn_stop_all
    if ! { run_step "Saving scramble settings"       ovpn_save_scramble "$mode" "$key" &&
           run_step "Login rules (SSH accounts)"     ovpn_write_pam &&
           run_step "Service unit"                   ovpn_write_unit &&
           run_step "UDP $OVPN_PORT server config"   ovpn_write_server udp &&
           run_step "TCP $OVPN_PORT server config"   ovpn_write_server tcp &&
           touch "$OVPN_MARK" &&
           run_step "Routing (NAT)"                  ovpn_write_nat &&
           run_step "Opening firewall port"          ovpn_firewall open "$OVPN_PORT" "$OVPN_PORT" &&
           run_step "Starting UDP + TCP"             ovpn_start; }; then
        journalctl -u eyad-openvpn@udp -u eyad-openvpn@tcp --no-pager -n 12 -o cat 2>/dev/null | cut -c1-110 | sed 's/^/      /'
        ovpn_rollback "$snap"; rm -rf "$snap"
        if ! ovpn_installed; then   # first install failed: leave no rules behind
            systemctl disable --now eyad-openvpn-nat >/dev/null 2>&1
            ovpn_firewall close "$OVPN_PORT" "$OVPN_PORT" >/dev/null 2>&1
        fi
        ovpn_udpc_refresh
        return 1
    fi
    rm -rf "$snap"
    # close ports of an earlier custom setup
    if command -v ufw >/dev/null 2>&1; then
        [[ -n "$oldu" && "$oldu" != "$OVPN_PORT" ]] && ufw --force delete allow "$oldu/udp" >/dev/null 2>&1
        [[ -n "$oldt" && "$oldt" != "$OVPN_PORT" ]] && ufw --force delete allow "$oldt/tcp" >/dev/null 2>&1
    fi
    ovpn_cleanup_legacy
    ovpn_udpc_refresh
    ovpn_export || warn "Could not write the client files."
    ovpn_stock && warn "XOR build unavailable: OpenVPN runs WITHOUT scramble (retry: menu → 8 → 1)."
    return 0
}

ovpn_restore() {   # after a restore: rebuild and start OpenVPN if the backup had it
    [[ -f "$OVPN_MARK" ]] || return 0
    local key; key="$(ovpn_key)"
    ovpn_valid_key "$key" || key="$(ovpn_rand_key)"
    [[ -c /dev/net/tun ]] || { warn "OpenVPN not restored: TUN device is not available."; return 1; }
    info "Restoring OpenVPN (compiling takes several minutes)..."
    STEP_T=0
    if ovpn_apply "$(ovpn_mode)" "$key"; then ok "OpenVPN UDP + TCP $OVPN_PORT restored (same keys and scramble)."
    else warn "OpenVPN was not restored (menu → 8 → 1)."; return 1; fi
}

ovpn_remove_services() {
    local u t p
    u="$(ovpn_port udp)"; t="$(ovpn_port tcp)"
    ovpn_stop_all
    systemctl disable --now eyad-openvpn-nat >/dev/null 2>&1
    [[ -n "$u" && -n "$t" ]] && ovpn_firewall close "$u" "$t" >/dev/null 2>&1
    ovpn_cleanup_legacy
    for p in udp tcp; do rm -f "$OVPN_DIR/eyad-$p.conf" "$(ovpn_client_file "$p")"; done
    rm -f "$OVPN_PAM" "$OVPN_UNIT" "$OVPN_NAT_UNIT" "$OVPN_NAT_SCRIPT" "$OVPN_SYSCTL" "$OVPN_MARK"
    [[ -f "$OVPN_LIB/version" ]] && { rm -f "$OVPN_BIN"; rm -rf "$OVPN_LIB"; }
    systemctl daemon-reload
    if udpc_installed; then udpc_write_unit; udpc_start >/dev/null 2>&1; fi
}

# ----------------------------------- MENU -----------------------------------
ovpn_ask_scramble_key() {   # ovpn_ask_scramble_key <default> -> OVPN_NEW_KEY
    local v
    ui_in "Scramble Key [ENTER = $1]" v
    v="${v:-$1}"
    ovpn_valid_key "$v" || { err "Invalid key (8-64: A-Z a-z 0-9 . _ ~ ! @ % ^ + = : -)."; return 1; }
    OVPN_NEW_KEY="$v"
}

ovpn_do_install() {
    local key p
    ui_page "OPENVPN  ›  INSTALL"
    [[ -c /dev/net/tun ]] || { err "TUN device is not available. Enable it at your VPS provider."; pause; return; }
    if ovpn_installed; then
        confirm "Reinstall / upgrade OpenVPN? (keys are kept)" || return
    fi
    for p in u t; do
        if ss -H${p}lnp "( sport = :$OVPN_PORT )" 2>/dev/null | grep -v openvpn | grep -q .; then
            err "Port $OVPN_PORT is already used by another program."; pause; return
        fi
    done
    warn "Scramble on: official OpenVPN apps cannot connect."
    key="$(ovpn_key)"; ovpn_valid_key "$key" || key="$(ovpn_rand_key)"
    ovpn_ask_scramble_key "$key" || { pause; return; }
    : >> "$LOG_FILE"; STEP_T=0
    exec 7>"$PRO_LOCK"; flock -w 120 7        # keep the watchdog out while switching
    if ovpn_apply "$(ovpn_mode)" "$OVPN_NEW_KEY"; then
        echo; ok "OpenVPN $(cat "$OVPN_LIB/version" 2>/dev/null) is running  (UDP $OVPN_PORT + TCP $OVPN_PORT)."
        ovpn_stock && warn "Scramble OFF: the XOR build failed, Ubuntu's OpenVPN is in use. See $LOG_FILE"
        info "Scramble: ${W}$(ovpn_scramble_line | grep . || echo off)${N}"
        info "Client files: ${W}$(ovpn_client_file udp)${N}"
        info "              ${W}$(ovpn_client_file tcp)${N}"
    else
        err "Installation failed - previous state restored. See $LOG_FILE"; tail -n 6 "$LOG_FILE" | cut -c1-110
    fi
    exec 7>&-
    pause
}

ovpn_set_scramble() {   # ovpn_set_scramble <mode> <key> : both instances + client files, or nothing
    local snap
    snap="$(mktemp -d)" || return 1
    ovpn_snapshot "$snap"
    if ovpn_save_scramble "$1" "$2" && ovpn_write_server udp && ovpn_write_server tcp && ovpn_start >>"$LOG_FILE" 2>&1; then
        rm -rf "$snap"; ovpn_nat_refresh; ovpn_export || warn "Could not write the client files."; return 0
    fi
    ovpn_rollback "$snap"; rm -rf "$snap"; ovpn_nat_refresh
    return 1
}

ovpn_do_scramble() {
    local c mode key
    ui_page "OPENVPN  ›  SCRAMBLE"
    ovpn_modern || { err "Run option 1 first (install / upgrade)."; pause; return; }
    ovpn_stock && { err "Stock OpenVPN has no scramble. Run option 1 to retry the XOR build."; pause; return; }
    info "Current: ${W}$(ovpn_scramble_line | grep . || echo off)${N}"
    ui_opts "1:obfuscate" "2:xormask" "3:xorptrpos" "4:reverse" "5:off"
    ui_select c
    case "$c" in 1) mode=obfuscate ;; 2) mode=xormask ;; 3) mode=xorptrpos ;; 4) mode=reverse ;; 5) mode=off ;; *) return ;; esac
    key="$(ovpn_key)"; ovpn_valid_key "$key" || key="$(ovpn_rand_key)"
    if [[ "$mode" == obfuscate || "$mode" == xormask ]]; then
        confirm "Generate a new random key?" && key="$(ovpn_rand_key)"
        ovpn_ask_scramble_key "$key" || { pause; return; }
        key="$OVPN_NEW_KEY"
    fi
    warn "All clients are disconnected and need the new .ovpn file."
    confirm "Apply?" || return
    : >> "$LOG_FILE"
    exec 7>"$PRO_LOCK"; flock -w 120 7
    if ovpn_set_scramble "$mode" "$key"; then ok "Applied to UDP and TCP; client files regenerated."
    else err "Failed - previous settings restored. See $LOG_FILE"; fi
    exec 7>&-
    pause
}

ovpn_do_download() {
    local c f port tok
    ui_page "OPENVPN  ›  CLIENT FILE"
    ovpn_installed || { err "OpenVPN is not installed."; pause; return; }
    ui_opts "1:UDP file" "2:TCP file"
    ui_select c
    case "$c" in 1) c=udp ;; 2) c=tcp ;; *) return ;; esac
    if ovpn_modern; then
        ovpn_export || { err "Could not write the client file."; pause; return; }
        f="$(ovpn_client_file "$c")"
    else
        f="$EXPORT_DIR/eyad-$c.ovpn"
        [[ -f "$f" ]] || { err "No client file. Run option 1 to upgrade."; pause; return; }
    fi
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
            if ovpn_stock; then ui_row "${D}Scramble${N}  ${Y}off (stock build, run 1 to retry XOR)${N}"
            elif ovpn_modern; then ui_row "${D}Scramble${N}  ${W}$(ovpn_mode)${N}"
            else ui_row "${Y}Old setup: run 1 to upgrade${N}"; fi
        else
            ui_row "${D}○ Not installed${N}"
        fi
        ui_bot; echo
        ui_opts "1:Install / Reinstall" "2:Client file" "3:Restart" "4:Stop" "5:Logs" "6:Uninstall" "7:Scramble mode/key"
        ui_select c
        case "$c" in
            1) ovpn_do_install ;;
            2) ovpn_do_download ;;
            3) if ovpn_installed; then if ovpn_start >>"$LOG_FILE" 2>&1 && systemctl restart eyad-openvpn-nat; then ok "Restarted."; else err "Failed to start."; fi; else err "Not installed."; fi; pause ;;
            4) if ovpn_installed; then systemctl disable --now "$(ovpn_unit udp)" "$(ovpn_unit tcp)" >/dev/null 2>&1 && ok "Stopped (option 3 starts it again)."; else err "Not installed."; fi; pause ;;
            5) ui_page "OPENVPN  ›  LOGS"; journalctl -u "$(ovpn_unit udp)" -u "$(ovpn_unit tcp)" --no-pager -n 40 -o short 2>/dev/null | cut -c1-150 | sed 's/^/  /'; pause ;;
            6) if confirm "Remove OpenVPN?"; then
                   ovpn_remove_services
                   confirm "Delete the keys too? (old client files will stop working)" && rm -rf "$OVPN_PKI"
                   backup_mark_dirty
                   ok "Removed."
               fi; pause ;;
            7) ovpn_do_scramble ;;
            menu) return ;;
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
            | curl -sS -K - --connect-timeout "${PRO_TG_CONNECT:-10}" --max-time "${PRO_TG_MAXTIME:-300}" "$@" 2>/dev/null)"
    PRO_TG_OUT="$out"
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
    rm -f "$st/rootfs$APP_DIR"/{server_info,.installed,.version,.tls_fallback,watchdog.sh,.watchdog_paused,bw_state,tg_offset,hysteria/hysteria}
}

pro_backup() {      # -> PRO_LAST
    pro_load_env
    [[ -n "$BACKUP_PASS" ]] || { err "No backup password: PRO TOOLS -> 1 first."; return 1; }
    local st out
    st="$(mktemp -d)" || return 1
    out="$PRO_DIR/eyadtech-backup-$(date +%Y%m%d-%H%M%S).enc"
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

pro_send_backup() {     # one sender at a time (instant, scheduled, final, shutdown)
    local rc
    exec 6>"$BK_LOCK"
    if ! flock -w "${PRO_LOCK_WAIT:-300}" 6 && [[ -z "${PRO_URGENT:-}" ]]; then
        PRO_TG_ERR="another backup is still running"; exec 6>&-; return 1
    fi
    _pro_send_backup; rc=$?
    (( rc == 0 )) && date +%s > "$BACKUP_STAMP" 2>/dev/null
    exec 6>&-
    return $rc
}

_pro_send_backup() {    # document first, then the copyable migration code
    local size fid
    PRO_TOKEN=""
    pro_backup || { PRO_TG_ERR="backup creation failed"; return 1; }
    size="$(stat -c %s "$PRO_LAST")"
    (( size < 50000000 )) || { PRO_TG_ERR="file is over Telegram's 50 MB bot limit: $PRO_LAST"; return 1; }
    pro_tg_document "$PRO_LAST" "$(pro_caption)" || return 1
    fid="$(jq -r '.result.document.file_id // empty' <<<"$PRO_TG_OUT" 2>/dev/null)"
    [[ "$fid" =~ ^[A-Za-z0-9_-]+$ ]] || { pro_wd_log "backup sent, but Telegram returned no file_id"; return 0; }
    if (( size > 20000000 )); then     # bots can only download files up to 20 MB
        pro_tg_message "⚠️ This backup is over 20 MB, so a migration token will not work. Download the file and restore it from disk." || true
    else
        PRO_TOKEN="$(mig_token "$fid")" || PRO_TOKEN=""
        [[ -n "$PRO_TOKEN" ]] && { pro_tg_message "📦 <b>Migration token</b> (tap to copy, keep it private):
<code>$PRO_TOKEN</code>" || pro_wd_log "migration token not sent: $PRO_TG_ERR"; }
    fi
    return 0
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
        ui_opts "1:Backup + send now" "2:Every 6 hours" "3:Every 12 hours" "4:Every 24 hours" "5:Turn schedule off"
        ui_select c
        case "$c" in
            1) if pro_send_backup; then ok "Sent to Telegram: $PRO_LAST"; [[ -n "$PRO_TOKEN" ]] && { info "Migration token (keep it private):"; echo "  $PRO_TOKEN"; }; else err "$PRO_TG_ERR"; fi; pause ;;
            2|3|4) if ! pro_tg_ready || [[ -z "$BACKUP_PASS" ]]; then err "Configure Telegram first (PRO TOOLS -> 1)."
                   else
                       case "$c" in 2) h=6 ;; 3) h=12 ;; *) h=24 ;; esac
                       if pro_schedule_write "$h"; then ok "Auto-backup every ${h}h."; else err "Could not set the schedule."; fi
                   fi; pause ;;
            5) rm -f "$AB_CRON" "$APP_DIR/auto_backup_hours"; ok "Auto-backup off."; pause ;;
            menu) return ;;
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
    ssh_allow_forwarding >>"$LOG_FILE" 2>&1 || warn "SSH forwarding not updated."
    xray_upgrade_inbounds >>"$LOG_FILE" 2>&1 || warn "VLESS Reality / XHTTP not added."
    install_cert_hook; pro_install_ssl_cron >/dev/null || warn "SSL renewal cron not installed."
    build_haproxy_pem || true
    refresh_nginx >>"$LOG_FILE" 2>&1 || warn "Nginx / HAProxy need attention (see $LOG_FILE)."

    if [[ -x "$UDPC_BIN" && -f "$UDPC_CONF" ]]; then
        if [[ "$(uname -m)" =~ ^(x86_64|amd64)$ ]] && udpc_write_unit && udpc_firewall open && udpc_start; then ok "UDP Custom restored."
        else warn "UDP Custom did not start (menu → 6)."; fi
    fi
    ns="$(sdns_ns)"
    if [[ -n "$ns" && -s "$SDNS_KEY" ]]; then
        sdns_bin_works "$SDNS_BIN" || run_step "Building dnstt-server" sdns_get_binary
        chown nobody:nogroup "$SDNS_KEY" "$SDNS_PUB"
        if sdns_bin_works "$SDNS_BIN" && sdns_write_units "$ns" && sdns_firewall open && sdns_start; then ok "SlowDNS restored (same public key)."
        else warn "SlowDNS did not start (menu → 7)."; fi
    fi
    if compgen -G "/etc/stunnel/*.conf" >/dev/null; then
        ensure_pkg stunnel4 stunnel4 && { systemctl enable stunnel4 >/dev/null 2>&1; [[ -f /etc/default/stunnel4 ]] && sed -i 's/^ENABLED=0/ENABLED=1/' /etc/default/stunnel4; }
    fi
    install_shortcut >>"$LOG_FILE" 2>&1 || warn "'menu' shortcut not installed."
    touch "$FLAG_FILE"; echo "$SCRIPT_BUILD" > "$APP_DIR/.version"
    ovpn_restore
    udpgw_setup >>"$LOG_FILE" 2>&1 || true
    hy_auto >>"$LOG_FILE" 2>&1 || warn "Hysteria did not start (menu → 9)."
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
    pro_load_env; pass="${PRO_RESTORE_PASS:-$BACKUP_PASS}"
    if [[ -z "$pass" ]] || ! pro_decrypt "$f" "$st/b.tar.gz" "$pass"; then
        read -rsp "  Backup password (BACKUP_PASS) : " pass; echo
        pro_decrypt "$f" "$st/b.tar.gz" "$pass" || { err "Wrong password or damaged file."; rm -rf "$st"; pause; return 1; }
    fi
    if tar -tzf "$st/b.tar.gz" | grep -qE '^/|(^|/)\.\.(/|$)'; then err "Unsafe paths in archive."; rm -rf "$st"; pause; return 1; fi
    mkdir "$st/x" && tar -xzf "$st/b.tar.gz" -C "$st/x" || { err "Cannot unpack."; rm -rf "$st"; pause; return 1; }
    [[ -f "$st/x/accounts/passwd" && -d "$st/x/rootfs" ]] || { err "This is not a PRO TOOLS backup."; rm -rf "$st"; pause; return 1; }
    warn "Only restore your own backups: this creates accounts and overwrites configs as root."
    warn "If Cloudflare is configured, your domain's DNS is moved to THIS server."
    confirm "Restore $(basename "$f") on this server?" || { rm -rf "$st"; return 1; }

    exec 9>"$PRO_LOCK"; flock -w 120 9
    local vps_local; vps_local="$(vps_keep_local)"
    export EG_NO_BACKUP=1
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
            vps_after_restore "$vps_local"
            pro_restore_services
        else err "Copying files failed."; rc=1; fi
    else
        err "Base installation failed. Check $LOG_FILE"
    fi
    exec 9>&-
    rm -rf "$st"
    unset EG_NO_BACKUP
    if (( rc == 0 )); then
        cf_restore_dns
        pro_dns_reminder
        backup_mark_dirty        # the new server sends its own backup + code
    fi
    pause
    return $rc
}

pro_dns_reminder() {
    local d; d="$(get_domain)"
    echo
    ui_top
    ui_row "${W}RESTORE FINISHED - ONE LAST STEP${N}"
    ui_sep
    (( ${CF_DNS_OK:-0} )) && ui_row "${G}DNS records were updated automatically.${N}"
    ui_row "Cloudflare A record of ${W}${d:-your domain}${N}  →  ${W}$(get_ip)${N}"
    ui_row "Keep it ${W}DNS only (grey cloud)${N} for SSH, V2Ray, UDP and SlowDNS."
    [[ -n "$(sdns_nshost)" ]] && ui_row "Also point ${W}$(sdns_nshost)${N} to the new IP."
    ui_row "${D}Keep the old VPS running until clients reach the new one.${N}"
    ui_row "Old VPS: ${W}systemctl disable --now eyadtech-tgbot${N} (one bot, one server)"
    [[ -d "$APP_DIR/openvpn" ]] && ! ovpn_modern && ui_row "${D}OpenVPN: menu → 8 → 1 to reinstall the service.${N}"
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
systemctl try-restart eyad-hysteria 2>/dev/null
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
        ui_opts "1:Enable daily auto-renew" "2:Test renewal (dry run)" "3:10-year self-signed cert"
        ui_select c
        case "$c" in
            1) if pro_install_ssl_cron; then ok "Daily renewal at 03:00 with reload hooks."; else err "Could not install."; fi
               has_tls || warn "No Let's Encrypt certificate yet: menu → 10 → 1."; pause ;;
            2) certbot renew --dry-run 2>&1 | tail -10 | sed 's/^/  /'; pause ;;
            3) if [[ -f "$STUNNEL_PEM" ]] && ! confirm "Replace the current stunnel.pem?"; then continue; fi
               if pro_selfsigned; then ok "Created $STUNNEL_PEM (3650 days)."; info "Self-signed: TLS clients that verify certificates will reject it."
               else err "Failed."; fi; pause ;;
            menu) return ;;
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
    for s in eyad-ws-ssh nginx haproxy xray udp-custom eyad-slowdns stunnel4 eyadtech-limiter eyadtech-tgbot \
             eyad-udpgw eyad-hysteria eyad-openvpn@udp eyad-openvpn@tcp openvpn-server@eyad-udp openvpn-server@eyad-tcp; do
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
        eyad-udpgw)   echo "tcp:7300" ;;
        eyad-hysteria) echo "udp:$(hy_port)" ;;
        eyad-openvpn@udp|openvpn-server@eyad-udp) p="$(ovpn_port udp)"; [[ -n "$p" ]] && echo "udp:$p" ;;
        eyad-openvpn@tcp|openvpn-server@eyad-tcp) p="$(ovpn_port tcp)"; [[ -n "$p" ]] && echo "tcp:$p" ;;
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
        eyad-openvpn@udp) ovpn_config_ok udp ;;
        eyad-openvpn@tcp) ovpn_config_ok tcp ;;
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
        [[ "$s" == udp-custom || "$s" == *openvpn* ]] && ovpn_nat_refresh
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
    if ovpn_modern && systemctl is-enabled --quiet eyad-openvpn-nat 2>/dev/null \
       && ! iptables -t nat -C PREROUTING -p udp --dport "$OVPN_PORT" -m addrtype --dst-type LOCAL -j ACCEPT 2>/dev/null; then
        systemctl restart eyad-openvpn-nat && pro_wd_log "OpenVPN NAT rules restored"
    fi
    exec 9>&-
    vps_check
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
        ui_opts "1:Install / update" "2:Run check now" "3:Pause / Resume" "4:Show log" "5:Remove"
        ui_select c
        case "$c" in
            1) if pro_watchdog_install; then ok "Watchdog + auto-heal installed."; pro_tg_ready || warn "No Telegram configured: events are only logged."
               else err "Install failed."; fi; pause ;;
            2) pro_watchdog_run; ok "Check finished."; pause ;;
            3) if [[ -f "$WD_PAUSE" ]]; then rm -f "$WD_PAUSE"; ok "Resumed."; else touch "$WD_PAUSE"; ok "Paused (use this before stopping a service by hand)."; fi; pause ;;
            4) tail -n 25 "$WD_LOG" 2>/dev/null | cut -c1-150 | sed 's/^/  /'; pause ;;
            5) confirm "Remove watchdog and auto-heal?" && { pro_watchdog_remove; ok "Removed."; }; pause ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# ============================================================================
#  VPS EXPIRY  -  INSTANT BACKUP  -  TELEGRAM MIGRATION  -  SHUTDOWN HOOK
# ============================================================================
VPS_META="$APP_DIR/vps_meta"                  # travels inside every backup
EG_STATE="/var/lib/eyadtech"                  # per-machine state, never backed up
DIRTY_FLAG="$EG_STATE/backup.dirty"           # "something changed" (watched by systemd)
BACKUP_STAMP="$EG_STATE/backup.pushed"           # epoch of the last backup sent (10 s floor)
VPS_SENT="$EG_STATE/vps_reminded"             # reminders already delivered
VPS_CRON="/etc/cron.d/eyadtech-vps"
CF_TOKEN_FILE="$APP_DIR/cf.token"             # saved so a migration can move DNS
BK_LOCK="/run/eyadtech-backup.lock"

save_on_change_backup() {   # every change hook calls this: it only records the change and never blocks
    [[ -n "${EG_NO_BACKUP:-}" ]] && return 0
    mkdir -p "$EG_STATE" 2>/dev/null && touch "$DIRTY_FLAG" 2>/dev/null
    return 0
}
backup_mark_dirty() { save_on_change_backup; }   # older name, same behaviour

debounce_run() {        # CLI: menu --debounce-backup  (started by eyad-debounce-backup.path)
    local m age start try
    [[ -f "$DIRTY_FLAG" ]] || return 0
    if ! pro_tg_ready || [[ -z "$BACKUP_PASS" ]]; then rm -f "$DIRTY_FLAG"; return 0; fi
    start="$(date +%s)"
    while :; do
        m="$(stat -c %Y "$DIRTY_FLAG" 2>/dev/null)" || return 0
        age=$(( $(date +%s) - m )); (( age < 0 )) && age=0
        (( age >= 60 || $(date +%s) - start >= 600 )) && break     # 10 min cap during long bulk work
        sleep $(( 60 - age ))
    done
    rm -f "$DIRTY_FLAG"                 # a change from now on creates a new flag -> another run
    exec 7>"$EG_STATE/backup-push.lock"; flock -w 120 7 || return 1   # one push at a time
    local last now
    last="$(cat "$BACKUP_STAMP" 2>/dev/null)"; now="$(date +%s)"
    [[ "$last" =~ ^[0-9]+$ ]] || last=0
    (( now - last < 10 )) && sleep $(( 10 - (now - last) ))           # at most one push every 10 s
    for try in 1 2 3; do
        if pro_send_backup; then pro_wd_log "instant backup sent: $PRO_LAST"; return 0; fi
        (( try < 3 )) && sleep $(( try * 60 ))
    done
    pro_wd_log "instant backup FAILED: $PRO_TG_ERR"
    pro_tg_message "❌ <b>Instant backup failed</b> on <code>$(get_ip)</code>: $(pro_html "$PRO_TG_ERR")" || true
    return 1
}

shutdown_backup() {     # CLI: menu --shutdown-backup  (systemd ExecStop, 25 s budget)
    [[ "$(systemctl is-system-running 2>/dev/null)" == stopping ]] || return 0   # not on a manual stop
    pro_tg_ready && [[ -n "$BACKUP_PASS" ]] || return 0
    # never wait on an IP lookup while the network is going away
    [[ -f "$INFO_FILE" ]] && { IFS= read -r SERVER_IP; IFS= read -r SERVER_ISP; IFS= read -r SERVER_CITY; } < "$INFO_FILE"
    SERVER_IP="${SERVER_IP:-Unknown}"
    PRO_TG_MAXTIME=12; PRO_TG_CONNECT=4; PRO_LOCK_WAIT=2; PRO_URGENT=1
    if pro_send_backup; then pro_wd_log "shutdown backup sent: $PRO_LAST"
    else pro_wd_log "shutdown backup FAILED: $PRO_TG_ERR"; return 1; fi
}

# ------------------------------- VPS METADATA -------------------------------
# $VPS_META (travels inside every backup):
#   VPS_PROVIDER, VPS_PRICE, VPS_EXPIRY_DATE ("YYYY-MM-DD HH:MM UTC"), VPS_EXPIRY_SET, VPS_MACHINE_ID
# files written by older releases (PROVIDER, RENEWAL_COST, EXPIRY_DATE, EXPIRY_SET, MACHINE_ID) are still read
vps_raw()      { sed -n "s/^$1=//p" "$VPS_META" 2>/dev/null | head -1 | sed 's/^"//; s/"$//'; }
vps_get() {     # vps_get <VPS_KEY> -> value, falling back to the key an older release wrote
    local v; v="$(vps_raw "$1")"
    if [[ -z "$v" ]]; then
        case "$1" in
            VPS_PROVIDER)    v="$(vps_raw PROVIDER)" ;;
            VPS_PRICE)       v="$(vps_raw RENEWAL_COST)" ;;
            VPS_EXPIRY_DATE) v="$(vps_raw EXPIRY_DATE)" ;;
            VPS_EXPIRY_SET)  v="$(vps_raw EXPIRY_SET)" ;;
            VPS_MACHINE_ID)  v="$(vps_raw MACHINE_ID)" ;;
        esac
    fi
    printf '%s' "$v"
}
vps_host_id()  { cat /etc/machine-id 2>/dev/null; }
vps_default_expiry() { date -u -d "+30 days" '+%F %H:%M UTC'; }
vps_clean()    { printf '%s' "$1" | tr -d '"\\`$[:cntrl:]' | cut -c1-40; }
vps_load() {
    V_EXPIRY="$(vps_get VPS_EXPIRY_DATE)"; V_PROVIDER="$(vps_get VPS_PROVIDER)"; V_COST="$(vps_get VPS_PRICE)"
    V_SET="$(vps_get VPS_EXPIRY_SET)"; V_HOST="$(vps_get VPS_MACHINE_ID)"
    V_PROVIDER="${V_PROVIDER:-Not Set}"; V_COST="${V_COST:-Not Set}"
    V_SET="${V_SET:-0}"; V_HOST="${V_HOST:-$(vps_host_id)}"
}
vps_write() {
    mkdir -p "$APP_DIR" || return 1
    ( umask 077; printf 'VPS_PROVIDER="%s"\nVPS_PRICE="%s"\nVPS_EXPIRY_DATE="%s"\nVPS_EXPIRY_SET=%s\nVPS_MACHINE_ID=%s\n' \
        "$V_PROVIDER" "$V_COST" "$V_EXPIRY" "$V_SET" "$V_HOST" > "$VPS_META.tmp" ) && mv -f "$VPS_META.tmp" "$VPS_META"
}
vps_init() {
    [[ -f "$VPS_META" ]] && return 0
    V_EXPIRY="$(vps_default_expiry)"; V_PROVIDER="Not Set"; V_COST="Not Set"; V_SET=0; V_HOST="$(vps_host_id)"
    vps_write
}
vps_epoch() { [[ -n "$1" ]] && date -u -d "$1" +%s 2>/dev/null; }
vps_left_text() {       # vps_left_text <seconds>
    (( $1 > 0 )) || { echo "EXPIRED"; return; }
    echo "$(( $1 / 86400 )) days $(( $1 % 86400 / 3600 )) hours"
}
vps_header_text() {     # one line for the main menu header
    local exp left day
    [[ -f "$VPS_META" ]] || { echo "Not set (PRO TOOLS → 8)"; return; }
    vps_load
    exp="$(vps_epoch "$V_EXPIRY")"
    [[ -n "$exp" ]] || { echo "Not set (PRO TOOLS → 8)"; return; }
    left=$(( exp - $(date +%s) )); day="${V_EXPIRY%% *}"
    if (( left <= 0 )); then echo "EXPIRED on $day"; return; fi
    if [[ "$V_SET" == 1 ]]; then echo "$(vps_left_text "$left") left · $day"
    else echo "$(vps_left_text "$left") left · $day (estimate)"; fi
}

# after a restore: keep what the admin set on THIS machine; a new machine gets a fresh date
vps_after_restore() {   # vps_after_restore <saved copy of this machine's vps_meta, may be empty>
    if [[ -n "$1" ]]; then printf '%s\n' "$1" > "$VPS_META"; chmod 600 "$VPS_META"; return 0; fi
    [[ -f "$VPS_META" ]] || { vps_init; return; }
    vps_load
    [[ "$(vps_get VPS_MACHINE_ID)" == "$(vps_host_id)" ]] && return 0
    V_EXPIRY="$(vps_default_expiry)"; V_SET=0; V_HOST="$(vps_host_id)"
    vps_write
    warn "New VPS: expiry reset to +30 days. Check provider / price / date in PRO TOOLS -> 8."
}
vps_keep_local() {      # prints this machine's own settings if the admin entered a date here
    [[ "$(vps_get VPS_EXPIRY_SET)" == 1 && "$(vps_get VPS_MACHINE_ID)" == "$(vps_host_id)" ]] && cat "$VPS_META"
    return 0
}
vps_apply_token() {     # vps_apply_token <provider> <price> <expiry> <set>  (values carried by a migration token)
    [[ "$4" == 1 && "$3" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}\ UTC$ ]] || return 0
    vps_init
    V_PROVIDER="$(vps_clean "$1")"; V_COST="$(vps_clean "$2")"; V_EXPIRY="$3"; V_SET=1; V_HOST="$(vps_host_id)"
    V_PROVIDER="${V_PROVIDER:-Not Set}"; V_COST="${V_COST:-Not Set}"
    vps_write && rm -f "$VPS_SENT"
}

vps_sent()      { grep -qx "$1" "$VPS_SENT" 2>/dev/null; }
vps_mark_sent() { mkdir -p "$EG_STATE"; echo "$1" >> "$VPS_SENT"; }

vps_reminder_text() {   # vps_reminder_text <tier 7|3|1|0> <seconds left>
    local d note="" head
    d="$(get_domain)"
    case "$1" in
        0) head="🚨 <b>VPS has reached its expiry date</b>" ;;
        1) head="⏳ <b>VPS expires in 1 day</b>" ;;
        *) head="⏳ <b>VPS expires in $1 days</b>" ;;
    esac
    [[ "$V_SET" == 1 ]] || note=$'\n'"<i>Default estimate: enter the real date in PRO TOOLS → 8.</i>"
    printf '%s\n<b>Server IP:</b> <code>%s</code>\n<b>Domain:</b> %s\n<b>Provider:</b> %s\n<b>Renewal price:</b> %s\n<b>Expiry date:</b> %s\n<b>Time left:</b> %s%s' \
        "$head" "$(get_ip)" "$(pro_html "${d:-not set}")" "$(pro_html "$V_PROVIDER")" "$(pro_html "$V_COST")" \
        "$(pro_html "$V_EXPIRY")" "$(vps_left_text "$2")" "$note"
}

vps_check() {           # CLI: menu --vps-check  (hourly; also 03:00 and the watchdog)
    [[ -f "$VPS_META" ]] || return 0
    pro_tg_ready || return 0
    (
        flock -n 5 || exit 0
        vps_load
        exp="$(vps_epoch "$V_EXPIRY")" || exit 0
        [[ -n "$exp" ]] || exit 0
        left=$(( exp - $(date +%s) ))
        if   (( left <= 0 ));      then tier=0      # expired
        elif (( left <= 86400 ));  then tier=1      # 1 day
        elif (( left <= 259200 )); then tier=3      # 3 days
        elif (( left <= 604800 )); then tier=7      # 7 days
        else exit 0
        fi
        if ! vps_sent "$exp|msg$tier"; then
            if pro_tg_message "$(vps_reminder_text "$tier" "$left")"; then
                # a reminder also covers the milder ones before it (a late first check must not send them afterwards)
                for t in 7 3 1 0; do (( t >= tier )) && vps_mark_sent "$exp|msg$t"; done
            else pro_wd_log "VPS reminder not sent: $PRO_TG_ERR"; fi
        fi
        if (( tier == 1 )) && ! vps_sent "$exp|backup"; then
            if [[ -z "$BACKUP_PASS" ]]; then
                pro_tg_message "⚠️ No final backup: set a backup password (PRO TOOLS → 1)." && vps_mark_sent "$exp|backup"
            elif pro_send_backup; then vps_mark_sent "$exp|backup"
            else pro_wd_log "final backup not sent: $PRO_TG_ERR"; fi
        fi
    ) 5>/run/eyadtech-vps.lock
    return 0
}

vps_menu() {            # PRO TOOLS -> 8
    local c v exp left d
    while true; do
        vps_init; vps_load
        exp="$(vps_epoch "$V_EXPIRY")"; left=$(( ${exp:-0} - $(date +%s) ))
        ui_page "PRO TOOLS  ›  VPS INFO & EXPIRY COUNTDOWN"
        ui_top
        ui_kv "Provider" "$V_PROVIDER"
        ui_kv "Price" "$V_COST"
        ui_kv "Expires" "$V_EXPIRY"
        ui_kv "Left" "$(vps_left_text "$left")"
        [[ "$V_SET" == 1 ]] || ui_row "${Y}Default date: set the real one (option 3)${N}"
        ui_bot; echo
        pro_tg_ready || warn "Reminders need Telegram (PRO TOOLS -> 1)."
        ui_opts "1:Hosting provider" "2:Renewal price" "3:Days left / expiry date"
        ui_select c
        case "$c" in
            1) ui_in "Provider (Contabo, Hetzner, OVH...)" v; v="$(vps_clean "$v")"; [[ -n "$v" ]] || continue
               V_PROVIDER="$v" ;;
            2) ui_in "Monthly price (\$6.99/mo, 70 MAD)" v
               # "$" is normal in a price; the file is parsed and never sourced
               v="$(printf '%s' "$v" | tr -d '"\\`[:cntrl:]' | cut -c1-40)"; [[ -n "$v" ]] || continue
               V_COST="$v" ;;
            3) info "Enter days remaining (e.g. 30), or a date in UTC: YYYY-MM-DD [HH:MM]"
               ui_in "Days or date" v; [[ -n "$v" ]] || continue
               d=""
               if [[ "$v" =~ ^[0-9]{1,4}$ ]] && (( 10#$v <= 3650 )); then
                   d="$(date -u -d "+$((10#$v)) days" '+%F %H:%M UTC')"
               elif [[ "$v" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}(\ [0-9]{2}:[0-9]{2})?$ ]]; then
                   [[ "$v" == *:* ]] || v="$v 00:00"
                   date -u -d "$v UTC" +%s >/dev/null 2>&1 && d="$v UTC"
               fi
               [[ -n "$d" ]] || { err "Invalid value."; pause; continue; }
               V_EXPIRY="$d"; V_SET=1; V_HOST="$(vps_host_id)"; rm -f "$VPS_SENT" ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1; continue ;;
        esac
        if vps_write; then ok "Saved."; backup_mark_dirty; else err "Could not save."; fi
        sleep 1
    done
}

# ------------------------------ SYSTEMD / CRON ------------------------------
eyad_hooks_install() {
    mkdir -p "$EG_STATE" "$APP_DIR"
    vps_init
    printf 'PATH=%s\n0 * * * * root /usr/local/bin/menu --vps-check >/dev/null 2>&1\n' "$PATH" > "$VPS_CRON"
    chmod 644 "$VPS_CRON"
    command -v systemctl >/dev/null 2>&1 || return 0
    cat > /etc/systemd/system/eyad-debounce-backup.service <<'UNIT'
[Unit]
Description=EYAD TECH instant backup (60 s after the last change)
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
Type=oneshot
ExecStart=/usr/local/bin/menu --debounce-backup
UNIT
    cat > /etc/systemd/system/eyad-debounce-backup.path <<UNIT
[Unit]
Description=EYAD TECH watch for account / key changes

[Path]
PathExists=$DIRTY_FLAG
Unit=eyad-debounce-backup.service

[Install]
WantedBy=multi-user.target
UNIT
    # the emergency push runs while the network is still up (stop order = reverse of start order)
    systemctl disable --now eyadtech-shutdown-backup.service >/dev/null 2>&1
    rm -f /etc/systemd/system/eyadtech-shutdown-backup.service
    cat > /etc/systemd/system/eyad-shutdown-backup.service <<'UNIT'
[Unit]
Description=EYAD TECH emergency encrypted backup before shutdown / reboot
DefaultDependencies=no
After=network-online.target network.target nss-lookup.target
Wants=network-online.target
Conflicts=shutdown.target reboot.target halt.target
Before=shutdown.target reboot.target halt.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/true
ExecStop=/usr/local/bin/menu --shutdown-backup
TimeoutStopSec=25

[Install]
WantedBy=multi-user.target
UNIT
    systemctl daemon-reload
    systemctl enable --now eyad-debounce-backup.path eyad-shutdown-backup.service >/dev/null 2>&1 \
        || echo "WARNING: backup hooks could not be enabled"
    return 0
}

# ------------------------------- CLOUDFLARE ---------------------------------
cf_repoint() {          # cf_repoint <name> : move the A record here, keeping its proxy setting
    local name="$1" r id ip body
    ip="$(get_ip)"
    [[ "$ip" =~ ^[0-9.]+$ ]] || return 1
    cf_find_zone "$name" || return 1
    r="$(cf_api GET "/zones/$CF_ZONE/dns_records?type=A&name=$name")"
    cf_ok "$r" || return 1
    id="$(cf_first_id "$r")"
    if [[ -n "$id" ]]; then
        r="$(cf_api PATCH "/zones/$CF_ZONE/dns_records/$id" "{\"content\":\"$ip\"}")"
    else
        body="$(printf '{"type":"A","name":"%s","content":"%s","ttl":1,"proxied":%s}' \
                "$name" "$ip" "$(origin_active && [[ ! -f "$APP_DIR/origin.pem" ]] && echo true || echo false)")"
        r="$(cf_api POST "/zones/$CF_ZONE/dns_records" "$body")"
    fi
    cf_ok "$r"
}

cf_restore_dns() {      # after a restore: point every restored name at this server
    local d n all
    CF_DNS_OK=0
    d="$(get_domain)"; [[ -n "$d" ]] || return 0
    [[ -s "$CF_TOKEN_FILE" ]] && CF_TOKEN="$(cat "$CF_TOKEN_FILE")"
    if [[ -z "$CF_TOKEN" ]]; then
        CF_SKIPPED=0; cf_ask_token "$d" || return 0
    fi
    all="$( { domains_all; n="$(sdns_nshost)"; [[ -n "$n" ]] && echo "$n"; } | sort -u )"
    CF_DNS_OK=1
    for n in $all; do
        if cf_repoint "$n"; then ok "Cloudflare: $n → $(get_ip)"
        else warn "Cloudflare: could not update $n (do it by hand)."; CF_DNS_OK=0; fi
    done
    return 0
}

# --------------------------- TELEGRAM MIGRATION -----------------------------
# ---- migration token: eyad-migrate://v2.<base64url of an encrypted payload>
# The payload (bot token, chat, backup file id, VPS details) is encrypted with the backup
# password, so a copied token is useless without that password. The password is typed at restore.
mig_token() {           # mig_token <file_id>  -> prints the token, rc 1 on failure
    local fid="$1" pl enc out rc=1
    pro_load_env
    [[ -n "$BACKUP_PASS" && -n "$BOT_TOKEN" && "$fid" =~ ^[A-Za-z0-9_-]+$ ]] || return 1
    vps_load
    pl="$(mktemp)" && enc="$(mktemp)" || return 1
    chmod 600 "$pl" "$enc"
    {
        printf 'BOT_TOKEN=%s\n' "$BOT_TOKEN"
        printf 'CHAT_ID=%s\n' "$CHAT_ID"
        printf 'FILE_ID=%s\n' "$fid"
        printf 'VPS_PROVIDER=%s\n' "$V_PROVIDER"
        printf 'VPS_PRICE=%s\n' "$V_COST"
        printf 'VPS_EXPIRY_DATE=%s\n' "$V_EXPIRY"
        printf 'VPS_EXPIRY_SET=%s\n' "$V_SET"
    } > "$pl"
    if printf '%s\n' "$BACKUP_PASS" | openssl enc -aes-256-cbc -pbkdf2 -salt -in "$pl" -out "$enc" -pass stdin 2>/dev/null; then
        out="$(base64 -w0 "$enc" | tr '+/' '-_' | tr -d '=')"
        printf 'eyad-migrate://v2.%s\n' "$out"; rc=0
    fi
    rm -f "$pl" "$enc"
    return $rc
}

tg_deps() {
    command -v curl >/dev/null && command -v jq >/dev/null && command -v openssl >/dev/null && return 0
    info "Installing curl, jq, openssl ..."
    { apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y curl jq openssl ca-certificates; } >>"$LOG_FILE" 2>&1
    command -v curl >/dev/null && command -v jq >/dev/null && command -v openssl >/dev/null
}

tg_ask_creds() {        # sets BOT_TOKEN and BACKUP_PASS
    local v
    pro_load_env
    read -rsp "  Bot token (same bot as the old server) ${BOT_TOKEN:+[saved] }: " v; echo
    v="${v//[[:space:]]/}"; BOT_TOKEN="${v:-$BOT_TOKEN}"
    [[ "$BOT_TOKEN" =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]] || { err "That does not look like a bot token."; return 1; }
    read -rsp "  Backup password (BACKUP_PASS) ${BACKUP_PASS:+[saved] }: " v; echo
    BACKUP_PASS="${v:-$BACKUP_PASS}"
    [[ -n "$BACKUP_PASS" ]] || { err "The backup password is required."; return 1; }
}

tg_download() {         # tg_download <file_id>  -> TG_FILE
    local path
    pro_tg_api getFile --data-urlencode "file_id=$1" || { err "Telegram: $PRO_TG_ERR"; return 1; }
    path="$(jq -r '.result.file_path // empty' <<<"$PRO_TG_OUT")"
    [[ "$path" =~ ^[A-Za-z0-9_./-]+$ && "$path" != *..* ]] || { err "Telegram returned no usable file path."; return 1; }
    TG_FILE="$PRO_DIR/eyadtech-backup-tg-$(date +%Y%m%d-%H%M%S).enc"
    ( umask 077
      printf 'url = "https://api.telegram.org/file/bot%s/%s"\n' "$BOT_TOKEN" "$path" \
        | curl -fsS -K - --connect-timeout 10 --max-time 300 -o "$TG_FILE" ) \
        && [[ -s "$TG_FILE" ]] || { rm -f "$TG_FILE"; err "Download failed."; return 1; }
    ok "Downloaded from Telegram: $TG_FILE"
}

tg_restore_legacy() {   # older codes: eyad-migrate://<FILE_ID>  (bot token and password are typed)
    local code="$1"
    [[ "$code" =~ ^[A-Za-z0-9_-]{20,}$ ]] || { err "That is not a migration code."; pause; return 1; }
    tg_ask_creds && tg_download "$code" || { pause; return 1; }
    PRO_RESTORE_PASS="$BACKUP_PASS" pro_restore "$TG_FILE"
}

tg_restore_token() {    # "Restore via eyad-migrate:// token" (also accepts the older codes)
    local code b64 enc pl pass line k v bot="" chat="" fid="" vp="" vc="" ve="" vs=""
    ui_in "Migration token (eyad-migrate://...)" code
    code="${code//[[:space:]]/}"; code="${code#eyad-migrate://}"
    if [[ "$code" != v2.* ]]; then tg_restore_legacy "$code"; return; fi
    b64="${code#v2.}"
    [[ "$b64" =~ ^[A-Za-z0-9_-]{20,}$ ]] || { err "That is not a migration token."; pause; return 1; }
    enc="$(mktemp)" && pl="$(mktemp)" || return 1
    chmod 600 "$enc" "$pl"
    b64="${b64//-/+}"; b64="${b64//_//}"
    while (( ${#b64} % 4 )); do b64+="="; done
    if ! printf '%s' "$b64" | base64 -d > "$enc" 2>/dev/null; then
        err "The token is damaged."; rm -f "$enc" "$pl"; pause; return 1
    fi
    read -rsp "  Backup password (set in PRO TOOLS → 1): " pass; echo
    if [[ -z "$pass" ]]; then err "The backup password is required."; rm -f "$enc" "$pl"; pause; return 1; fi
    if ! printf '%s\n' "$pass" | openssl enc -d -aes-256-cbc -pbkdf2 -in "$enc" -out "$pl" -pass stdin 2>/dev/null; then
        err "Wrong backup password, or the token is damaged."; rm -f "$enc" "$pl"; pause; return 1
    fi
    rm -f "$enc"
    while IFS= read -r line || [[ -n "$line" ]]; do
        k="${line%%=*}"; v="${line#*=}"
        case "$k" in
            BOT_TOKEN) bot="$v" ;;     CHAT_ID) chat="$v" ;;     FILE_ID) fid="$v" ;;
            VPS_PROVIDER) vp="$v" ;;   VPS_PRICE) vc="$v" ;;     VPS_EXPIRY_DATE) ve="$v" ;;
            VPS_EXPIRY_SET) vs="$v" ;;
        esac
    done < "$pl"
    rm -f "$pl"
    if ! [[ "$bot" =~ ^[0-9]+:[A-Za-z0-9_-]+$ && "$chat" =~ ^(-?[0-9]+|@[A-Za-z0-9_]{4,})$ && "$fid" =~ ^[A-Za-z0-9_-]+$ ]]; then
        err "The token is incomplete."; pause; return 1
    fi
    BOT_TOKEN="$bot"; CHAT_ID="$chat"; BACKUP_PASS="$pass"
    ok "Token opened: backup file $fid"
    if tg_download "$fid" && PRO_RESTORE_PASS="$pass" pro_restore "$TG_FILE"; then
        vps_apply_token "$vp" "$vc" "$ve" "$vs"
        return 0
    fi
    pause; return 1
}

tg_restore_code() { tg_restore_token; }   # "Paste migration code" menu item

tg_wait_forward() {     # -> TG_ID TG_NAME TG_FROM  (10 minutes, Ctrl+C cancels)
    local offset=0 end stop=0 warned=0 pick last
    local -a q=(--data-urlencode 'allowed_updates=["message"]')
    # first call: tells Telegram we want messages (the panel bot only asks for button presses)
    if ! pro_tg_api getUpdates "${q[@]}" --data-urlencode timeout=0; then
        [[ "$PRO_TG_ERR" == *Conflict* ]] || { err "Telegram: $PRO_TG_ERR"; return 1; }
    fi
    echo
    ui_top
    ui_row "${W}NOW: forward the latest .enc backup to your bot${N}"
    ui_row "${D}(private chat with the bot - forward it even if it is already there)${N}"
    ui_bot
    info "Waiting up to 10 minutes. Ctrl+C cancels."
    end=$(( $(date +%s) + 600 ))
    trap 'stop=1' INT
    while (( stop == 0 && $(date +%s) < end )); do
        if ! pro_tg_api getUpdates "${q[@]}" --data-urlencode "offset=$offset" --data-urlencode timeout=20; then
            (( stop )) && break
            if [[ "$PRO_TG_ERR" == *Conflict* ]] && (( ! warned )); then
                warn "Another server is using this bot. On the OLD VPS run: systemctl stop eyadtech-tgbot"
                warned=1
            elif [[ "$PRO_TG_ERR" == *Unauthorized* ]]; then
                err "Wrong bot token."; break
            fi
            sleep 3; continue
        fi
        pick="$(jq -r --arg chat "$CHAT_ID" '
            [ .result[] | .message // empty
              | select(.chat.type == "private")
              | select($chat == "" or ($chat | startswith("@")) or (.chat.id | tostring) == $chat)
              | select((.document.file_name // "") | test("^eyadtech-backup-.*\\.enc$")) ]
            | last // empty
            | [.document.file_id, .document.file_name, (.chat.username // (.chat.id | tostring))] | @tsv' <<<"$PRO_TG_OUT")"
        last="$(jq -r '.result | last | .update_id // empty' <<<"$PRO_TG_OUT")"
        [[ -n "$last" ]] && offset=$(( last + 1 ))
        if [[ -n "$pick" ]]; then
            IFS=$'\t' read -r TG_ID TG_NAME TG_FROM <<<"$pick"
            pro_tg_api getUpdates "${q[@]}" --data-urlencode "offset=$offset" --data-urlencode timeout=0 || true
            trap - INT
            return 0
        fi
    done
    trap - INT
    err "No backup file received."
    return 1
}

tg_restore_forward() {  # method B
    local bot_was=0 got=0
    tg_ask_creds || { pause; return 1; }
    if systemctl is-active --quiet eyadtech-tgbot 2>/dev/null; then bot_was=1; systemctl stop eyadtech-tgbot; fi
    tg_wait_forward && got=1
    (( bot_was )) && systemctl start eyadtech-tgbot
    (( got )) || { pause; return 1; }
    ok "Received $TG_NAME from $TG_FROM"
    tg_download "$TG_ID" || { pause; return 1; }
    PRO_RESTORE_PASS="$BACKUP_PASS" pro_restore "$TG_FILE"
}

tg_migrate_menu() {
    local c
    ui_page "MIGRATE DIRECTLY FROM TELEGRAM"
    tg_deps || { err "Could not install the required tools. See $LOG_FILE"; pause; return 1; }
    ui_opts "1:Paste migration code" "2:Forward .enc to the bot"
    ui_select c
    case "$c" in
        1) tg_restore_code ;;
        2) tg_restore_forward ;;
        *) return 1 ;;
    esac
}

# -------------------------------- PRO MENU ----------------------------------
pro_migrate_menu() {
    local c
    ui_page "PRO TOOLS  ›  BACKUP & RESTORE"
    ui_opts "1:Local .enc file" "2:Migrate directly from Telegram" "3:Restore via eyad-migrate:// token"
    ui_select c
    case "$c" in
        1) pro_restore "" ;;
        2) tg_migrate_menu ;;
        3) tg_deps || { err "Could not install the required tools. See $LOG_FILE"; pause; return 1; }
           tg_restore_token ;;
        *) return 1 ;;
    esac
}

pro_menu() {
    local c
    while true; do
        ui_page "PRO TOOLS"
        ui_opts "1:Telegram Bot & Encryption" "2:Send test message" "3:Encrypted backup / schedule" "4:Backup & Restore (.enc / token)" "5:Long-term SSL" "6:24/7 Port Watchdog" "7:Device limits" "8:VPS Info & Expiry Countdown" "9:Local Backup & Restore"
        ui_select c
        case "$c" in
            1) pro_telegram_setup ;;
            2) pro_test_message; pause ;;
            3) pro_backup_menu ;;
            4) pro_migrate_menu ;;
            5) pro_ssl_menu ;;
            6) pro_watchdog_menu ;;
            7) pro_limits_menu ;;
            8) vps_menu ;;
            9) backup_menu ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# ============================================================================
#  ACCOUNT ENGINE  -  suspend (never delete), device limits, Telegram bot
# ============================================================================
EG_CORE="/usr/local/bin/eyadtech-core.py"
EG_LOCK="/run/eyadtech-core.lock"            # shared by the menu, cron jobs and daemons

# ============================================================================
#  r2: DATA QUOTA + eyad:// APP IMPORT + helpers used by the Telegram bot
# ============================================================================
ask_gb() {   # -> GB
    local v
    ui_in "Max Data GB [0 = unlimited]" v; v="${v:-0}"
    [[ "$v" =~ ^[0-9]{1,7}$ ]] || { err "Enter a whole number of GB."; return 1; }
    GB=$((10#$v))
}

quota_hint() {   # <proto> <name>
    eg quota-over "$1" "$2" >/dev/null 2>&1 && warn "Data quota is used up: PRO TOOLS -> device limits, raise the cap or reset usage."
}

make_eyad_uri() {   # make_eyad_uri <proto> <user> <secret>  -> eyad://<base64 JSON>
    local proto="$1" json ws xh
    command -v python3 >/dev/null 2>&1 || return 1
    json="$(E_PROTO="$proto" E_USER="$2" E_SECRET="$3" E_HOST="$(get_host)" E_IP="$(get_ip)" \
        E_UDPC="$(udpc_port)" E_HY="$(hy_port)" E_OVPN="$OVPN_PORT" \
        E_LISTEN="$(ss -Htuln 2>/dev/null | awk '{print $1":"$5}' | sed -E 's/^([a-z]+):.*:([0-9]+)$/\1:\2/' | tr '\n' ' ')" \
        E_PBK="$(reality_get REALITY_PUBLIC_KEY)" E_SNI="$(reality_get REALITY_SNI)" E_SID="$(reality_get REALITY_SHORT_ID)" \
        E_OBFS="$(hy_obfs)" E_SMODE="$(ovpn_stock && echo off || ovpn_mode)" E_SKEY="$(ovpn_stock || ovpn_key)" E_SSM="$SS_METHOD" \
        python3 -c 'import json, os
e = os.environ.get
listen = set(e("E_LISTEN", "").split())
wanted = [("tcp", "80"), ("tcp", "443"), ("tcp", e("E_OVPN")), ("udp", e("E_OVPN")),
          ("udp", e("E_UDPC") or "36712"), ("tcp", "7300"), ("udp", e("E_HY") or "5667")]
ports = []
for proto, port in wanted:
    if port and "%s:%s" % (proto, port) in listen and int(port) not in ports:
        ports.append(int(port))
print(json.dumps({
    "v": 1, "host": e("E_HOST"), "ip": e("E_IP"), "ports": ports,
    "proto": e("E_PROTO"), "user": e("E_USER"), "secret": e("E_SECRET"),
    "reality": {"pbk": e("E_PBK"), "sni": e("E_SNI"), "sid": e("E_SID")},
    "paths": {"vless": "/vless", "vmess": "/vmess", "trojan": "/trojan", "ss": "/ss",
              "ssh": "/ssh-ws", "xhttp": "/xhttp"},
    "ss_method": e("E_SSM"),
    "hysteria": {"obfs": e("E_OBFS")},
    "openvpn": {"scramble": e("E_SMODE"), "key": e("E_SKEY")},
}, separators=(",", ":")))')" || return 1
    printf 'eyad://%s\n' "$(printf '%s' "$json" | base64 | tr -d '\n')"
}

print_eyad_uri() {   # <proto> <user> <secret>
    echo; info "One-click app import (contains the password - share it only with this user):"
    make_eyad_uri "$1" "$2" "$3"
}

hy_uri() {   # server-wide Hysteria v1 URI (empty when Hysteria is not installed)
    local sni insecure=0
    hy_installed || return 0
    if [[ "$(jq -r .cert "$HY_CONF" 2>/dev/null)" == "$HY_DIR/self.crt" ]]; then sni="www.bing.com"; insecure=1; else sni="$(get_domain)"; fi
    echo "hysteria://$(get_ip):$(hy_port)?protocol=udp&peer=${sni}&insecure=${insecure}&upmbps=20&downmbps=50&obfs=xplus&obfsParam=$(hy_obfs)#EYAD-Hysteria1"
}

client_card() {   # client_card <user> <password>   one plain-text card with every way in
    local u="$1" p="$2" h; h="$(get_host)"
    echo "EYAD TECH - ACCOUNT"
    echo "Host     : $h"
    echo "Username : $u"
    echo "Password : $p"
    id "$u" &>/dev/null && echo "Expires  : $(ssh_exp_text "$u")"
    echo; echo "SSH WS (80)"
    echo "${h}:80@${u}:${p}"
    echo; echo "SSH SSL (443)"
    echo "${h}:443@${u}:${p}"
    if udp_available; then echo; echo "UDP CUSTOM (1-65535)"; echo "${h}:1-65535@${u}:${p}"; fi
    if sdns_available; then echo; echo "SLOWDNS"; echo "NS : $(sdns_ns)"; echo "KEY: $(sdns_pub)"; fi
    if hy_installed; then echo; echo "HYSTERIA v1 (shared by all users)"; hy_uri; fi
    if ovpn_installed; then
        echo; echo "OPENVPN (user + password above)"
        echo "Ports    : $(ovpn_port udp)/udp · $(ovpn_port tcp)/tcp"
        echo "Scramble : $(ovpn_scramble_line | sed 's/^scramble //' | grep . || echo off)"
    fi
    pem_cert_active && { echo; echo "Note: the 443 certificate is not publicly trusted (allow insecure may be needed)."; }
    echo; echo "APP IMPORT"
    make_eyad_uri ssh "$u" "$p"
}

account_card() {   # CLI: menu --account-card <ssh|vless> <user> <secret>   (plain text)
    local proto="$1" u="$2" s="$3"
    if [[ "$proto" == ssh || "$proto" == openvpn ]]; then
        client_card "$u" "$s"
    else
        xray_account_text "$proto" "$s" "$u"
        pem_cert_active && echo "Note: the 443 certificate is not publicly trusted (allow insecure may be needed)."
        echo; make_eyad_uri "$proto" "$u" "$s"
    fi
}

eg_write_core() {
    cat > "$EG_CORE.tmp" <<'EGCORE_EOF'
#!/usr/bin/env python3
# EYAD TECH account engine: limits, expiry, suspension, limiter and Telegram bot (standard library only)
import contextlib, datetime, fcntl, html, json, os, pwd, grp, re, secrets, shutil, subprocess, sys, time, uuid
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
DIRTY = os.environ.get("EG_DIRTY", "/var/lib/eyadtech/backup.dirty")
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


def mark_dirty():
    """ask systemd for a debounced backup (eyad-debounce-backup)"""
    if os.environ.get("EG_NO_BACKUP"):
        return
    with contextlib.suppress(OSError):
        os.makedirs(os.path.dirname(DIRTY), exist_ok=True)
        with open(DIRTY, "a"):
            os.utime(DIRTY)


def save_limits(d):
    write_lines(LIMITS, ["%s|%s|%d|%s" % (k[0], k[1], v[0], v[1]) for k, v in sorted(d.items())])
    mark_dirty()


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


def sync_vless(cfg):
    """vless-reality and vless-xhttp always mirror the vless-ws clients"""
    ibs = cfg.get("inbounds", [])
    src = next((i for i in ibs if i.get("tag") == "vless-ws"), None)
    if src is None:
        return
    base = [{"id": c["id"], "email": c["email"]} for c in src.get("settings", {}).get("clients", [])]
    for ib in ibs:
        if ib.get("tag") == "vless-reality":
            ib.setdefault("settings", {})["clients"] = [dict(c, flow="xtls-rprx-vision") for c in base]
        elif ib.get("tag") == "vless-xhttp":
            ib.setdefault("settings", {})["clients"] = [dict(c) for c in base]


def apply_xray(cfg):
    """test -> replace -> restart; the old config comes back if anything fails"""
    sync_vless(cfg)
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
        if over_quota(proto, name):
            raise Fail("data quota used up: raise the cap or reset usage")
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
        drop_row(QDB, proto, name)
        t = load_json(TRAFFIC, {})
        if t.pop("%s@%s" % (name, proto), None) is not None:
            write_file(TRAFFIC, json.dumps(t))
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
            if ss.get("network") in ("ws", "xhttp"):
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
        trial_tick(now)
        for proto, name, max_gb, used in quota_tick():
            try:
                suspend(proto, name, "quota")
            except Exception as e:
                print("quota suspend %s %s failed: %s" % (proto, name, e), flush=True)
                continue
            self.pending.append(quota_alert(proto, name, max_gb, used))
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
# ------------------------------ data quota ----------------------------------
QDB = APP + "/user_quotas.db"               # proto|name|max_gb|used_bytes   (0 = unlimited)
TRAFFIC = APP + "/xray_traffic.json"        # cumulative up/down, because the poll resets Xray
TRIALS = APP + "/trials.json"               # {"proto:name": [end_epoch, expiry_marker]}
STATE = os.environ.get("EG_STATE", "/var/lib/eyadtech")
SSH_BYTES = STATE + "/ssh_bytes.json"
XRAY_API = "127.0.0.1:10085"
MENU = os.environ.get("EG_MENU", "/usr/local/bin/menu")
GIB = 1073741824


def quotas():
    out = {}
    for line in read_lines(QDB):
        p = line.split("|")
        if len(p) >= 4 and p[2].isdigit() and p[3].isdigit():
            out[(p[0], p[1])] = [int(p[2]), int(p[3])]
    return out


def save_quotas(d):
    write_lines(QDB, ["%s|%s|%d|%d" % (k[0], k[1], v[0], v[1]) for k, v in sorted(d.items())])


def over_quota(proto, name):
    rec = quotas().get((proto, name))
    return bool(rec) and rec[0] > 0 and rec[1] >= rec[0] * GIB


def quota_set(proto, name, max_gb=None, reset=False):
    """change the cap and/or usage; reactivates a quota-suspended account that is now under"""
    valid(proto, name)
    with locked():
        d = quotas()
        rec = d.get((proto, name), [0, 0])
        if max_gb is not None:
            rec[0] = max(0, max_gb)
        if reset:
            rec[1] = 0
        d[(proto, name)] = rec
        save_quotas(d)
    mark_dirty()
    st = status_of(proto, name)
    if not over_quota(proto, name) and (st == "quota" or (st == "expired" and not is_expired(proto, name))):
        restore(proto, name)


def xray_poll():
    """{(proto, name): [up, down]} since the previous poll"""
    r = run("xray", "api", "statsquery", "-s", XRAY_API, "-pattern", "user>>>", "-reset")
    if r.returncode != 0 or not r.stdout.strip():
        return {}
    try:
        stats = json.loads(r.stdout).get("stat") or []
    except ValueError:
        return {}
    out = {}
    for s in stats:
        p = str(s.get("name", "")).split(">>>")
        if len(p) != 4 or p[0] != "user" or "@" not in p[1]:
            continue
        name, proto = p[1].rsplit("@", 1)
        if proto in PROTOS and NAME_RE.match(name):
            out.setdefault((proto, name), [0, 0])[0 if p[3] == "uplink" else 1] += int(s.get("value") or 0)
    return out


def ssh_port():
    for line in read_lines("/etc/ssh/sshd_config"):
        f = line.split()
        if len(f) == 2 and f[0] == "Port" and f[1].isdigit():
            return f[1]
    return "22"


def ssh_bytes():
    """{(proto, name): new bytes} from the kernel counters of each sshd client socket"""
    pids = {}
    for line in run("ps", "-eo", "pid=,args=").stdout.split("\n"):
        m = re.match(r"\s*(\d+)\s+sshd(?:-session)?: ([A-Za-z0-9_-]+)(?:@\S+)?\s*$", line)
        if m and ssh_managed(m.group(2)):
            pids[m.group(1)] = m.group(2)
    r = run("ss", "-Htinp", "state", "established", "( sport = :%s )" % ssh_port())
    if r.returncode != 0:
        return {}
    socks, cur = {}, None
    for line in r.stdout.split("\n"):
        if line and not line[0].isspace():
            f = line.split()
            user = next((pids[p] for p in re.findall(r"pid=(\d+)", line) if p in pids), None)
            cur = (user, "%s|%s" % (f[2], f[3])) if user and len(f) >= 4 else None
        elif cur:
            vals = dict(re.findall(r"\b(bytes_sent|bytes_acked|bytes_received):(\d+)", line))
            total = int(vals.get("bytes_acked", vals.get("bytes_sent", 0))) + int(vals.get("bytes_received", 0))
            socks["%s|%s" % cur] = total
            cur = None
    first = not os.path.exists(SSH_BYTES)        # first run ever: only take a baseline
    prev = load_json(SSH_BYTES, {})
    write_file(SSH_BYTES, json.dumps(socks))
    out = {}
    for key, total in socks.items():
        old = prev.get(key, 0)
        delta = 0 if first else (total - old if total >= old else total)
        k = ("ssh", key.split("|", 1)[0])
        out[k] = out.get(k, 0) + delta
    return out


def quota_tick():
    """add the new traffic to every account; returns [(proto, name, max_gb, used)] now over the cap"""
    with locked():
        xr, sh = xray_poll(), ssh_bytes()
        if xr:
            t = load_json(TRAFFIC, {})
            for (proto, name), (up, down) in xr.items():
                e = t.setdefault("%s@%s" % (name, proto), [0, 0])
                e[0] += up
                e[1] += down
            write_file(TRAFFIC, json.dumps(t))
        d, changed = quotas(), False
        for k, n in [(k, v[0] + v[1]) for k, v in xr.items()] + list(sh.items()):
            if n > 0:
                d.setdefault(k, [0, 0])[1] += n
                changed = True
        if changed:
            save_quotas(d)
    lim = limits()
    return [(k[0], k[1], v[0], v[1]) for k, v in d.items()
            if v[0] > 0 and v[1] >= v[0] * GIB and lim.get(k, [0, "active"])[1] == "active"]


def quota_alert(proto, name, max_gb, used):
    text = ("📦 <b>Data quota reached: account suspended</b>\n<b>Server:</b> <code>%s</code>\n"
            "<b>Username:</b> <code>%s</code>\n<b>Protocol:</b> %s\n<b>Used:</b> %.2f / %d GB") % (
        server_ip(), html.escape(name), LABEL[proto], used / GIB, max_gb)
    kb = [[("🔄 تجديد + تصفير الكوطا", "resetquota:%s:%s" % (proto, name))],
          [("🗑️ حذف", "delete:%s:%s" % (proto, name))]]
    return {"chat_id": env().get("CHAT_ID", ""), "parse_mode": "HTML", "text": text, "reply_markup": markup(kb)}


# ------------------------------- admin bot ----------------------------------
def markup(rows):
    return json.dumps({"inline_keyboard": [[{"text": t, "callback_data": c} for t, c in r] for r in rows]},
                      ensure_ascii=False)


def send(text, rows=None, code=False):
    chunks = [text[i:i + 3000] for i in range(0, len(text), 3000)] or [""]
    for i, c in enumerate(chunks):
        p = {"chat_id": env().get("CHAT_ID", ""), "parse_mode": "HTML",
             "text": "<code>%s</code>" % html.escape(c) if code else c}
        if rows and i == len(chunks) - 1:
            p["reply_markup"] = markup(rows)
        api("sendMessage", p)


def send_document(path, caption=""):
    boundary = "eyad" + secrets.token_hex(12)
    body = b""
    for k, v in (("chat_id", env().get("CHAT_ID", "")), ("caption", caption)):
        body += ('--%s\r\nContent-Disposition: form-data; name="%s"\r\n\r\n%s\r\n' % (boundary, k, v)).encode()
    with open(path, "rb") as f:
        body += ('--%s\r\nContent-Disposition: form-data; name="document"; filename="%s"\r\n'
                 'Content-Type: application/x-openvpn-profile\r\n\r\n' % (boundary, os.path.basename(path))).encode()
        body += f.read() + ("\r\n--%s--\r\n" % boundary).encode()
    req = urllib.request.Request("https://api.telegram.org/bot%s/sendDocument" % env().get("BOT_TOKEN", ""),
                                 data=body, headers={"Content-Type": "multipart/form-data; boundary=" + boundary})
    with urllib.request.urlopen(req, timeout=60) as r:
        r.read()


def panel():
    send("🛠 <b>EYAD TECH</b>  <code>%s</code>" % html.escape(server_ip()), [
        [("⚡ تجربة 1h", "pick:1h"), ("📅 أسبوع 7d", "pick:7d"), ("📆 شهر 30d", "pick:30d")],
        [("🔄 تجديد حساب", "renewlist:0")],
        [("📊 حالة السيرفر", "status:0")],
        [("🔐 نسخة احتياطية الآن", "backup:0")]])


PLANS = {"1h": ("trial", 1), "7d": ("week", 7), "30d": ("month", 30)}


def day(offset_days):
    return (datetime.date.today() + datetime.timedelta(days=offset_days)).isoformat()


def shadow_day(name):
    f = run("getent", "shadow", name).stdout.strip().split(":")
    return int(f[7]) if len(f) > 7 and f[7].isdigit() else None


def marker(proto, name):
    if proto == "ssh":
        return str(shadow_day(name))
    return xusers().get((proto, name), [""])[0]


def create_account(kind, plan):
    """kind: ssh | vless | ovpn  -> (proto, name, secret)"""
    prefix, days = PLANS[plan]
    if plan == "1h":
        days = 1                       # the date is a safety net; the trial timer cuts after one hour
    name = "%s-%s" % (prefix, secrets.token_hex(3))
    proto = "vless" if kind == "vless" else "ssh"
    with locked():
        if proto == "ssh":
            secret = secrets.token_hex(5)
            if run("useradd", "-M", "-s", "/bin/false", name).returncode != 0:
                raise Fail("useradd failed")
            if (run("chpasswd", stdin="%s:%s\n" % (name, secret)).returncode != 0
                    or run("chage", "-E", day(days), name).returncode != 0):
                run("userdel", name)
                raise Fail("could not set the password / expiry")
            acc = APP + "/ssh_accounts.db"
            write_lines(acc, read_lines(acc) + ["%s|%s|%s" % (name, day(0), secret)])
        else:
            secret = str(uuid.uuid4())
            cfg = load_xray()
            clients(cfg, proto).append({"id": secret, "email": "%s@%s" % (name, proto)})
            apply_xray(cfg)
            write_lines(XDB, read_lines(XDB) + ["%s|%s|%s|active" % (proto, name, day(days))], 0o644)
        set_limit(proto, name, maxdev=1, status="active")
        if plan == "1h":
            t = load_json(TRIALS, {})
            t["%s:%s" % (proto, name)] = [time.time() + 3600, marker(proto, name)]
            write_file(TRIALS, json.dumps(t))
    mark_dirty()
    return proto, name, secret


def drop_trial(proto, name):
    with locked():
        t = load_json(TRIALS, {})
        if t.pop("%s:%s" % (proto, name), None) is not None:
            write_file(TRIALS, json.dumps(t))


def trial_tick(now=None):
    now = now or time.time()
    for key, (end, mark) in load_json(TRIALS, {}).items():
        if now < end:
            continue
        proto, name = key.split(":", 1)
        try:
            exists = ssh_managed(name) if proto == "ssh" else (proto, name) in xusers()
            if exists and marker(proto, name) == mark:       # not renewed from the menu meanwhile
                if proto == "ssh":
                    run("chage", "-E", day(-1), name)
                else:
                    set_xray_expiry(proto, name, day(-1))
                suspend(proto, name, "expired")
            drop_trial(proto, name)
        except Exception as e:
            print("trial %s: %s" % (key, e), flush=True)


def set_xray_expiry(proto, name, exp):
    with locked():
        d = xusers()
        if (proto, name) not in d:
            raise Fail("account not found")
        d[(proto, name)][0] = exp
        write_lines(XDB, ["%s|%s|%s|%s" % (k[0], k[1], v[0], v[1]) for k, v in d.items()], 0o644)


def renew(proto, name, days):
    valid(proto, name)
    if proto == "ssh":
        if not ssh_managed(name):
            raise Fail("account not found")
        today = int(time.time() // 86400)
        base = max(today, shadow_day(name) or today)
        exp = time.strftime("%Y-%m-%d", time.gmtime((base + days) * 86400))
        if run("chage", "-E", exp, name).returncode != 0:
            raise Fail("chage failed")
    else:
        cur = xusers().get((proto, name))
        if not cur:
            raise Fail("account not found")
        base = max(day(0), cur[0])
        exp = (datetime.date.fromisoformat(base) + datetime.timedelta(days=days)).isoformat()
        set_xray_expiry(proto, name, exp)
    drop_trial(proto, name)
    mark_dirty()
    if over_quota(proto, name):
        return "Expiry %s, but the data quota is used up: reset it to reactivate." % exp
    restore(proto, name)
    return "Renewed until %s" % exp


def renew_list(page):
    rows = [r for r in all_accounts() if r[3] != "active"]
    if not rows:
        return send("✅ لا توجد حسابات منتهية أو موقوفة.")
    page = max(0, min(page, (len(rows) - 1) // 8))
    kb = []
    for proto, name, _, st in rows[page * 8:page * 8 + 8]:
        kb.append([("%s · %s (%s)" % (LABEL[proto], name, st), "info:%s:%s" % (proto, name))])
        kb.append([("+7d", "renew7:%s:%s" % (proto, name)), ("+30d", "renew30:%s:%s" % (proto, name)),
                   ("♻️ كوطا", "resetquota:%s:%s" % (proto, name))])
    nav = []
    if page:
        nav.append(("◀️", "renewlist:%d" % (page - 1)))
    if (page + 1) * 8 < len(rows):
        nav.append(("▶️", "renewlist:%d" % (page + 1)))
    send("🔄 <b>تجديد حساب</b> (%d)" % len(rows), kb + ([nav] if nav else []))


def cpu_percent():
    def sample():
        with open("/proc/stat") as f:
            v = [int(x) for x in f.readline().split()[1:9]]
        return sum(v), v[3] + v[4]
    t1, i1 = sample()
    time.sleep(0.5)
    t2, i2 = sample()
    return 100.0 * (1 - (i2 - i1) / max(1, t2 - t1))


def status_text():
    mem = {x.split(":")[0]: int(x.split()[1]) for x in read_lines("/proc/meminfo")}
    used = (mem["MemTotal"] - mem.get("MemAvailable", 0)) // 1024
    disk = shutil.disk_usage("/")
    up = int(float(read_lines("/proc/uptime")[0].split()[0]))
    online = run(MENU, "--online-count").stdout.strip() or "?"
    vps = run(MENU, "--vps-short").stdout.strip() or "Not set"
    return ("📊 <b>حالة السيرفر</b>\n<b>CPU:</b> %.0f%%\n<b>RAM:</b> %d / %d MB\n<b>Disk:</b> %.1f / %.1f GB\n"
            "<b>Uptime:</b> %dd %dh %dm\n<b>Online:</b> %s\n<b>VPS:</b> %s") % (
        cpu_percent(), used, mem["MemTotal"] // 1024, disk.used / GIB, disk.total / GIB,
        up // 86400, up % 86400 // 3600, up % 3600 // 60, html.escape(online), html.escape(vps))


def make_and_send(kind, plan):
    if kind == "ovpn":
        r = run(MENU, "--ovpn-export")
        if r.returncode != 0:
            raise Fail("OpenVPN is not installed (menu -> 8)")
        files = r.stdout.split()
    proto, name, secret = create_account(kind, plan)
    card = run(MENU, "--account-card", "openvpn" if kind == "ovpn" else proto, name, secret).stdout.strip()
    send("✅ <b>%s</b> · %s" % (html.escape(name), plan))
    send(card or "Username : %s\nSecret   : %s" % (name, secret), code=True)
    if kind == "ovpn":
        for path in files:
            send_document(path, "%s / %s" % (name, secret))


def admin_action(action, proto, arg):
    """buttons added in r2; returns True when the data was one of them"""
    if action == "pick" and proto in PLANS:
        send("اختر البروتوكول (%s)" % proto,
             [[("SSH", "mk:ssh:%s" % proto), ("VLESS", "mk:vless:%s" % proto), ("OpenVPN", "mk:ovpn:%s" % proto)]])
    elif action == "mk" and proto in ("ssh", "vless", "ovpn") and arg in PLANS:
        make_and_send(proto, arg)
    elif action == "renewlist" and proto.isdigit():
        renew_list(int(proto))
    elif action == "status":
        send(status_text())
    elif action == "backup":
        subprocess.Popen([MENU, "--auto-backup"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)
        send("🔐 Backup started in the background.")
    elif action in ("renew7", "renew30") and proto in LABEL and NAME_RE.match(arg):
        send("%s: %s" % (html.escape(arg), renew(proto, arg, int(action[5:]))))
    elif action == "resetquota" and proto in LABEL and NAME_RE.match(arg):
        if is_expired(proto, arg):               # "renew + reset": an expired account also gets 30 days
            quota_set(proto, arg, reset=True)
            send("%s: %s, quota reset" % (html.escape(arg), renew(proto, arg, 30)))
        else:
            quota_set(proto, arg, reset=True)
            send("♻️ %s: quota reset" % html.escape(arg))
    elif action == "info" and proto in LABEL and NAME_RE.match(arg):
        q = quotas().get((proto, arg), [0, 0])
        send("%s · %s\nData: %.2f / %s GB" % (LABEL[proto], html.escape(arg), q[1] / GIB, q[0] or "∞"))
    else:
        return False
    return True


def handle_message(msg):
    if not authorised({"message": msg}):
        return
    words = str(msg.get("text", "")).split()
    if words and words[0].split("@")[0].lower() in ("/menu", "/start"):
        panel()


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
    if parts[0] not in ("reactivate", "delete"):
        answer("…")
        try:
            if not admin_action(parts[0], parts[1] if len(parts) > 1 else "", parts[2] if len(parts) > 2 else ""):
                send("Unknown button")
        except Exception as e:
            send("❌ " + html.escape(str(e) if isinstance(e, Fail) else type(e).__name__))
        return
    if len(parts) != 3 or parts[0] not in ("reactivate", "delete") or parts[1] not in LABEL or not NAME_RE.match(parts[2]):
        return answer("Unknown button")
    action, proto, name = parts
    rec = limits().get((proto, name))
    if not rec or rec[1] not in ("limit", "quota"):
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
                                         "allowed_updates": json.dumps(["message", "callback_query"])}, timeout=70)
            for u in updates or []:
                write_lines(offfile, [str(u["update_id"] + 1)])
                if "message" in u:
                    try:
                        handle_message(u["message"])
                    except Exception as e:
                        print("message: %s" % type(e).__name__, flush=True)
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
            q = quotas()
            q[(a[1], a[2])] = [0, 0]                 # a new account never inherits old usage
            save_quotas(q)
    elif cmd == "quota-set":
        quota_set(a[1], a[2], max_gb=int(a[3]), reset="--reset" in a)
    elif cmd == "quota-list":
        for (p, n), (m, used) in sorted(quotas().items()):
            print("%s|%s|%d|%d" % (p, n, m, used))
    elif cmd == "quota-over":
        sys.exit(0 if over_quota(a[1], a[2]) else 1)
    elif cmd == "traffic-json":
        print(json.dumps({"stat": [{"name": "user>>>%s>>>traffic>>>%s" % (email, way), "value": v[i]}
                                   for email, v in load_json(TRAFFIC, {}).items()
                                   for i, way in enumerate(("uplink", "downlink"))]}))
    elif cmd == "traffic-reset":
        with locked():
            write_file(TRAFFIC, "{}")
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
    [[ -n "$newly" ]] && save_on_change_backup
    sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
    for s in $(pro_services); do
        if ! pro_config_ok "$s"; then failed+="$s(config) "; continue; fi
        systemctl restart "$s" 2>>"$WD_LOG" || failed+="$s "
    done
    ovpn_nat_refresh
    sleep 5
    for s in $(pro_services); do
        [[ " $failed" == *" $s "* ]] && continue
        pro_healthy "$s" || failed+="$s "
    done
    exec 9>&-
    vps_check
    while IFS='|' read -r p n m st; do
        case "$st" in active) active=$((active+1)) ;; expired) expired=$((expired+1)) ;; limit|quota|suspended) susp=$((susp+1)) ;; esac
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
    local i p n m st v gb used cur k
    local -A cap=()
    local -a rows=()
    while true; do
        ui_page "PRO TOOLS  ›  DEVICE & DATA LIMITS"
        mapfile -t rows < <(eg list)
        cap=()
        while IFS='|' read -r p n gb used; do cap["$p:$n"]="$gb $used"; done < <(eg quota-list)
        ui_thead "#" "Username" "State"
        for i in "${!rows[@]}"; do
            IFS='|' read -r p n m st <<< "${rows[$i]}"
            (( m > 0 )) || m="no limit"
            read -r gb used <<< "${cap[$p:$n]:-0 0}"
            k="$(awk -v u="$used" 'BEGIN{printf "%.2f", u/1073741824}')/$([[ $gb -gt 0 ]] && echo "$gb" || echo -)"
            ui_trow "$((i+1))" "$n" "$(eg_state_label "$st")" "${p^^} · devices $m · data $k GB"
        done
        (( ${#rows[@]} )) || info "No accounts yet."
        echo; ui_in "Number to edit (empty = back)" v
        [[ -z "$v" || "${v,,}" == menu ]] && return
        [[ "$v" =~ ^[0-9]+$ ]] && (( v >= 1 && v <= ${#rows[@]} )) || { err "Invalid number."; sleep 1; continue; }
        IFS='|' read -r p n m st <<< "${rows[$((v-1))]}"
        info "0 = unlimited"
        ask_num "Max simultaneous devices" "${m/no limit/0}" 0 100 || { pause; continue; }
        if eg limit-set "$p" "$n" "$NUM"; then ok "Saved for $n."; else err "Could not save."; fi
        read -r cur _ <<< "${cap[$p:$n]:-0 0}"
        ask_num "Max Data GB (0 = unlimited)" "$cur" 0 9999999 || { pause; continue; }
        local -a ropt=()
        confirm "Reset used data to 0?" && ropt=(--reset)
        if eg quota-set "$p" "$n" "$NUM" "${ropt[@]}"; then ok "Data cap saved."; else err "Data cap saved, account not reactivated."; fi
        sleep 1
    done
}

# ============================================================================
#  v4.0: UDPGW (source build) · VLESS Reality + XHTTP · Hysteria v1.3.5 · telemetry
# ============================================================================
UDPGW_BIN="/usr/local/bin/badvpn-udpgw"
UDPGW_UNIT="/etc/systemd/system/eyad-udpgw.service"
BADVPN_REPO="https://github.com/ambrop72/badvpn.git"

ssh_allow_forwarding() {   # UDPGW is reached through SSH local forwarding
    local f
    for f in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
        [[ -f "$f" ]] || continue
        sed -i -E 's/^([[:space:]]*)AllowTcpForwarding[[:space:]]+no\b.*/\1AllowTcpForwarding yes/I' "$f"
    done
    grep -qiE '^[[:space:]]*AllowTcpForwarding' /etc/ssh/sshd_config || sed -i '1i AllowTcpForwarding yes' /etc/ssh/sshd_config
    mkdir -p /run/sshd
    sshd -t || return 1
    systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true
}

udpgw_build() {   # skipped when the binary is already there
    [[ -x "$UDPGW_BIN" ]] && return 0
    local t rc
    DEBIAN_FRONTEND=noninteractive apt-get install -y git cmake build-essential || return 1
    t="$(mktemp -d)" || return 1
    (
        git clone --depth 1 "$BADVPN_REPO" "$t/badvpn" || exit 1
        mkdir -p "$t/badvpn/build" && cd "$t/badvpn/build" || exit 1
        # the policy flag lets CMake 4.x accept this old project; older CMake ignores it
        cmake .. -DBUILD_NOTHING_BY_DEFAULT=1 -DBUILD_UDPGW=1 -DCMAKE_POLICY_VERSION_MINIMUM=3.5 || exit 1
        make -j"$(nproc)" || exit 1
        install -m 755 udpgw/badvpn-udpgw "$UDPGW_BIN"
    ); rc=$?
    rm -rf "$t"
    return $rc
}

udpgw_setup() {
    udpgw_build || { err "BadVPN UDPGW build failed (see $LOG_FILE)."; return 1; }
    cat > "$UDPGW_UNIT" <<UEOF
[Unit]
Description=EYAD TECH UDPGW (badvpn)
After=network.target

[Service]
User=nobody
ExecStart=$UDPGW_BIN --listen-addr 127.0.0.1:7300 --listen-addr 127.0.0.1:7200 --listen-addr 127.0.0.1:7100 --max-clients 1000 --max-connections-for-client 30
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
UEOF
    systemctl daemon-reload && systemctl enable eyad-udpgw && systemctl restart eyad-udpgw && sleep 1 && systemctl is-active --quiet eyad-udpgw
}

# ---------------------------- VLESS Reality + XHTTP -------------------------
# vless-ws is the single source of truth; the other two VLESS inbounds mirror it
VLESS_SYNC='if any(.inbounds[]?; .tag=="vless-ws") then
    ([.inbounds[] | select(.tag=="vless-ws") | .settings.clients[]? | {id,email}]) as $c
    | .inbounds |= map(
        if .tag=="vless-reality" then .settings.clients = ($c | map(. + {flow:"xtls-rprx-vision"}))
        elif .tag=="vless-xhttp" then .settings.clients = $c
        else . end)
  else . end'

reality_get() { sed -n "s/^$1=//p" "$REALITY_ENV" 2>/dev/null | head -1; }

reality_keys() {   # -> R_PRIV R_PUB (handles old and new "xray x25519" output)
    local out; out="$(xray x25519 2>/dev/null)" || return 1
    R_PRIV="$(awk '/^Private ?[Kk]ey/{print $NF; exit}' <<<"$out")"
    R_PUB="$(awk '/^(Public ?[Kk]ey|Password)/{print $NF; exit}' <<<"$out")"
    [[ -n "$R_PRIV" && -n "$R_PUB" ]]
}

reality_save() {   # sni private public shortid
    mkdir -p "$APP_DIR"
    ( umask 077; printf 'REALITY_SNI=%s\nREALITY_PRIVATE_KEY=%s\nREALITY_PUBLIC_KEY=%s\nREALITY_SHORT_ID=%s\n' "$1" "$2" "$3" "$4" > "$REALITY_ENV.tmp" ) \
        && mv -f "$REALITY_ENV.tmp" "$REALITY_ENV"
}

reality_ensure() {
    [[ -n "$(reality_get REALITY_PRIVATE_KEY)" && -n "$(reality_get REALITY_SHORT_ID)" ]] && return 0
    reality_keys || { echo "xray x25519 failed"; return 1; }
    reality_save "$REALITY_DEFAULT_SNI" "$R_PRIV" "$R_PUB" "$(openssl rand -hex 8)"
}

xray_upgrade_inbounds() {   # idempotent: (re)creates vless-reality + vless-xhttp, keeps every user
    [[ -f "$XRAY_CONF" ]] && jq -e '.inbounds[] | select(.tag=="vless-ws")' "$XRAY_CONF" >/dev/null 2>&1 || return 0
    reality_ensure || return 1
    local before after
    before="$(jq -S . "$XRAY_CONF")"
    xray_edit --arg sni "$(reality_get REALITY_SNI)" --arg key "$(reality_get REALITY_PRIVATE_KEY)" \
        --arg sid "$(reality_get REALITY_SHORT_ID)" --argjson rp "$PORT_REALITY" --argjson xp "$PORT_XHTTP" '
        .inbounds = ([.inbounds[] | select(.tag!="vless-reality" and .tag!="vless-xhttp")] + [
          { tag:"vless-reality", listen:"127.0.0.1", port:$rp, protocol:"vless",
            settings:{clients:[], decryption:"none"},
            streamSettings:{network:"tcp", security:"reality",
              realitySettings:{dest:($sni+":443"), serverNames:[$sni], privateKey:$key, shortIds:[$sid]},
              sockopt:{acceptProxyProtocol:true}} },
          { tag:"vless-xhttp", listen:"127.0.0.1", port:$xp, protocol:"vless",
            settings:{clients:[], decryption:"none"},
            streamSettings:{network:"xhttp", xhttpSettings:{path:"/xhttp", mode:"auto"},
              sockopt:{trustedXForwardedFor:["X-Eyad-Edge"]}} }
        ])' || return 1
    xray_edit '
        .routing.rules = ([(.routing.rules // [])[] | select(.protocol != ["bittorrent"])] +
          [{type:"field", protocol:["bittorrent"], outboundTag:"blocked"}])' || true
    after="$(jq -S . "$XRAY_CONF")"
    [[ "$before" == "$after" ]] && return 0
    restart_xray
}

reality_up() {
    systemctl is-active --quiet haproxy 2>/dev/null && grep -q 'bk_reality' "$HAP_CFG" 2>/dev/null \
        && jq -e '.inbounds[] | select(.tag=="vless-reality")' "$XRAY_CONF" >/dev/null 2>&1
}

link_reality() {   # id name   (always the server IP: Reality cannot pass a CDN)
    echo "vless://$1@$(get_ip):443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$(reality_get REALITY_SNI)&fp=chrome&pbk=$(reality_get REALITY_PUBLIC_KEY)&sid=$(reality_get REALITY_SHORT_ID)&type=tcp&headerType=none#$2-reality"
}
link_xhttp() {     # id name tls|none
    local h; h="$(get_host)"
    if [[ "$3" == tls ]]; then
        echo "vless://$1@${h}:443?encryption=none&security=tls&sni=${h}&alpn=http%2F1.1&type=xhttp&host=${h}&path=%2Fxhttp&mode=auto#$2-xhttp"
    else
        echo "vless://$1@${h}:80?encryption=none&security=none&type=xhttp&host=${h}&path=%2Fxhttp&mode=auto#$2-xhttp80"
    fi
}

vless_links_text() {   # id name     (plain text: also used by exports and the Telegram bot)
    local tls=0; tls_up && tls=1
    if reality_up; then echo "── REALITY · 443 ──"; link_reality "$1" "$2"
    else echo "── REALITY · 443 ──"; echo "not available (needs HAProxy with SSL on 443)"; fi
    echo
    if (( tls )); then echo "── XHTTP · 443 ──"; link_xhttp "$1" "$2" tls; echo; fi
    echo "── XHTTP · 80 ──"; link_xhttp "$1" "$2" none
    echo
    if (( tls )); then echo "── WEBSOCKET · 443 ──"; make_link vless "$1" "$2" tls; echo; fi
    echo "── WEBSOCKET · 80 ──"; make_link vless "$1" "$2" none
}

reality_menu() {
    local sni cur d sid
    ui_page "VLESS  ›  REALITY SNI / KEYS"
    reality_ensure || { err "Could not create Reality keys."; pause; return; }
    cur="$(reality_get REALITY_SNI)"
    ui_top; ui_kv "SNI" "$cur"; ui_kv "Public" "$(reality_get REALITY_PUBLIC_KEY)"; ui_kv "ShortId" "$(reality_get REALITY_SHORT_ID)"; ui_bot
    warn "Changing SNI or keys breaks existing Reality links."
    ui_in "New SNI [$REALITY_DEFAULT_SNI]" sni
    [[ "${sni,,}" == menu ]] && return
    sni="$(clean_domain "${sni:-$REALITY_DEFAULT_SNI}")"
    valid_domain "$sni" || { err "Invalid domain."; pause; return; }
    for d in $(domains_all); do
        [[ "$d" == "$sni" ]] && { err "Your own domain cannot be the Reality SNI (it would break TLS on 443)."; pause; return; }
    done
    if ! timeout 8 openssl s_client -connect "$sni:443" -servername "$sni" -tls1_3 </dev/null >/dev/null 2>&1; then
        err "$sni did not answer with TLS 1.3 from this server."; pause; return
    fi
    R_PRIV="$(reality_get REALITY_PRIVATE_KEY)"; R_PUB="$(reality_get REALITY_PUBLIC_KEY)"; sid="$(reality_get REALITY_SHORT_ID)"
    if confirm "Also generate NEW keys and shortId?"; then
        reality_keys || { err "Key generation failed."; pause; return; }
        sid="$(openssl rand -hex 8)"
    fi
    save_on_change_backup
    reality_save "$sni" "$R_PRIV" "$R_PUB" "$sid"
    if xray_upgrade_inbounds && haproxy_apply >>"$LOG_FILE" 2>&1; then ok "Reality updated: $sni. Re-send the links to users."
    else err "Update failed (see $LOG_FILE)."; fi
    pause
}

# ---------------------------- Hysteria v1.3.5 -------------------------------
hy_installed() { [[ -x "$HY_BIN" && -f "$HY_CONF" && -f "$HY_UNIT" ]]; }
hy_port() { local p=""; [[ -f "$HY_CONF" ]] && p="$(jq -r '.listen // empty' "$HY_CONF" 2>/dev/null)"; p="${p##*:}"; echo "${p:-$HY_DEFAULT_PORT}"; }
hy_obfs() { jq -r '.obfs // empty' "$HY_CONF" 2>/dev/null; }

hy_cert() {   # -> HY_CERT HY_KEY
    local d; d="$(get_domain)"
    if [[ -n "$d" && -f "/etc/letsencrypt/live/$d/fullchain.pem" ]]; then
        HY_CERT="/etc/letsencrypt/live/$d/fullchain.pem"; HY_KEY="/etc/letsencrypt/live/$d/privkey.pem"; return 0
    fi
    HY_CERT="$HY_DIR/self.crt"; HY_KEY="$HY_DIR/self.key"
    [[ -s "$HY_CERT" && -s "$HY_KEY" ]] && return 0
    mkdir -p "$HY_DIR"
    ( umask 077; openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=www.bing.com" -keyout "$HY_KEY" -out "$HY_CERT" 2>/dev/null )
}

hy_write_conf() {   # port obfs
    hy_cert || return 1
    ( umask 077; jq -n --arg l "0.0.0.0:$1" --arg c "$HY_CERT" --arg k "$HY_KEY" --arg o "$2" \
        '{listen:$l, protocol:"udp", cert:$c, key:$k, obfs:$o}' > "$HY_CONF.tmp" ) && mv -f "$HY_CONF.tmp" "$HY_CONF"
}

hy_sync_cert() {   # after a domain / certificate change
    hy_installed || return 0
    hy_cert || return 0
    [[ "$(jq -r .cert "$HY_CONF")" == "$HY_CERT" ]] && return 0
    hy_write_conf "$(hy_port)" "$(hy_obfs)" && systemctl try-restart eyad-hysteria
}

hy_download() {
    [[ -x "$HY_BIN" ]] && elf_ok "$HY_BIN" && return 0
    case "$(uname -m)" in x86_64|amd64) ;; *) echo "Hysteria module: x86_64 only"; return 1 ;; esac
    mkdir -p "$HY_DIR"
    curl -fL --retry 3 --max-time 180 "$HY_URL" -o "$HY_BIN.tmp" && elf_ok "$HY_BIN.tmp" \
        && chmod 755 "$HY_BIN.tmp" && mv -f "$HY_BIN.tmp" "$HY_BIN" || { rm -f "$HY_BIN.tmp"; return 1; }
}

hy_port_ok() {   # port
    valid_port "$1" || return 1
    case "$1" in 53|1194|5300|"$UDPC_DEFAULT_PORT") return 1 ;; esac
    [[ "$1" == "$(udpc_port)" || "$1" == "$(ovpn_port udp)" ]] && return 1
    [[ "$1" == "$(hy_port)" ]] && systemctl is-active --quiet eyad-hysteria && return 0
    ! ss -Hulnp "( sport = :$1 )" 2>/dev/null | grep -q .
}

hy_apply() {   # port obfs : write config + unit, open firewall, move UDP Custom out of the way
    hy_write_conf "$1" "$2" || return 1
    cat > "$HY_UNIT" <<UEOF
[Unit]
Description=EYAD TECH Hysteria v1.3.5
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$HY_BIN -c $HY_CONF server
WorkingDirectory=$HY_DIR
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
UEOF
    command -v ufw >/dev/null 2>&1 && ufw allow "$1/udp" >/dev/null 2>&1
    ovpn_udpc_refresh
    systemctl daemon-reload && systemctl enable eyad-hysteria >/dev/null 2>&1 && systemctl restart eyad-hysteria \
        && sleep 2 && systemctl is-active --quiet eyad-hysteria
}

hy_setup() {   # install / repair, keeping the current port and obfs
    local p o
    hy_download || return 1
    p="$(hy_port)"; o="$(hy_obfs)"; [[ -n "$o" ]] || o="$(openssl rand -hex 12)"
    hy_port_ok "$p" || { echo "UDP port $p is not available"; return 1; }
    rm -f "$APP_DIR/.no_hysteria"
    hy_apply "$p" "$o"
}
hy_auto() { [[ -f "$APP_DIR/.no_hysteria" ]] && return 0; hy_setup; }

hy_show() {
    local ip d sni insecure=0 p o
    hy_installed || { warn "Hysteria is not installed."; return; }
    ip="$(get_ip)"; p="$(hy_port)"; o="$(hy_obfs)"; d="$(get_domain)"
    if [[ "$(jq -r .cert "$HY_CONF")" == "$HY_DIR/self.crt" ]]; then sni="www.bing.com"; insecure=1; else sni="$d"; fi
    echo; ui_head "HYSTERIA v1 · URI"
    ui_val "$G" "hysteria://${ip}:${p}?protocol=udp&peer=${sni}&insecure=${insecure}&upmbps=20&downmbps=50&obfs=xplus&obfsParam=${o}#EYAD-Hysteria1"
    echo; ui_head "CLIENT JSON"
    jq -n --arg s "$ip:$p" --arg o "$o" --arg n "$sni" --argjson i "$insecure" \
        '{server:$s, protocol:"udp", obfs:$o, server_name:$n, insecure:($i==1), up_mbps:20, down_mbps:50, socks5:{listen:"127.0.0.1:1080"}}'
}

hy_menu() {
    local c p o
    while true; do
        ui_page "HYSTERIA v1.3.5"
        ui_top
        if systemctl is-active --quiet eyad-hysteria 2>/dev/null; then ui_row "${G}●${N} running on UDP ${W}$(hy_port)${N}"
        elif hy_installed; then ui_row "${R}●${N} installed, not running"
        else ui_row "${Y}○${N} not installed"; fi
        ui_bot
        ui_opts "1:Install / repair" "2:Status / log" "3:Restart" "4:Show URI / JSON" "5:Change obfs" "6:Change port" "7:Uninstall"
        ui_select c
        case "$c" in
            1) if hy_setup >>"$LOG_FILE" 2>&1; then ok "Hysteria is running."; else err "Failed (see $LOG_FILE)."; fi; pause ;;
            2) systemctl status eyad-hysteria --no-pager -n 10 2>&1 | cut -c1-150; pause ;;
            3) if systemctl restart eyad-hysteria; then ok "Restarted."; else err "Restart failed."; fi; pause ;;
            4) hy_show; pause ;;
            5) hy_installed || { warn "Install first."; pause; continue; }
               ui_in "New obfs (8-64 chars, empty = random)" o; [[ -n "$o" ]] || o="$(openssl rand -hex 12)"
               [[ "$o" =~ ^[A-Za-z0-9._-]{8,64}$ ]] || { err "Use letters, numbers . _ -"; pause; continue; }
               if hy_apply "$(hy_port)" "$o"; then save_on_change_backup; ok "Changed. Old client configs stop working."; hy_show; else err "Failed."; fi; pause ;;
            6) hy_installed || { warn "Install first."; pause; continue; }
               ask_num "New UDP port" "$(hy_port)" 1 65535 || { pause; continue; }; p="$NUM"
               hy_port_ok "$p" || { err "Port is reserved or busy."; pause; continue; }
               if hy_apply "$p" "$(hy_obfs)"; then save_on_change_backup; ok "Now on UDP $p."; else err "Failed."; fi; pause ;;
            7) confirm "Uninstall Hysteria?" && { systemctl disable --now eyad-hysteria >/dev/null 2>&1; rm -f "$HY_UNIT"; rm -rf "$HY_DIR"; touch "$APP_DIR/.no_hysteria"; systemctl daemon-reload; ok "Removed."; }; pause ;;
            menu) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# ---------------------------- Telemetry -------------------------------------
cpu_fast() {   # -> CPU_PCT, measured since the previous redraw (no 1 s wait)
    local a b c d e f g h t i
    if [[ -z "$CPU_PREV_T" ]]; then
        read -r _ a b c d e f g h _ < /proc/stat; CPU_PREV_T=$((a+b+c+d+e+f+g+h)); CPU_PREV_I=$((d+e)); sleep 0.3
    fi
    read -r _ a b c d e f g h _ < /proc/stat; t=$((a+b+c+d+e+f+g+h)); i=$((d+e))
    if (( t > CPU_PREV_T )); then CPU_PCT=$(( 100 * ((t-CPU_PREV_T) - (i-CPU_PREV_I)) / (t-CPU_PREV_T) )); else CPU_PCT=0; fi
    (( CPU_PCT < 0 )) && CPU_PCT=0
    CPU_PREV_T=$t; CPU_PREV_I=$i
}

count_online() {   # SSH sessions + Xray users seen in the access log during the last 2 minutes
    local s x=0 cut
    s="$(ps -eo args= 2>/dev/null | grep -E '^sshd(-session)?: [A-Za-z0-9_-]+(@[^ ]+)? *$' | grep -cvE ': root(@| |$)')"
    if [[ -r /var/log/xray/access.log ]]; then
        cut="$(date -d '-2 min' '+%Y/%m/%d %H:%M:%S')"
        x="$(tail -n 4000 /var/log/xray/access.log | awk -v c="$cut" '($1" "$2)>=c && / accepted .*email: /{u[$NF]=1} END{n=0; for(k in u) n++; print n}')"
    fi
    echo $(( ${s:-0} + ${x:-0} ))
}

vps_short() {
    local exp left
    [[ -f "$VPS_META" ]] || { echo "Not set (PRO TOOLS → 8)"; return; }
    vps_load
    exp="$(vps_epoch "$V_EXPIRY")"
    [[ -n "$exp" ]] || { echo "Not set (PRO TOOLS → 8)"; return; }
    left=$(( exp - $(date +%s) ))
    [[ "$V_PROVIDER" != "Not Set" ]] && printf '%s · ' "$V_PROVIDER"
    if (( left <= 0 )); then printf 'EXPIRED'; else printf '%dd %dh left' $(( left/86400 )) $(( left%86400/3600 )); fi
    [[ "$V_SET" == 1 ]] || printf ' (estimate)'
    echo
}

main "$@"
