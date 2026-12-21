#!/usr/bin/env bash
# EYAD TECH - menu.sh : the modular layer. SOURCED by install.sh (never run it directly).
#   * loads lib/*.sh, then modules/*.sh in file-name order
#   * adds main-menu entry 10 "Tools" (list of modules, update, self-test, log)
# A module registers itself with:  eyad_register_module <key> "<menu label>" <entry-function>

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    echo "menu.sh is loaded by install.sh. Run: menu" >&2; exit 1
fi

EYAD_HOME="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
declare -ga EYAD_MOD_KEYS=() EYAD_MOD_LABELS=() EYAD_MOD_FUNCS=()

_eyad_source() {   # source a file only when its syntax is valid: a broken file must not break the menu
    local f="$1"
    if ! bash -n "$f" 2>/dev/null; then echo "  [warn] skipped (syntax error): $f" >&2; return 1; fi
    # shellcheck source=/dev/null
    source "$f"
}

for _f in common config safe cert selftest; do
    _eyad_source "$EYAD_HOME/lib/$_f.sh" || { echo "  [err] modular layer disabled (lib/$_f.sh)" >&2; return 1; }
done
unset _f

eyad_register_module() {   # eyad_register_module <key> <label> <function>
    local k
    for k in "${EYAD_MOD_KEYS[@]}"; do [[ "$k" == "$1" ]] && return 0; done
    declare -F "$3" >/dev/null || { warn "module $1: function $3 not found"; return 1; }
    EYAD_MOD_KEYS+=("$1"); EYAD_MOD_LABELS+=("$2"); EYAD_MOD_FUNCS+=("$3")
}

eyad_modules_load() {
    local f
    for f in "$EYAD_HOME"/modules/*.sh; do
        [[ -f "$f" ]] || continue
        _eyad_source "$f" || eyad_log WARN "module skipped: $f"
    done
}
eyad_modules_load

eyad_tools_update() {
    ui_page "TOOLS  ›  UPDATE MODULES"
    if ! declare -F eyad_sync_modules >/dev/null; then err "Update function not found (old install.sh)."; pause; return; fi
    local old="$EYAD_VERSION"
    if eyad_sync_modules; then
        ok "Modules updated  ($old → $(cat "$EYAD_HOME/VERSION" 2>/dev/null))"
        info "Close and re-open ${W}menu${N} to use the new version."
        eyad_log INFO "modules updated from $old"
    else
        err "Update failed - the installed modules were not touched."
    fi
    pause
}

eyad_tools_log() {
    ui_page "TOOLS  ›  LOG"
    tail -n 30 "$EYAD_LOGDIR/eyadtech.log" 2>/dev/null | cut -c1-150 | sed 's/^/  /'
    [[ -s "$EYAD_LOGDIR/eyadtech.log" ]] || info "Log is empty."
    pause
}

eyad_tools_selftest() {
    ui_page "TOOLS  ›  SELF-TEST"
    eyad_selftest
    pause
}

eyad_tools_menu() {
    local c i n
    local -a opts
    while true; do
        ui_page "TOOLS  ·  v$EYAD_VERSION"
        opts=("1:Update modules" "2:Self-test" "3:Show log")
        n=3
        for i in "${!EYAD_MOD_KEYS[@]}"; do n=$(( n + 1 )); opts+=("$n:${EYAD_MOD_LABELS[$i]}"); done
        opts+=("0:Back")
        ui_opts "${opts[@]}"
        ui_select c
        case "$c" in
            0) return ;;
            1) eyad_tools_update ;;
            2) eyad_tools_selftest ;;
            3) eyad_tools_log ;;
            *) if [[ "$c" =~ ^[0-9]+$ ]] && (( c >= 4 && c - 4 < ${#EYAD_MOD_FUNCS[@]} )); then
                   "${EYAD_MOD_FUNCS[c-4]}"
               else warn "Invalid option"; sleep 1; fi ;;
        esac
    done
}
