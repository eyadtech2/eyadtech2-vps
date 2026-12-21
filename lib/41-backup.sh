#!/usr/bin/env bash
# EYAD TECH - modules/41-backup.sh : encrypted backup -> Telegram, daily systemd timer, one-click restore.
# Reuses the core engine (create_backup / backup_restore in install.sh) so local backups, the old
# "Backup & Restore" menu and this module always read and write the same files in $BACKUP_DIR.
# Needs modules/40-telegram.sh (loaded just before this file).

EYAD_BK_UNIT="eyad-backup"
EYAD_SYSTEMD_DIR="${EYAD_SYSTEMD_DIR:-/etc/systemd/system}"
EYAD_LEGACY_CRON="${EYAD_LEGACY_CRON:-/etc/cron.d/eyadtech-backup}"

# ----------------------------------------------------------------------------
#  Hooks called by the core engine
# ----------------------------------------------------------------------------
eyad_backup_stage_hook() {   # <staging dir> <full|db>
    local st="$1" mode="$2"
    # tokens and the backup passphrase never travel inside an archive
    rm -rf "$st/eyadtech/${EYAD_SECRETS#"$EYAD_ETC"/}"
    [[ "$mode" == full ]] || return 0
    mkdir -p "$st/haproxy"
    [[ -f "$EYAD_HAP_PEM" ]] && cp -a "$EYAD_HAP_PEM" "$st/haproxy/eyad.pem"
    [[ -f "$EYAD_DIRECT_PEM" ]] && cp -a "$EYAD_DIRECT_PEM" "$st/haproxy/eyad-direct.pem"
    {
        echo "format=1"
        echo "created_utc=$(date -u +%FT%TZ)"
        echo "host=$(hostname)"
        echo "ip=$(hostname -I 2>/dev/null | awk '{print $1}')"
        echo "domain=$(cat "$EYAD_DOMAIN_FILE" 2>/dev/null)"
        echo "script_build=${SCRIPT_BUILD:-unknown}"
        echo "modules=$EYAD_VERSION"
        echo "haproxy_pem=$([[ -f "$EYAD_HAP_PEM" ]] && echo yes || echo no)"
    } > "$st/manifest.txt"
    return 0
}

eyad_restore_hook() {   # <extracted archive dir> <scope 1|2|3>
    local x="$1" scope="$2" dom
    if [[ "$scope" == 1 && -f "$x/haproxy/eyad-direct.pem" ]]; then      # Direct SSL: certificate back, port re-opened
        mkdir -p "$(dirname "$EYAD_DIRECT_PEM")" && install -m 640 "$x/haproxy/eyad-direct.pem" "$EYAD_DIRECT_PEM"
        getent group haproxy >/dev/null 2>&1 && chgrp haproxy "$EYAD_DIRECT_PEM" 2>/dev/null
        declare -F eyad_direct_reapply >/dev/null && eyad_direct_reapply
    fi
    [[ "$scope" == 1 && -f "$x/haproxy/eyad.pem" ]] || return 0
    dom="$(cat "$EYAD_DOMAIN_FILE" 2>/dev/null)"
    # a restored Let's Encrypt certificate is enough: the core rebuilds the PEM from it
    [[ -n "$dom" && -f "/etc/letsencrypt/live/$dom/fullchain.pem" ]] && return 0
    mkdir -p "$(dirname "$EYAD_HAP_PEM")" && install -m 600 "$x/haproxy/eyad.pem" "$EYAD_HAP_PEM" \
        && eyad_log INFO "restore: haproxy eyad.pem restored from the archive"
    return 0
}

