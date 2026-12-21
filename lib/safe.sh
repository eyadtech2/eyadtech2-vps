#!/usr/bin/env bash
# EYAD TECH - lib/safe.sh : "never leave a broken config behind".
#   eyad_safe_write  backup -> atomic write -> validate -> reload -> rollback on any failure
# Every module that edits a system file (HAProxy, Nginx, Xray, sshd, certs...) goes through it.

[[ -n "${EYAD_SAFE_LOADED:-}" ]] && return 0
EYAD_SAFE_LOADED=1
EYAD_KEEP_FILE_BACKUPS="${EYAD_KEEP_FILE_BACKUPS:-10}"
EYAD_LAST_ERROR=""      # why the last failed call failed (validator output, etc.)

# ---- atomic write: content on stdin, temp file in the same directory, then mv.
#      Keeps owner/mode of an existing file. Refuses to write an empty file (a truncated
#      config is how outages start) unless EYAD_ALLOW_EMPTY=1.
eyad_atomic_write() {   # eyad_atomic_write <dest> [mode] < content
    local dest="$1" mode="${2:-}" dir tmp
    dir="$(dirname "$dest")"
    mkdir -p "$dir" || return 1
    tmp="$(mktemp "$dir/.eyad.XXXXXX")" || return 1
    if ! cat > "$tmp"; then rm -f "$tmp"; return 1; fi
    if [[ -z "${EYAD_ALLOW_EMPTY:-}" && ! -s "$tmp" ]]; then
        rm -f "$tmp"; EYAD_LAST_ERROR="refusing to write an empty file: $dest"; return 1
    fi
    if [[ -e "$dest" ]]; then
        chown --reference="$dest" "$tmp" 2>/dev/null
        chmod --reference="$dest" "$tmp" 2>/dev/null
    fi
    [[ -n "$mode" ]] && chmod "$mode" "$tmp"
    mv -f "$tmp" "$dest"
}

# ---- timestamped backups of single files: /var/backups/eyadtech/files/<path>/<timestamp>
_eyad_bkdir() { printf '%s/files/%s' "$EYAD_BACKUPS" "$(printf '%s' "$1" | sed 's#^/##; s#/#__#g')"; }

eyad_backup_file() {   # prints the backup path (nothing if the file does not exist yet)
    local src="$1" dir dest extra i; local -a all
    [[ -e "$src" ]] || return 0
    dir="$(_eyad_bkdir "$src")"
    ( umask 077; mkdir -p "$dir" ) || return 1
    dest="$dir/$(date +%Y%m%d-%H%M%S-%N)"
    cp -a "$src" "$dest" || return 1
    mapfile -t all < <(ls -1 "$dir" | sort)
    extra=$(( ${#all[@]} - EYAD_KEEP_FILE_BACKUPS ))
    for (( i = 0; i < extra; i++ )); do rm -f "$dir/${all[i]}"; done
    printf '%s\n' "$dest"
}
eyad_list_backups()  { ls -1 "$(_eyad_bkdir "$1")" 2>/dev/null | sort; }
eyad_latest_backup() { local d; d="$(_eyad_bkdir "$1")"; local n; n="$(ls -1 "$d" 2>/dev/null | sort | tail -1)"; [[ -n "$n" ]] && printf '%s/%s\n' "$d" "$n"; }
eyad_restore_file() {   # eyad_restore_file <dest> [backup-file]   (default: the newest backup)
    local dest="$1" bak="${2:-$(eyad_latest_backup "$1")}"
    [[ -n "$bak" && -f "$bak" ]] || return 1
    EYAD_ALLOW_EMPTY=1 eyad_atomic_write "$dest" < "$bak"
}

# ---- validators. haproxy/nginx/sshd/xray test the LIVE configuration (the one that will be
#      reloaded); json tests the given file; fn:<function> calls your own check with the written file.
eyad_validate() {   # eyad_validate <kind> [file]
    local kind="${1:-none}" f="${2:-}" out="" rc=0
    EYAD_LAST_ERROR=""
    case "$kind" in
        none|"") return 0 ;;
        haproxy) command -v haproxy >/dev/null 2>&1 || { EYAD_LAST_ERROR="haproxy is not installed"; return 1; }
                 out="$(haproxy -c -f "${f:-$EYAD_HAP_CFG}" 2>&1)" || rc=$? ;;
        nginx)   command -v nginx   >/dev/null 2>&1 || { EYAD_LAST_ERROR="nginx is not installed"; return 1; }
                 out="$(nginx -t 2>&1)" || rc=$? ;;
        sshd)    out="$(sshd -t 2>&1)" || rc=$? ;;
        xray)    command -v xray >/dev/null 2>&1 || { EYAD_LAST_ERROR="xray is not installed"; return 1; }
                 out="$(xray run -test -c "${f:-$EYAD_XRAY_CONF}" 2>&1)" || rc=$? ;;
        json)    command -v jq >/dev/null 2>&1 || { EYAD_LAST_ERROR="jq is not installed"; return 1; }
                 out="$(jq -e . "$f" 2>&1 >/dev/null)" || rc=$? ;;
        fn:*)    declare -F "${kind#fn:}" >/dev/null || { EYAD_LAST_ERROR="unknown validator ${kind#fn:}"; return 1; }
                 out="$("${kind#fn:}" "$f" 2>&1)" || rc=$? ;;
        *)       EYAD_LAST_ERROR="unknown validator: $kind"; return 2 ;;
    esac
    if (( rc != 0 )); then
        EYAD_LAST_ERROR="$out"
        eyad_log WARN "validate $kind failed: ${out//$'\n'/ | }"
        return 1
    fi
    return 0
}

