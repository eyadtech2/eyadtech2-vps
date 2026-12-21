#!/usr/bin/env bash
# EYAD TECH - lib/common.sh : paths, logging, locking, compatibility layer.
# Sourced by menu.sh (never executed). Every name here starts with eyad_ / EYAD_
# so it can never clash with the functions of the core script (install.sh).

[[ -n "${EYAD_COMMON_LOADED:-}" ]] && return 0
EYAD_COMMON_LOADED=1

# ---- directories (every one can be overridden, which is how tests run in a sandbox)
EYAD_HOME="${EYAD_HOME:-/opt/eyadtech}"
EYAD_ETC="${EYAD_ETC:-${APP_DIR:-/etc/eyadtech}}"
EYAD_BACKUPS="${EYAD_BACKUPS:-/var/backups/eyadtech}"
EYAD_LOGDIR="${EYAD_LOGDIR:-/var/log/eyadtech}"
EYAD_LOCKDIR="${EYAD_LOCKDIR:-/run/eyadtech}"
EYAD_VERSION="$(cat "$EYAD_HOME/VERSION" 2>/dev/null || echo dev)"

# ---- paths owned by the core script (taken from it when available, same defaults otherwise)
EYAD_DOMAIN_FILE="${DOMAIN_FILE:-/etc/eyadtech_domain}"
EYAD_XRAY_CONF="${XRAY_CONF:-/usr/local/etc/xray/config.json}"
EYAD_NGINX_CONF="${NGINX_CONF:-/etc/nginx/conf.d/eyadtech.conf}"
EYAD_HAP_CFG="${HAP_CFG:-/etc/haproxy/haproxy.cfg}"
EYAD_HAP_PEM="${HAP_PEM:-/etc/haproxy/certs/eyad.pem}"
EYAD_DIRECT_PEM="${EYAD_DIRECT_PEM:-/etc/haproxy/certs/eyad-direct.pem}"   # Direct SSL certificate (never the Origin one)

# ---- UI helpers come from the core script. Minimal fallbacks keep the libs usable in tests.
declare -F ok      >/dev/null || ok()      { echo "[ok]   $*"; }
declare -F warn    >/dev/null || warn()    { echo "[warn] $*" >&2; }
declare -F err     >/dev/null || err()     { echo "[err]  $*" >&2; }
declare -F info    >/dev/null || info()    { echo "[info] $*"; }
declare -F pause   >/dev/null || pause()   { :; }
declare -F confirm >/dev/null || confirm() { local a; read -rp "$1 [y/N] " a; [[ "${a,,}" == y || "${a,,}" == yes ]]; }

# ---- logging: /var/log/eyadtech/eyadtech.log, rotated at 1 MB (3 old files). Never log secrets.
eyad_log() {   # eyad_log LEVEL message...
    local lvl="$1" f="$EYAD_LOGDIR/eyadtech.log"; shift
    ( umask 077; mkdir -p "$EYAD_LOGDIR" ) 2>/dev/null || return 0
    if [[ -f "$f" ]] && (( $(stat -c %s "$f" 2>/dev/null || echo 0) > 1048576 )); then
        mv -f "$f.2" "$f.3" 2>/dev/null; mv -f "$f.1" "$f.2" 2>/dev/null; mv -f "$f" "$f.1" 2>/dev/null
    fi
    printf '%s [%s] %s\n' "$(date '+%F %T')" "$lvl" "$*" >> "$f" 2>/dev/null || true
}

# ---- locking: one config change at a time (cron backup vs. a manual menu action)
declare -gA EYAD_LOCKFD=()
eyad_lock() {   # eyad_lock <name> [wait-seconds]   (released by eyad_unlock or when the process ends)
    local name="$1" wait="${2:-0}" fd
    [[ -n "${EYAD_LOCKFD[$name]:-}" ]] && return 0
    ( umask 077; mkdir -p "$EYAD_LOCKDIR" ) 2>/dev/null || return 1
    exec {fd}>"$EYAD_LOCKDIR/$name.lock" || return 1
    if flock -w "$wait" "$fd" 2>/dev/null; then EYAD_LOCKFD[$name]="$fd"; return 0; fi
    exec {fd}>&-
    return 1
}
eyad_unlock() {   # eyad_unlock <name>
    local fd="${EYAD_LOCKFD[$1]:-}"
    [[ -n "$fd" ]] || return 0
    exec {fd}>&-
    unset 'EYAD_LOCKFD[$1]'
}

eyad_need_cmd() {   # eyad_need_cmd curl tar ...  -> 1 (and a message) if one is missing
    local c miss=()
    for c in "$@"; do command -v "$c" >/dev/null 2>&1 || miss+=("$c"); done
    (( ${#miss[@]} == 0 )) && return 0
    err "Missing command(s): ${miss[*]}"; return 1
}