# ----------------------------------------------------------------------------
#  Passphrase
# ----------------------------------------------------------------------------
eyad_bk_set_passphrase() {
    local c p1="" p2=""
    ui_page "TELEGRAM BACKUP  ›  PASSPHRASE"
    warn "This passphrase is the ONLY way to open your backups, and it is NOT inside them."
    warn "Keep a copy OUTSIDE this server (password manager, Saved Messages). If the VPS dies you need it."
    eyad_secret_exists backup_passphrase && info "A passphrase is already saved. Backups made before keep the OLD one."
    ui_opts "1:Generate a strong one" "2:Type my own" "0:Back"
    ui_select c
    case "$c" in
        1)  p1="$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 28)"
            echo -e "\n  ${W}$p1${N}\n"
            until confirm "I saved it outside this server"; do info "Copy it now, it is shown only once."; done ;;
        2)  read -rsp "  Passphrase (12+ characters) : " p1; echo
            read -rsp "  Repeat                      : " p2; echo
            if [[ "$p1" != "$p2" || ${#p1} -lt 12 ]]; then err "Different, or shorter than 12 characters."; pause; return 1; fi ;;
        *)  return 0 ;;
    esac
    printf '%s' "$p1" | eyad_secret_set backup_passphrase && ok "Passphrase saved on this server (needed by the daily backup)."
    p1=""; p2=""
    eyad_log INFO "backup passphrase changed"
    pause
}

# can this file be opened with this passphrase?  prints the manifest when the archive has one
_eyad_bk_open() {   # _eyad_bk_open <file> <passphrase>
    local f="$1" pw="$2" tmp
    tmp="$(mktemp)" || return 1
    if [[ "$f" == *.enc ]]; then
        printf '%s' "$pw" | openssl enc -d -aes-256-cbc -pbkdf2 -in "$f" -out "$tmp" -pass stdin 2>/dev/null \
            || { rm -f "$tmp"; return 1; }
    else
        cp "$f" "$tmp"
    fi
    tar -tzf "$tmp" >/dev/null 2>&1 || { rm -f "$tmp"; return 1; }
    tar -xzOf "$tmp" ./manifest.txt 2>/dev/null
    rm -f "$tmp"; return 0
}

# ----------------------------------------------------------------------------
#  Backup now (menu, systemd timer and `menu --tg-backup` all use this)
#  rc: 0 ok | 1 backup failed | 2 backup kept locally but NOT delivered to Telegram
# ----------------------------------------------------------------------------
eyad_bk_run() {
    local pass out size cap rc=0
    declare -F create_backup >/dev/null || { err "Core backup engine not found."; return 1; }
    eyad_lock backup 0 || { err "Another backup is already running."; return 1; }
    pass="$(eyad_secret_get backup_passphrase)" || pass=""
    if [[ -z "$pass" ]]; then
        err "No backup passphrase set (menu → 10 → Telegram backup → Backup passphrase)."
        eyad_log ERROR "backup refused: no passphrase"; eyad_unlock backup; return 1
    fi
    BACKUP_LAST=""
    create_backup full "$pass" >/dev/null 2>&1
    out="${BACKUP_LAST:-}"
    if [[ -z "$out" || "$out" != *.enc || ! -s "$out" ]]; then
        err "Backup failed."; eyad_log ERROR "backup failed"; eyad_unlock backup; return 1
    fi
    size="$(du -h "$out" | cut -f1)"
    ok "Encrypted backup created: $out ($size)"
    eyad_log INFO "backup created $(basename "$out") $size"
    if eyad_tg_configured; then
        cap="EYAD backup | $(hostname) | $(date '+%F %H:%M') | $size | $(basename "$out")"
        if eyad_tg_send_file "$out" "$cap"; then
            ok "Sent to Telegram."; eyad_log INFO "backup sent to telegram"
        else
            err "Telegram upload failed: $EYAD_LAST_ERROR"; eyad_log ERROR "telegram upload failed: $EYAD_LAST_ERROR"; rc=2
        fi
    else
        warn "Telegram is not configured: the backup stays on this server only."
    fi
    eyad_unlock backup
    return $rc
}

eyad_backup_cli() {   # menu --tg-backup  (headless)
    local rc
    eyad_bk_run; rc=$?
    if (( rc != 0 )) && eyad_tg_configured; then
        eyad_tg_send_message "EYAD backup FAILED on $(hostname) at $(date '+%F %H:%M') (code $rc). See: menu -> 10 -> Show log" >/dev/null 2>&1
    fi
    return $rc
}

eyad_bk_now_ui() {
    ui_page "TELEGRAM BACKUP  ›  BACKUP NOW"
    eyad_secret_exists backup_passphrase || { warn "Set a backup passphrase first."; pause; return 1; }
    eyad_bk_run
    pause
}

# ----------------------------------------------------------------------------
#  Daily schedule (systemd timer)
# ----------------------------------------------------------------------------
eyad_bk_valid_time() { [[ "$1" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; }

eyad_bk_write_units() {   # eyad_bk_write_units HH:MM
    local t="$1" d="$EYAD_SYSTEMD_DIR"
    eyad_bk_valid_time "$t" || { err "Time must be HH:MM (24h), e.g. 03:30"; return 1; }
    eyad_safe_write "$d/$EYAD_BK_UNIT.service" none "" 644 <<EOT || return 1
[Unit]
Description=EYAD TECH encrypted backup (+ Telegram)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/menu --tg-backup
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=20min
EOT
    eyad_safe_write "$d/$EYAD_BK_UNIT.timer" none "" 644 <<EOT || return 1
[Unit]
Description=EYAD TECH daily backup

[Timer]
OnCalendar=*-*-* $t:00
RandomizedDelaySec=300
Persistent=true
Unit=$EYAD_BK_UNIT.service

[Install]
WantedBy=timers.target
EOT
}

eyad_bk_timer_on()  { systemctl is-enabled --quiet "$EYAD_BK_UNIT.timer" 2>/dev/null; }

eyad_bk_schedule_ui() {
    local c t keep
    while true; do
        ui_page "TELEGRAM BACKUP  ›  DAILY SCHEDULE"
        if eyad_bk_timer_on; then
            info "Daily backup: ${G}ON${N} at $(eyad_conf_get backup_time 03:00).  Next: $(systemctl list-timers "$EYAD_BK_UNIT.timer" --no-pager 2>/dev/null | awk 'NR==2{print $1" "$2" "$3}')"
        else
            info "Daily backup: ${R}OFF${N}"
        fi
        ui_opts "1:Turn on / change time" "2:Turn off" "3:Copies to keep" "4:Run the timer job now" "0:Back"
        ui_select c
        case "$c" in
            1) eyad_secret_exists backup_passphrase || { warn "Set a backup passphrase first (option 5 of the previous menu)."; pause; continue; }
               eyad_tg_configured || warn "Telegram is not configured: backups will stay on this server."
               ui_in "Time (HH:MM, 24h)" t; [[ -n "$t" ]] || t="03:00"
               eyad_bk_valid_time "$t" || { err "Invalid time."; pause; continue; }
               eyad_bk_write_units "$t" || { pause; continue; }
               systemctl daemon-reload && systemctl enable --now "$EYAD_BK_UNIT.timer" >/dev/null 2>&1 \
                   && { eyad_conf_set backup_time "$t"; ok "Daily encrypted backup at $t."; eyad_log INFO "backup timer on at $t"; }
               if [[ -f "$EYAD_LEGACY_CRON" ]]; then
                   warn "The old schedule (unencrypted) is still active: $EYAD_LEGACY_CRON"
                   confirm "Remove it now?" && rm -f "$EYAD_LEGACY_CRON" && ok "Old schedule removed."
               fi
               pause ;;
            2) systemctl disable --now "$EYAD_BK_UNIT.timer" >/dev/null 2>&1; ok "Daily backup off."; eyad_log INFO "backup timer off"; pause ;;
            3) ask_num "Copies to keep" "$(backup_keep 2>/dev/null || echo 7)" 1 100 || { pause; continue; }
               keep="$NUM"; mkdir -p "$APP_DIR"; echo "KEEP=$keep" > "$APP_DIR/backup.conf"
               backup_prune 2>/dev/null; ok "Keeping the newest $keep backups."; pause ;;
            4) systemctl start "$EYAD_BK_UNIT.service" && ok "Job finished." || err "Job failed (see: menu → 10 → Show log)."; pause ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