eyad_reload_service() {   # reload when it supports it, restart otherwise, start when stopped
    local s="$1"
    systemctl is-active --quiet "$s" 2>/dev/null || { systemctl start "$s"; return $?; }
    systemctl reload "$s" 2>/dev/null || systemctl restart "$s"
}

# ---- the one call modules use to change a system file
_eyad_safe_write_inner() {
    local dest="$1" kind="$2" svc="$3" mode="$4" bak="" had=0 rc=0 reloaded=0 why=""
    [[ -e "$dest" ]] && had=1
    bak="$(eyad_backup_file "$dest")" || { EYAD_LAST_ERROR="backup of $dest failed"; return 1; }
    eyad_atomic_write "$dest" "$mode" || return 1
    if [[ "$kind" == json || "$kind" == fn:* ]]; then eyad_validate "$kind" "$dest" || rc=1; else eyad_validate "$kind" || rc=1; fi
    if (( rc == 0 )) && [[ -n "$svc" ]]; then
        reloaded=1
        eyad_reload_service "$svc" >/dev/null 2>&1 || { EYAD_LAST_ERROR="reload of $svc failed"; rc=1; }
    fi
    if (( rc != 0 )); then
        why="$EYAD_LAST_ERROR"
        if (( had )) && [[ -n "$bak" ]]; then eyad_restore_file "$dest" "$bak"; else rm -f "$dest"; fi
        (( reloaded )) && eyad_reload_service "$svc" >/dev/null 2>&1
        EYAD_LAST_ERROR="$why"
        eyad_log ERROR "safe_write $dest rolled back: ${why//$'\n'/ | }"
        return 1
    fi
    eyad_log INFO "safe_write $dest ok (validator=$kind service=${svc:-none} backup=${bak:-none})"
}

eyad_safe_write() {   # eyad_safe_write <dest> <validator> [service] [mode] < new content
    local got=0 rc
    [[ -z "${EYAD_LOCKFD[config]:-}" ]] && got=1
    eyad_lock config 30 || { EYAD_LAST_ERROR="another change is in progress, try again"; return 1; }
    _eyad_safe_write_inner "$1" "${2:-none}" "${3:-}" "${4:-}"; rc=$?
    (( got )) && eyad_unlock config
    return $rc
}
