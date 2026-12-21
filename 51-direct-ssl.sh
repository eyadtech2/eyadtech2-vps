#!/usr/bin/env bash
# EYAD TECH - modules/51-direct-ssl.sh : Direct SSL (SSH / WebSocket inside TLS) on its OWN port.
#
#  * extra HAProxy frontend "ft_direct_ssl" with its own certificate /etc/haproxy/certs/eyad-direct.pem
#    (self-signed 10 years, or Let's Encrypt for a DNS-only host name) - never the Cloudflare Origin one.
#    Same logic as 443: SSH- -> bk_ssh, HTTP -> bk_http, anything else -> bk_ssh.
#  * the core script calls eyad_haproxy_extra_cfg() while it writes haproxy.cfg, validates the candidate
#    with `haproxy -c` and, if HAProxy refuses the Direct block (bad certificate, port taken...), retries
#    WITHOUT it: 443 / 8443 keep running.
#  * the port is opened in UFW on enable, closed on disable, protected from "Close port / Delete rule",
#    and re-opened by the installer's firewall step.
# Settings (modules.conf): direct_ssl=0|1  direct_port  direct_cert=self|le  direct_host

EYAD_DIRECT_HOOK="${EYAD_DIRECT_HOOK:-/usr/local/bin/eyad-direct-deploy}"
EYAD_DIRECT_FAILED="${EYAD_DIRECT_FAILED:-$EYAD_ETC/.direct_failed}"

eyad_direct_port() {   # prints the port while Direct SSL is enabled
    local p
    [[ "$(eyad_conf_get direct_ssl 0)" == 1 ]] || return 0
    p="$(eyad_conf_get direct_port)"
    [[ "$p" =~ ^[0-9]+$ ]] && printf '%s' "$p"
    return 0
}

_eyad_direct_listener() { ss -Htlnp "( sport = :$1 )" 2>/dev/null; }

_eyad_direct_port_free() {   # free, or already held by HAProxy itself
    local l; l="$(_eyad_direct_listener "$1")"
    [[ -z "$l" || "$l" == *haproxy* ]]
}

eyad_direct_port_valid() {   # eyad_direct_port_valid <port>  -> sets EYAD_LAST_ERROR
    local p="$1" r sp
    [[ "$p" =~ ^[0-9]+$ ]] && (( p >= 1 && p <= 65535 )) || { EYAD_LAST_ERROR="the port must be a number between 1 and 65535"; return 1; }
    sp="$(awk '/^Port /{print $2; exit}' /etc/ssh/sshd_config 2>/dev/null)"
    for r in 22 53 80 443 5300 8080 8081 10000 10005 1194 1195 ${sp:-} $NGINX_EXTRA_PORTS $TLS_EXTRA_PORTS; do
        [[ "$p" == "$r" ]] && { EYAD_LAST_ERROR="port $p is used by another service of this server"; return 1; }
    done
    _eyad_direct_port_free "$p" || { EYAD_LAST_ERROR="port $p is already in use by another program"; return 1; }
}

# ----------------------------------------------------------------------------
#  Called by the core while it writes haproxy.cfg (inside its { } > file group)
# ----------------------------------------------------------------------------
eyad_haproxy_extra_cfg() {   # $1 = sshd port   $2 = 1 when IPv6 is available
    local port; port="$(eyad_direct_port)"
    [[ -n "$port" && -z "${EYAD_DIRECT_SKIP:-}" ]] || return 0
    if ! eyad_pem_check "$EYAD_DIRECT_PEM" >/dev/null 2>&1; then eyad_log WARN "direct ssl: certificate missing or invalid, frontend not generated"; return 0; fi
    if ! _eyad_direct_port_free "$port"; then eyad_log WARN "direct ssl: port $port is taken, frontend not generated"; return 0; fi
    EYAD_DIRECT_INCLUDED=1
    echo "frontend ft_direct_ssl"
    echo "    bind 0.0.0.0:$port ssl crt $EYAD_DIRECT_PEM"
    [[ "${2:-0}" == 1 ]] && echo "    bind :::$port v6only ssl crt $EYAD_DIRECT_PEM"
    echo "    mode tcp"
    echo "    tcp-request inspect-delay 2s"
    echo "    tcp-request content accept if { req.payload(0,4) -m str SSH- }"
    echo "    tcp-request content accept if HTTP"
    echo "    use_backend bk_ssh if { req.payload(0,4) -m str SSH- }"
    echo "    use_backend bk_http if HTTP"
    echo "    default_backend bk_ssh"
}