# ----------------------------------------------------------------------------
#  Restore wizard (works on a fresh VPS: install the script first, then this)
# ----------------------------------------------------------------------------
eyad_bk_restore_ui() {
    local c f="" pass="" manifest tries scope s stored=0
    ui_page "TELEGRAM BACKUP  ›  RESTORE"
    declare -F backup_restore >/dev/null || { err "Core restore engine not found."; pause; return 1; }
    warn "Restore overwrites this server's users, Xray config and certificates."
    info "On a NEW VPS: run the installer first (it installs Xray / HAProxy / Nginx), then restore here."
    ui_opts "1:Pick from backups on this server" "2:Type a file path" "3:Fetch from Telegram" "0:Back"
    ui_select c
    case "$c" in
        1) backup_pick || { pause; return; }; f="$PICKED" ;;
        2) ui_in "Backup file path" f; [[ -f "$f" ]] || { err "File not found."; pause; return; } ;;
        3) if ! eyad_tg_configured; then
               info "Enter the bot token and chat id first."; eyad_tg_configure || return
           fi
           info "In Telegram, send (or forward) the backup file to your bot now, then press ENTER."
           read -r _
           eyad_tg_fetch_latest "$BACKUP_DIR" || { err "$EYAD_LAST_ERROR"; pause; return; }
           f="$FETCHED"; ok "Downloaded: $(basename "$f")" ;;
        *) return ;;
    esac
    if [[ "$f" == *.enc ]]; then
        pass="$(eyad_secret_get backup_passphrase)" && stored=1 || pass=""
        manifest=""; tries=0
        until [[ -n "$pass" ]] && manifest="$(_eyad_bk_open "$f" "$pass")"; do
            (( stored )) && { warn "The saved passphrase does not open this file."; stored=0; }
            (( ++tries > 3 )) && { err "Wrong passphrase / damaged file."; pass=""; pause; return 1; }
            read -rsp "  Backup passphrase : " pass; echo
        done
    else
        manifest="$(_eyad_bk_open "$f" "")" || { err "Cannot read this archive."; pause; return 1; }
    fi
    echo; info "Archive: $(basename "$f")"
    [[ -n "$manifest" ]] && sed 's/^/    /' <<< "$manifest" | grep -E 'host|domain|created|ip=' | sed 's/^/  /'
    echo -e "  ${G}1)${N} Everything (recommended)   ${G}2)${N} Xray + database only   ${G}3)${N} SSH accounts only"
    read -rp "  Restore what? [1] " scope; scope="${scope:-1}"
    [[ "$scope" =~ ^[123]$ ]] || { warn "Cancelled."; pass=""; pause; return; }
    confirm "Restore now? A safety backup of the current state is made first." || { warn "Cancelled."; pass=""; pause; return; }

    RESTORE_DONE=0
    EYAD_RESTORE_FILE="$f"; EYAD_RESTORE_PASS="$pass"; EYAD_RESTORE_SCOPE="$scope"; EYAD_RESTORE_YES=1
    backup_restore
    unset EYAD_RESTORE_FILE EYAD_RESTORE_PASS EYAD_RESTORE_SCOPE EYAD_RESTORE_YES
    if [[ "${RESTORE_DONE:-0}" != 1 ]]; then err "Restore did not finish."; eyad_log ERROR "restore failed ($(basename "$f"))"; pass=""; pause; return 1; fi
    eyad_log INFO "restore finished from $(basename "$f") scope=$scope"

    echo; info "Services:"
    for s in xray nginx haproxy ssh eyad-ws-ssh; do
        if systemctl is-active --quiet "$s" 2>/dev/null; then ok "$s"; else warn "$s is not running"; fi
    done
    if [[ -n "$pass" && "$f" == *.enc ]] && ! eyad_secret_exists backup_passphrase; then
        confirm "Use this passphrase for the daily backups of this server?" && printf '%s' "$pass" | eyad_secret_set backup_passphrase
    fi
    pass=""
    echo
    info "If the IP changed, point your domain's DNS (A record) to this server's new IP."
    info "Telegram token / backup passphrase are not stored in archives: re-enter them here if needed."
    pause
}

# ----------------------------------------------------------------------------
#  Menu
# ----------------------------------------------------------------------------
eyad_tgbk_menu() {
    local c last
    while true; do
        ui_page "TELEGRAM BACKUP"
        last="$(ls -1t "$BACKUP_DIR"/eyad-* 2>/dev/null | head -1)"
        ui_top
        if eyad_tg_configured; then ui_row "${G}●${N} Telegram    configured"; else ui_row "${R}○${N} Telegram    not set"; fi
        if eyad_secret_exists backup_passphrase; then ui_row "${G}●${N} Passphrase  saved"; else ui_row "${R}○${N} Passphrase  not set"; fi
        if eyad_bk_timer_on; then ui_row "${G}●${N} Daily       ON at $(eyad_conf_get backup_time 03:00)"; else ui_row "${D}○${N} Daily       OFF"; fi
        if [[ -n "$last" ]]; then ui_row "${D}Last backup${N}  $(basename "$last")  $(date -r "$last" '+%F %H:%M')"; else ui_row "${D}Last backup${N}  none"; fi
        ui_bot; echo
        ui_opts "1:Bot token & chat id" "2:Test Telegram" "3:Backup now" "4:Daily schedule" "5:Backup passphrase" "6:Restore" "7:Remove Telegram" "0:Back"
        ui_select c
        case "$c" in
            1) eyad_tg_configure ;;
            2) eyad_tg_test ;;
            3) eyad_bk_now_ui ;;
            4) eyad_bk_schedule_ui ;;
            5) eyad_bk_set_passphrase ;;
            6) eyad_bk_restore_ui ;;
            7) eyad_tg_forget ;;
            0) return ;;
            *) warn "Invalid option"; sleep 1 ;;
        esac
    done
}

eyad_register_module tgbackup "Telegram backup" eyad_tgbk_menu