# ----------------------------------------------------------------------------
#  Firewall
# ----------------------------------------------------------------------------
eyad_direct_firewall() {   # eyad_direct_firewall open|close [port]
    local act="$1" p="${2:-$(eyad_direct_port)}"
    [[ "$p" =~ ^[0-9]+$ ]] || return 0
    command -v ufw >/dev/null 2>&1 || return 0
    if [[ "$act" == open ]]; then ufw allow "$p/tcp" >/dev/null 2>&1; else ufw --force delete allow "$p/tcp" >/dev/null 2>&1; fi
    return 0
}

# ----------------------------------------------------------------------------
#  Certificates
# ----------------------------------------------------------------------------
eyad_direct_make_self() {   # eyad_direct_make_self <host-or-ip>   (10 years, RSA 2048)
    local cn="$1" ip t san rc=0
    [[ "$cn" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || { EYAD_LAST_ERROR="invalid name for the certificate: $cn"; return 1; }
    ip="$(get_ip 2>/dev/null)"
    if [[ "$cn" =~ ^[0-9.]+$ ]]; then san="IP:$cn"; else san="DNS:$cn"; [[ "$ip" =~ ^[0-9.]+$ ]] && san+=",IP:$ip"; fi
    t="$(mktemp -d)" && chmod 700 "$t" || return 1
    cat > "$t/o.cnf" <<EOT
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = $cn
O = EYAD TECH
[v3]
subjectAltName = $san
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
EOT
    if openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 -keyout "$t/k.pem" -out "$t/c.pem" -config "$t/o.cnf" >/dev/null 2>&1; then
        ( umask 077; cat "$t/c.pem" "$t/k.pem" > "$t/all.pem" )
        eyad_safe_write "$EYAD_DIRECT_PEM" fn:eyad_pem_check "" 640 < "$t/all.pem" || rc=1
    else EYAD_LAST_ERROR="openssl could not create the certificate"; rc=1; fi
    command -v shred >/dev/null 2>&1 && shred -u "$t"/*.pem 2>/dev/null; rm -rf "$t"
    (( rc == 0 )) && getent group haproxy >/dev/null 2>&1 && chgrp haproxy "$EYAD_DIRECT_PEM" 2>/dev/null
    return $rc
}

_eyad_direct_write_hook() {   # certbot deploy hook: rebuild eyad-direct.pem when OUR lineage renews
    eyad_safe_write "$EYAD_DIRECT_HOOK" none "" 755 <<EOT
#!/bin/bash
# EYAD TECH - refresh the Direct SSL certificate after a Let's Encrypt renewal (certbot deploy hook)
CONF="$EYAD_CONF"; PEM="$EYAD_DIRECT_PEM"
[ -n "\$RENEWED_LINEAGE" ] || exit 0
want="\$(sed -n 's/^direct_host=//p' "\$CONF" 2>/dev/null | tail -1)"
mode="\$(sed -n 's/^direct_cert=//p' "\$CONF" 2>/dev/null | tail -1)"
[ "\$mode" = le ] && [ "\$(basename "\$RENEWED_LINEAGE")" = "\$want" ] || exit 0
cat "\$RENEWED_LINEAGE/fullchain.pem" "\$RENEWED_LINEAGE/privkey.pem" > "\$PEM.new" || exit 1
openssl x509 -in "\$PEM.new" -noout -checkend 0 || { rm -f "\$PEM.new"; exit 1; }
chmod 640 "\$PEM.new"; getent group haproxy >/dev/null 2>&1 && chgrp haproxy "\$PEM.new"
mv -f "\$PEM.new" "\$PEM"
systemctl is-active --quiet haproxy && systemctl reload haproxy
exit 0
EOT
}

_eyad_direct_renew_timer() {   # weekly renewal of OUR lineage only (works while certbot.timer is off in Origin mode)
    local host="$1" d="$EYAD_SYSTEMD_DIR"
    eyad_safe_write "$d/eyad-direct-renew.service" none "" 644 <<EOT || return 1
[Unit]
Description=EYAD TECH Direct SSL certificate renewal

[Service]
Type=oneshot
ExecStart=/usr/bin/certbot renew --cert-name $host --quiet
EOT
    eyad_safe_write "$d/eyad-direct-renew.timer" none "" 644 <<EOT || return 1
[Unit]
Description=EYAD TECH Direct SSL renewal (weekly)

[Timer]
OnCalendar=weekly
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
EOT
    systemctl daemon-reload && systemctl enable --now eyad-direct-renew.timer >/dev/null 2>&1
}

eyad_direct_make_le() {   # eyad_direct_make_le <host> [email]   (a DNS-only host name, not a Cloudflare-proxied one)
    local h="${1,,}" email="${2:-}" n live
    local -a mail_opt=(--register-unsafely-without-email)
    [[ -n "$email" ]] && mail_opt=(-m "$email")
    command -v certbot >/dev/null 2>&1 || { EYAD_LAST_ERROR="certbot is not installed"; return 1; }
    [[ "$h" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]] || { EYAD_LAST_ERROR="invalid host name"; return 1; }
    while IFS= read -r n; do
        [[ "$n" == "$h" ]] && { EYAD_LAST_ERROR="$h is already one of your Cloudflare-proxied domains: use a separate DNS-only host name (e.g. direct.yourdomain.com)"; return 1; }
    done < <(domains_all)
    check_domain_dns "$h" || { EYAD_LAST_ERROR="$h must point to this server with DNS only (grey cloud)"; return 1; }
    mkdir -p /var/www/eyad-acme
    _eyad_direct_write_hook || return 1
    certbot certonly --webroot -w /var/www/eyad-acme --cert-name "$h" -d "$h" --non-interactive --agree-tos \
        "${mail_opt[@]}" --deploy-hook "$EYAD_DIRECT_HOOK" >>"${LOG_FILE:-/dev/null}" 2>&1 \
        || { EYAD_LAST_ERROR="Let's Encrypt refused the request (see the installer log)"; return 1; }
    live="$EYAD_LE_DIR/live/$h"
    [[ -s "$live/fullchain.pem" && -s "$live/privkey.pem" ]] || { EYAD_LAST_ERROR="certificate files not found after the request"; return 1; }
    cat "$live/fullchain.pem" "$live/privkey.pem" | eyad_safe_write "$EYAD_DIRECT_PEM" fn:eyad_pem_check "" 640 || return 1
    getent group haproxy >/dev/null 2>&1 && chgrp haproxy "$EYAD_DIRECT_PEM" 2>/dev/null
    _eyad_direct_renew_timer "$h"
}

# ----------------------------------------------------------------------------
#  Live proof: the port answers with OUR certificate and SSH works inside TLS
# ----------------------------------------------------------------------------
_eyad_direct_probe() {   # _eyad_direct_probe <port>
    local port="$1" sni want got r i
    sni="$(eyad_conf_get direct_host)"; [[ -n "$sni" ]] || sni="$(get_domain)"; [[ -n "$sni" ]] || sni=direct
    want="$(eyad_fp "$EYAD_DIRECT_PEM")"
    for (( i = 0; i < ${EYAD_VERIFY_TRIES:-6}; i++ )); do
        got="$(eyad_live_fp 127.0.0.1 "$port" "$sni")"
        [[ -n "$want" && "$want" == "$got" ]] && break
        sleep "${EYAD_VERIFY_SLEEP:-1}"
    done
    [[ -n "$want" && "$want" == "$got" ]] || { EYAD_LAST_ERROR="port $port does not answer with the Direct SSL certificate"; return 1; }
    if declare -F ssl_ssh_probe >/dev/null; then
        r="$(ssl_ssh_probe 127.0.0.1 "$port" "$sni" send)"
        [[ "$r" == OK* ]] || { EYAD_LAST_ERROR="TLS works but SSH does not answer inside it: $r"; return 1; }
    fi
}

# ----------------------------------------------------------------------------
#  Enable / change / disable   (everything is rolled back if the proof fails)
# ----------------------------------------------------------------------------
_eyad_direct_443() { eyad_live_fp 127.0.0.1 443 "$(get_domain)"; }

eyad_direct_enable() {   # eyad_direct_enable <port> <self|le|keep> [host-or-ip] [email]
    local port="$1" mode="$2" host="${3:-}" email="${4:-}" had_pem=0 ok=1 fp443 old_on old_port old_cert old_host cfg_bak=""
    eyad_direct_port_valid "$port" || return 1
    [[ "$mode" == keep || -n "$host" ]] || host="$(get_domain)"; [[ -n "$host" ]] || host="$(get_ip)"
    eyad_lock config 60 || { EYAD_LAST_ERROR="another change is in progress"; return 1; }
    old_on="$(eyad_conf_get direct_ssl 0)"; old_port="$(eyad_conf_get direct_port)"
    old_cert="$(eyad_conf_get direct_cert)"; old_host="$(eyad_conf_get direct_host)"
    [[ -f "$EYAD_DIRECT_PEM" ]] && had_pem=1
    fp443="$(_eyad_direct_443)"
    cfg_bak="$(eyad_backup_file "$EYAD_HAP_CFG")"

    case "$mode" in
        self) eyad_direct_make_self "$host" || ok=0 ;;
        le)   eyad_direct_make_le "$host" "$email" || ok=0 ;;
        keep) eyad_pem_check "$EYAD_DIRECT_PEM" >/dev/null 2>&1 || { EYAD_LAST_ERROR="no valid Direct SSL certificate yet"; ok=0; } ;;
        *)    EYAD_LAST_ERROR="unknown certificate mode"; ok=0 ;;
    esac
    if (( ok )); then
        [[ "$mode" == keep ]] || { eyad_conf_set direct_cert "$mode"; eyad_conf_set direct_host "$host"; }
        eyad_conf_set direct_port "$port"; eyad_conf_set direct_ssl 1
        eyad_direct_firewall open "$port"
        rm -f "$EYAD_DIRECT_FAILED"
        haproxy_apply >>"${LOG_FILE:-/dev/null}" 2>&1 || { EYAD_LAST_ERROR="HAProxy could not apply the new configuration"; ok=0; }
        [[ -f "$EYAD_DIRECT_FAILED" ]] && { EYAD_LAST_ERROR="HAProxy refused the Direct SSL frontend (certificate or port); 443 was kept running"; ok=0; }
    fi
    (( ok )) && { _eyad_direct_probe "$port" || ok=0; }
    if (( ok )) && [[ -n "$fp443" ]]; then
        [[ "$(_eyad_direct_443)" == "$fp443" ]] || { EYAD_LAST_ERROR="port 443 changed its certificate: rolled back"; ok=0; }
    fi
    if (( ! ok )); then
        local why="${EYAD_LAST_ERROR:-enabling Direct SSL failed}"
        eyad_conf_set direct_ssl "${old_on:-0}"
        if [[ -n "$old_port" ]]; then eyad_conf_set direct_port "$old_port"; else eyad_conf_del direct_port; fi
        if [[ -n "$old_cert" ]]; then eyad_conf_set direct_cert "$old_cert"; else eyad_conf_del direct_cert; fi
        if [[ -n "$old_host" ]]; then eyad_conf_set direct_host "$old_host"; else eyad_conf_del direct_host; fi
        if (( had_pem )); then eyad_restore_file "$EYAD_DIRECT_PEM"; else rm -f "$EYAD_DIRECT_PEM"; fi
        [[ "$old_port" == "$port" && "$old_on" == 1 ]] || eyad_direct_firewall close "$port"
        [[ -n "$cfg_bak" ]] && eyad_restore_file "$EYAD_HAP_CFG" "$cfg_bak"
        haproxy_apply >>"${LOG_FILE:-/dev/null}" 2>&1
        EYAD_LAST_ERROR="$why"; eyad_log ERROR "direct ssl enable rolled back: ${why//$'\n'/ | }"
        eyad_unlock config; return 1
    fi
    [[ -n "$old_port" && "$old_port" != "$port" && "$old_on" == 1 ]] && eyad_direct_firewall close "$old_port"
    eyad_log INFO "direct ssl enabled on $port ($(eyad_conf_get direct_cert))"
    eyad_unlock config
}

eyad_direct_disable() {
    local port fp443 ok=1
    port="$(eyad_direct_port)"
    [[ -n "$port" ]] || { EYAD_LAST_ERROR="Direct SSL is not enabled"; return 1; }
    eyad_lock config 60 || { EYAD_LAST_ERROR="another change is in progress"; return 1; }
    fp443="$(_eyad_direct_443)"
    eyad_conf_set direct_ssl 0
    haproxy_apply >>"${LOG_FILE:-/dev/null}" 2>&1 || { EYAD_LAST_ERROR="HAProxy could not apply the new configuration"; ok=0; }
    (( ok )) && [[ -n "$fp443" && "$(_eyad_direct_443)" != "$fp443" ]] && { EYAD_LAST_ERROR="port 443 changed unexpectedly"; ok=0; }
    if (( ! ok )); then eyad_conf_set direct_ssl 1; haproxy_apply >>"${LOG_FILE:-/dev/null}" 2>&1; eyad_unlock config; return 1; fi
    eyad_direct_firewall close "$port"
    eyad_log INFO "direct ssl disabled (was $port)"
    eyad_unlock config
}

# re-apply after a restore on a new VPS (firewall + HAProxy; the certificate comes back with the archive)
eyad_direct_reapply() {
    local p; p="$(eyad_direct_port)"; [[ -n "$p" ]] || return 0
    eyad_direct_firewall open "$p"
    return 0
}

# ----------------------------------------------------------------------------
#  Screens
# ----------------------------------------------------------------------------
_eyad_direct_cert_line() {
    local end days
    [[ -f "$EYAD_DIRECT_PEM" ]] || { echo "no certificate yet"; return; }
    end="$(openssl x509 -in "$EYAD_DIRECT_PEM" -noout -enddate 2>/dev/null | cut -d= -f2)"
    days=$(( ( $(date -d "${end:-now}" +%s) - $(date +%s) ) / 86400 ))
    echo "$([[ "$(eyad_conf_get direct_cert)" == le ]] && echo "Let's Encrypt" || echo "self-signed"), $days days left"
}

eyad_direct_enable_ui() {
    local port cur c host mode email="" def
    ui_page "DIRECT SSL  ›  ENABLE / CHANGE PORT"
    cur="$(eyad_direct_port)"; def="${cur:-444}"
    info "A separate TLS port for clients that do NOT go through Cloudflare (grey cloud / IP)."
    info "443 and 8443 are not touched. Suggested ports: 444 or 777."
    ask_num "Port" "$def" 1 65535 || { pause; return; }; port="$NUM"
    eyad_direct_port_valid "$port" || [[ "$port" == "$cur" ]] || { err "$EYAD_LAST_ERROR"; pause; return; }
    mode=keep
    if [[ -f "$EYAD_DIRECT_PEM" ]] && eyad_pem_check "$EYAD_DIRECT_PEM" >/dev/null 2>&1; then
        info "Certificate: $(_eyad_direct_cert_line)  (kept; change it from option 3)"
    else
        ui_opts "1:Self-signed, 10 years (works with the IP too)" "2:Let's Encrypt (needs a DNS-only host name)" "0:Cancel"
        ui_select c
        case "$c" in
            1) mode=self; ui_in "Name in the certificate (Enter = $(get_domain || true))" host
               [[ -n "$host" ]] || host="$(get_domain)"; [[ -n "$host" ]] || host="$(get_ip)" ;;
            2) mode=le; ui_in "DNS-only host name (e.g. direct.yourdomain.com)" host
               ui_in "E-mail for Let's Encrypt (optional)" email ;;
            *) return ;;
        esac
    fi
    confirm "Enable Direct SSL on port $port?" || { warn "Cancelled."; pause; return; }
    if eyad_direct_enable "$port" "$mode" "$host" "$email"; then
        ok "Direct SSL is running on port $port. UFW rule added."
        info "Verified: the port presents its own certificate and SSH answers inside TLS."
        info "443 / 8443 were checked before and after: unchanged."
    else
        err "Not enabled: $EYAD_LAST_ERROR"; info "Everything was rolled back; 443 / 8443 keep working."
    fi
    pause
}

eyad_direct_disable_ui() {
    local p; p="$(eyad_direct_port)"
    ui_page "DIRECT SSL  ›  DISABLE"
    [[ -n "$p" ]] || { info "Direct SSL is not enabled."; pause; return; }
    confirm "Disable Direct SSL (port $p) and close it in the firewall?" || return
    if eyad_direct_disable; then ok "Disabled. Port $p closed; the certificate is kept for next time."; else err "Not disabled: $EYAD_LAST_ERROR"; fi
    pause
}

eyad_direct_cert_ui() {
    local c host email p
    ui_page "DIRECT SSL  ›  CERTIFICATE"
    info "Now: $(_eyad_direct_cert_line)"
    [[ -f "$EYAD_DIRECT_PEM" ]] && info "SHA-256: $(eyad_fp "$EYAD_DIRECT_PEM" | cut -d= -f2)"
    ui_opts "1:New self-signed (10 years)" "2:Let's Encrypt for a DNS-only host" "0:Back"
    ui_select c
    p="$(eyad_direct_port)"
    case "$c" in
        1) ui_in "Name in the certificate (Enter = $(get_domain || true))" host; [[ -n "$host" ]] || host="$(get_domain)"; [[ -n "$host" ]] || host="$(get_ip)"
           if [[ -n "$p" ]]; then eyad_direct_enable "$p" self "$host" && ok "New certificate active." || err "Failed: $EYAD_LAST_ERROR"
           else eyad_direct_make_self "$host" && ok "Certificate created. Enable Direct SSL to use it." || err "Failed: $EYAD_LAST_ERROR"; fi ;;
        2) ui_in "DNS-only host name" host; ui_in "E-mail (optional)" email
           if [[ -n "$p" ]]; then eyad_direct_enable "$p" le "$host" "$email" && ok "Let's Encrypt certificate active." || err "Failed: $EYAD_LAST_ERROR"
           else eyad_direct_make_le "$host" "$email" && { eyad_conf_set direct_cert le; eyad_conf_set direct_host "$host"; ok "Certificate created. Enable Direct SSL to use it."; } || err "Failed: $EYAD_LAST_ERROR"; fi ;;
        *) return ;;
    esac
    pause
}

eyad_direct_status_ui() {
    local p; p="$(eyad_direct_port)"
    ui_page "DIRECT SSL  ›  STATUS"
    if [[ -z "$p" ]]; then info "Direct SSL: disabled"; pause; return; fi
    ok "Direct SSL enabled on port $p"
    info "Certificate : $(_eyad_direct_cert_line)"
    if _eyad_direct_listener "$p" | grep -q haproxy; then ok "HAProxy listens on $p"; else err "Nothing (or not HAProxy) listens on $p"; fi
    if _eyad_direct_probe "$p"; then ok "Answers with its own certificate, SSH works inside TLS"; else err "$EYAD_LAST_ERROR"; fi
    if [[ -f "$EYAD_DIRECT_FAILED" ]]; then warn "The last HAProxy reload had to skip the Direct SSL block."; fi
    if command -v ufw >/dev/null 2>&1; then
        ufw status 2>/dev/null | grep -qE "(^|[^0-9])$p(/tcp)?[[:space:]]+ALLOW" && ok "UFW: port $p is open" || warn "UFW: port $p is not open (it is re-opened on enable / installer run)"
    fi
    info "443 serves: $(_eyad_direct_443 | cut -d= -f2 | cut -c1-23)…  (Origin / Let's Encrypt, unchanged)"
    pause
}

eyad_direct_help_ui() {
    local p host ip; p="$(eyad_direct_port)"
    ui_page "DIRECT SSL  ›  HOW CLIENTS CONNECT"
    [[ -n "$p" ]] || { info "Enable Direct SSL first."; pause; return; }
    host="$(eyad_conf_get direct_host)"; ip="$(get_ip)"
    ui_top
    ui_kv "Server"   "${host:-$ip}   (or the IP: $ip)"
    ui_kv "Port"     "$p"
    ui_kv "Mode"     "SSH over SSL/TLS (no payload needed), or WebSocket payload over TLS"
    ui_kv "SNI"      "${host:-$ip}"
    ui_kv "Login"    "your SSH account (user + password)"
    ui_bot
    warn "This port is NOT proxied by Cloudflare: use the IP or a grey-cloud (DNS only) host name."
    info "Self-signed: set the app to ignore certificate errors, or pin the SHA-256 shown in option 3."
    info "VMess / VLESS / Trojan keep using 443 (Cloudflare certificate)."
    pause
}

eyad_direct_menu() {
    local c p
    while true; do
        ui_page "DIRECT SSL"
        p="$(eyad_direct_port)"
        ui_top
        if [[ -n "$p" ]]; then ui_row "${G}●${N} ENABLED   port ${W}$p${N}   $(_eyad_direct_cert_line)"; else ui_row "${D}○${N} disabled"; fi
        ui_row "${D}443 / 8443${N}  untouched (Cloudflare Origin or Let's Encrypt)"
        ui_bot; echo
        ui_opts "1:Enable / change port" "2:Disable" "3:Certificate" "4:Status & test" "5:How clients connect" "0:Back"
        ui_select c
        case "$c" in
            1) eyad_direct_enable_ui ;;
            2) eyad_direct_disable_ui ;;
            3) eyad_direct_cert_ui ;;
            4) eyad_direct_status_ui ;;
            5) eyad_direct_help_ui ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

eyad_register_module directssl "Direct SSL" eyad_direct_menu
