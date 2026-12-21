#!/usr/bin/env bash
# ==============================================================================
# EYAD TECH PRO - All-in-One VPS Manager (Backup, Migration, SSL & Watchdog)
# ==============================================================================
set -o pipefail

BASE_DIR="/opt/eyadtech"
ENV_FILE="$BASE_DIR/.env"
WATCHDOG_FILE="$BASE_DIR/watchdog.sh"
LOG_FILE="/var/log/eyadtech-pro.log"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

[[ $EUID -ne 0 ]] && echo -e "${RED}[ERROR] Run as root!${NC}" && exit 1

mkdir -p "$BASE_DIR"
touch "$LOG_FILE"

# Self-install to /opt/eyadtech/eyadtech.sh and link to /usr/local/bin/menu
if [[ "$(realpath "$0" 2>/dev/null)" != "$BASE_DIR/eyadtech.sh" && -f "$0" ]]; then
  cp -f "$0" "$BASE_DIR/eyadtech.sh"
  chmod +x "$BASE_DIR/eyadtech.sh"
  ln -sf "$BASE_DIR/eyadtech.sh" /usr/local/bin/menu
  ln -sf "$BASE_DIR/eyadtech.sh" /usr/local/bin/eyadtech
fi

load_env() {
  BOT_TOKEN=""
  CHAT_ID=""
  BACKUP_PASS=""
  MAIN_DOMAIN=""
  [[ -f "$ENV_FILE" ]] && source "$ENV_FILE"
  if [[ -z "$MAIN_DOMAIN" && -d /etc/letsencrypt/live ]]; then
    MAIN_DOMAIN=$(ls -1 /etc/letsencrypt/live 2>/dev/null | grep -v "README" | head -n 1)
  fi
}

save_env() {
  cat << EOF > "$ENV_FILE"
BOT_TOKEN="$BOT_TOKEN"
CHAT_ID="$CHAT_ID"
BACKUP_PASS="$BACKUP_PASS"
MAIN_DOMAIN="$MAIN_DOMAIN"
EOF
  chmod 600 "$ENV_FILE"
}

get_ip() {
  curl -4 -fsSL --max-time 4 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}'
}

send_tg_msg() {
  local text="$1"
  load_env
  [[ -z "$BOT_TOKEN" || -z "$CHAT_ID" ]] && return 1
  curl -fsSL -X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
    -d "chat_id=${CHAT_ID}" \
    -d "parse_mode=HTML" \
    --data-urlencode "text=${text}" >/dev/null 2>&1
}

send_tg_file() {
  local file_path="$1"
  local caption="$2"
  load_env
  [[ -z "$BOT_TOKEN" || -z "$CHAT_ID" ]] && return 1
  curl -fsSL -X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendDocument" \
    -F "chat_id=${CHAT_ID}" \
    -F "document=@${file_path}" \
    -F "parse_mode=HTML" \
    -F "caption=${caption}" >/dev/null 2>&1
}

banner() {
  clear
  load_env
  local ip
  ip=$(get_ip)
  echo -e "${CYAN}========================================================${NC}"
  echo -e "${BOLD}              EYAD TECH PRO - VPS MANAGER               ${NC}"
  echo -e "${CYAN}========================================================${NC}"
  echo -e " IP: ${GREEN}${ip}${NC}  |  DOMAIN: ${YELLOW}${MAIN_DOMAIN:-Not Set}${NC}"
  if [[ -n "$BOT_TOKEN" && -n "$CHAT_ID" ]]; then
    echo -e " TELEGRAM: ${GREEN}Connected${NC} | WATCHDOG: $(crontab -l 2>/dev/null | grep -q 'watchdog.sh' && echo -e "${GREEN}Active (1m)${NC}" || echo -e "${RED}Off${NC}")"
  else
    echo -e " TELEGRAM: ${RED}Not Configured${NC} | WATCHDOG: $(crontab -l 2>/dev/null | grep -q 'watchdog.sh' && echo -e "${GREEN}Active (1m)${NC}" || echo -e "${RED}Off${NC}")"
  fi
  echo -e "${CYAN}========================================================${NC}"
}

# ------------------------------------------------------------------------------
# 1. TELEGRAM BOT CONFIGURATION
# ------------------------------------------------------------------------------
setup_telegram() {
  banner
  load_env
  echo -e "${BOLD}[1] TELEGRAM BOT & ENCRYPTION SETUP${NC}\n"
  read -rp "Enter Telegram Bot Token [${BOT_TOKEN}]: " in_token
  read -rp "Enter Telegram Chat / Channel ID [${CHAT_ID}]: " in_chat
  read -rp "Enter Backup Encryption Password [${BACKUP_PASS:-eyadtech2026}]: " in_pass

  BOT_TOKEN="${in_token:-$BOT_TOKEN}"
  CHAT_ID="${in_chat:-$CHAT_ID}"
  BACKUP_PASS="${in_pass:-${BACKUP_PASS:-eyadtech2026}}"
  save_env

  local ip
  ip=$(get_ip)
  echo -e "\n${YELLOW}Testing Telegram connection...${NC}"
  if send_tg_msg "✅ <b>EYAD TECH PRO Connected!</b>%0A🖥 <b>Server IP:</b> <code>${ip}</code>%0A🌐 <b>Domain:</b> <code>${MAIN_DOMAIN:-N/A}</code>"; then
    echo -e "${GREEN}[OK] Test message sent to Telegram successfully!${NC}"
  else
    echo -e "${RED}[ERR] Failed to send message. Check Bot Token, Chat ID, and make sure the bot is admin in your channel.${NC}"
  fi
  read -rp "Press ENTER to continue..."
}

# ------------------------------------------------------------------------------
# 2. ENCRYPTED BACKUP & TELEGRAM UPLOAD
# ------------------------------------------------------------------------------
run_backup() {
  local silent="${1:-0}"
  load_env
  local ip timestamp tmp_dir tar_file enc_file user_count
  ip=$(get_ip)
  timestamp=$(date +"%Y%m%d-%H%M")
  tmp_dir="/tmp/eyad_bak_${timestamp}"
  tar_file="/tmp/eyadtech-${timestamp}.tar.gz"
  enc_file="/root/eyadtech-backup-${timestamp}.enc"
  BACKUP_PASS="${BACKUP_PASS:-eyadtech2026}"

  mkdir -p "$tmp_dir/users" "$tmp_dir/configs"

  # Export SSH Users & Expiration Dates (UID >= 1000)
  awk -F: '$3 >= 1000 && $1 != "nobody" {print $1}' /etc/passwd > "$tmp_dir/users/users.list"
  while read -r u; do
    [[ -z "$u" ]] && continue
    grep "^${u}:" /etc/passwd >> "$tmp_dir/users/passwd.bak"
    grep "^${u}:" /etc/shadow >> "$tmp_dir/users/shadow.bak"
    exp=$(chage -l "$u" 2>/dev/null | awk -F': ' '/Account expires/{print $2}')
    echo "${u}|${exp}" >> "$tmp_dir/users/expiry.bak"
  done < "$tmp_dir/users/users.list"
  user_count=$(wc -l < "$tmp_dir/users/users.list" | tr -d ' ')

  # Export V2Ray/Xray, SlowDNS, Stunnel, Let's Encrypt & Env
  [[ -d /usr/local/etc/xray ]] && cp -a /usr/local/etc/xray "$tmp_dir/configs/usr_xray"
  [[ -d /etc/xray ]] && cp -a /etc/xray "$tmp_dir/configs/etc_xray"
  [[ -d /etc/v2ray ]] && cp -a /etc/v2ray "$tmp_dir/configs/etc_v2ray"
  [[ -d /etc/slowdns ]] && cp -a /etc/slowdns "$tmp_dir/configs/etc_slowdns"
  [[ -d /etc/stunnel ]] && cp -a /etc/stunnel "$tmp_dir/configs/etc_stunnel"
  [[ -d /etc/letsencrypt ]] && cp -a /etc/letsencrypt "$tmp_dir/configs/etc_letsencrypt"
  [[ -f "$ENV_FILE" ]] && cp -a "$ENV_FILE" "$tmp_dir/configs/eyadtech.env"

  tar -czf "$tar_file" -C "$tmp_dir" . 2>/dev/null
  openssl enc -aes-256-cbc -pbkdf2 -salt -in "$tar_file" -out "$enc_file" -pass pass:"$BACKUP_PASS" 2>/dev/null

  rm -rf "$tmp_dir" "$tar_file"

  if [[ "$silent" == "0" ]]; then
    echo -e "${GREEN}[OK] Encrypted backup saved at: ${enc_file}${NC}"
    echo -e "${CYAN}     Included SSH Users: ${user_count}${NC}"
  fi

  if [[ -n "$BOT_TOKEN" && -n "$CHAT_ID" ]]; then
    local caption="📦 <b>EYAD TECH Encrypted Backup</b>%0A🖥 <b>IP:</b> <code>${ip}</code>%0A🌐 <b>Domain:</b> <code>${MAIN_DOMAIN:-N/A}</code>%0A👥 <b>SSH Users:</b> <code>${user_count}</code>%0A🔐 <b>Cipher:</b> AES-256-CBC"
    if send_tg_file "$enc_file" "$caption"; then
      [[ "$silent" == "0" ]] && echo -e "${GREEN}[OK] Backup uploaded to Telegram!${NC}"
      echo "$(date): Backup uploaded ($enc_file)" >> "$LOG_FILE"
    else
      [[ "$silent" == "0" ]] && echo -e "${RED}[ERR] Telegram upload failed, local copy kept.${NC}"
    fi
  fi
}

backup_menu() {
  banner
  echo -e "${BOLD}[2] ENCRYPTED BACKUP & AUTO-SCHEDULE${NC}\n"
  echo " 1) Create & Send Encrypted Backup Now"
  echo " 2) Enable Auto-Backup to Telegram (Every 6 Hours)"
  echo " 3) Enable Auto-Backup to Telegram (Every 12 Hours)"
  echo " 4) Disable Auto-Backup"
  echo " 0) Back"
  echo ""
  read -rp "Select option: " opt
  case "$opt" in
    1)
      run_backup 0
      read -rp "Press ENTER to continue..."
      ;;
    2)
      (crontab -l 2>/dev/null | grep -v 'eyadtech.sh --auto-backup'; echo "0 */6 * * * /opt/eyadtech/eyadtech.sh --auto-backup >/dev/null 2>&1") | crontab -
      echo -e "${GREEN}[OK] Auto-backup scheduled every 6 hours.${NC}"
      read -rp "Press ENTER to continue..."
      ;;
    3)
      (crontab -l 2>/dev/null | grep -v 'eyadtech.sh --auto-backup'; echo "0 */12 * * * /opt/eyadtech/eyadtech.sh --auto-backup >/dev/null 2>&1") | crontab -
      echo -e "${GREEN}[OK] Auto-backup scheduled every 12 hours.${NC}"
      read -rp "Press ENTER to continue..."
      ;;
    4)
      crontab -l 2>/dev/null | grep -v 'eyadtech.sh --auto-backup' | crontab -
      echo -e "${YELLOW}[INFO] Auto-backup disabled.${NC}"
      read -rp "Press ENTER to continue..."
      ;;
  esac
}

# ------------------------------------------------------------------------------
# 3. ZERO-DOWNTIME MIGRATION (RESTORE ON NEW VPS)
# ------------------------------------------------------------------------------
restore_backup() {
  banner
  load_env
  echo -e "${BOLD}[3] MIGRATE / RESTORE FROM ENCRYPTED BACKUP${NC}\n"
  echo -e "${CYAN}Available .enc files in /root:${NC}"
  ls -1 /root/*.enc 2>/dev/null || echo " (No .enc files found in /root yet)"
  echo ""
  read -rp "Full path to backup file (e.g. /root/eyadtech-backup-xxxx.enc): " enc_path
  [[ ! -f "$enc_path" ]] && echo -e "${RED}[ERR] File not found!${NC}" && read -rp "Press ENTER..." && return

  read -rp "Enter Decryption Password [${BACKUP_PASS:-eyadtech2026}]: " dec_pass
  dec_pass="${dec_pass:-${BACKUP_PASS:-eyadtech2026}}"

  local tmp_res="/tmp/eyad_restore_$$"
  local tar_res="/tmp/eyad_restore_$$.tar.gz"
  mkdir -p "$tmp_res"

  if ! openssl enc -d -aes-256-cbc -pbkdf2 -in "$enc_path" -out "$tar_res" -pass pass:"$dec_pass" 2>/dev/null; then
    echo -e "${RED}[ERR] Wrong decryption password or corrupted file!${NC}"
    rm -rf "$tmp_res" "$tar_res"
    read -rp "Press ENTER..."
    return
  fi

  tar -xzf "$tar_res" -C "$tmp_res" 2>/dev/null

  # Restore SSH Users + Passwords + Expiration Dates
  if [[ -f "$tmp_res/users/passwd.bak" ]]; then
    while IFS=: read -r uname _ uid gid gecos home shell; do
      [[ -z "$uname" ]] && continue
      if ! id "$uname" &>/dev/null; then
        useradd -M -s "${shell:-/bin/false}" "$uname" 2>/dev/null
      fi
      hash=$(grep "^${uname}:" "$tmp_res/users/shadow.bak" | cut -d: -f2)
      [[ -n "$hash" ]] && usermod -p "$hash" "$uname" 2>/dev/null
      exp=$(grep "^${uname}|" "$tmp_res/users/expiry.bak" | cut -d'|' -f2)
      if [[ -n "$exp" && "$exp" != "never" ]]; then
        chage -E "$exp" "$uname" 2>/dev/null
      fi
      echo -e "${GREEN}[+] Restored SSH user: ${uname} (Expires: ${exp:-never})${NC}"
    done < "$tmp_res/users/passwd.bak"
  fi

  # Restore Protocol Configs & SSL
  [[ -d "$tmp_res/configs/usr_xray" ]] && mkdir -p /usr/local/etc/xray && cp -af "$tmp_res/configs/usr_xray/"* /usr/local/etc/xray/
  [[ -d "$tmp_res/configs/etc_xray" ]] && mkdir -p /etc/xray && cp -af "$tmp_res/configs/etc_xray/"* /etc/xray/
  [[ -d "$tmp_res/configs/etc_v2ray" ]] && mkdir -p /etc/v2ray && cp -af "$tmp_res/configs/etc_v2ray/"* /etc/v2ray/
  [[ -d "$tmp_res/configs/etc_slowdns" ]] && mkdir -p /etc/slowdns && cp -af "$tmp_res/configs/etc_slowdns/"* /etc/slowdns/
  [[ -d "$tmp_res/configs/etc_stunnel" ]] && mkdir -p /etc/stunnel && cp -af "$tmp_res/configs/etc_stunnel/"* /etc/stunnel/
  [[ -d "$tmp_res/configs/etc_letsencrypt" ]] && mkdir -p /etc/letsencrypt && cp -af "$tmp_res/configs/etc_letsencrypt/"* /etc/letsencrypt/
  [[ -f "$tmp_res/configs/eyadtech.env" ]] && cp -af "$tmp_res/configs/eyadtech.env" "$ENV_FILE" && chmod 600 "$ENV_FILE"

  rm -rf "$tmp_res" "$tar_res"

  # Restart All Services
  for svc in ssh sshd dropbear stunnel4 nginx xray v2ray udp-custom badvpn-udpgw slowdns dnstt-server; do
    systemctl is-enabled --quiet "$svc" 2>/dev/null && systemctl restart "$svc" 2>/dev/null
  done

  echo -e "\n${GREEN}[OK] Migration completed! Remember to update your Domain A-Record IP in Cloudflare.${NC}"
  read -rp "Press ENTER to continue..."
}

# ------------------------------------------------------------------------------
# 4. WORRY-FREE SSL MANAGER (AUTO-RENEW + 10-YEAR CERT)
# ------------------------------------------------------------------------------
ssl_manager() {
  banner
  load_env
  echo -e "${BOLD}[4] SSL MANAGER (AUTO-RENEW & 10-YEAR CERT)${NC}\n"
  echo " 1) Enable Auto-Renewing Let's Encrypt Cron (Zero-Expiry for 1+ Year)"
  echo " 2) Generate 10-Year Self-Signed SSL Certificate (Stunnel / TLS Ports)"
  echo " 3) Check Current SSL Certificate Expiry"
  echo " 0) Back"
  echo ""
  read -rp "Select option: " opt
  case "$opt" in
    1)
      (crontab -l 2>/dev/null | grep -v 'certbot renew'; echo "0 3 * * * certbot renew --quiet --deploy-hook 'systemctl reload nginx stunnel4 xray 2>/dev/null || true'") | crontab -
      echo -e "${GREEN}[OK] Daily Let's Encrypt auto-renewal cron installed (runs at 03:00 AM).${NC}"
      read -rp "Press ENTER to continue..."
      ;;
    2)
      read -rp "Domain / CN for 10-Year Cert [${MAIN_DOMAIN:-nl.tlstunnel.space}]: " cert_cn
      cert_cn="${cert_cn:-${MAIN_DOMAIN:-nl.tlstunnel.space}}"
      mkdir -p /etc/stunnel
      openssl req -x509 -nodes -days 3650 -newkey rsa:2048 \
        -keyout /etc/stunnel/stunnel.key \
        -out /etc/stunnel/stunnel.crt \
        -subj "/C=NL/ST=North Holland/L=Amsterdam/O=EYAD TECH/CN=${cert_cn}" 2>/dev/null
      cat /etc/stunnel/stunnel.key /etc/stunnel/stunnel.crt > /etc/stunnel/stunnel.pem
      chmod 600 /etc/stunnel/stunnel.pem /etc/stunnel/stunnel.key
      systemctl restart stunnel4 2>/dev/null || true
      echo -e "${GREEN}[OK] 10-Year SSL certificate generated at /etc/stunnel/stunnel.pem${NC}"
      read -rp "Press ENTER to continue..."
      ;;
    3)
      if [[ -n "$MAIN_DOMAIN" && -f "/etc/letsencrypt/live/$MAIN_DOMAIN/fullchain.pem" ]]; then
        echo -e "\n${CYAN}Let's Encrypt Cert ($MAIN_DOMAIN):${NC}"
        openssl x509 -in "/etc/letsencrypt/live/$MAIN_DOMAIN/fullchain.pem" -noout -dates
      fi
      if [[ -f "/etc/stunnel/stunnel.pem" ]]; then
        echo -e "\n${CYAN}Stunnel 10-Year Cert (/etc/stunnel/stunnel.pem):${NC}"
        openssl x509 -in "/etc/stunnel/stunnel.pem" -noout -dates
      fi
      read -rp "Press ENTER to continue..."
      ;;
  esac
}

# ------------------------------------------------------------------------------
# 5. 24/7 PORT WATCHDOG & SYSTEMD AUTO-HEAL
# ------------------------------------------------------------------------------
setup_watchdog() {
  banner
  echo -e "${BOLD}[5] 24/7 PORT WATCHDOG & AUTO-HEAL${NC}\n"
  echo " 1) Enable 24/7 Watchdog + Systemd Auto-Restart (Recommended)"
  echo " 2) Disable Watchdog"
  echo " 3) View Watchdog Logs"
  echo " 0) Back"
  echo ""
  read -rp "Select option: " opt
  case "$opt" in
    1)
      # Add systemd Restart=always overrides to active services
      for svc in ssh sshd dropbear stunnel4 nginx xray v2ray udp-custom badvpn-udpgw slowdns dnstt-server; do
        if systemctl list-unit-files | grep -q "^${svc}.service"; then
          mkdir -p "/etc/systemd/system/${svc}.service.d"
          cat << 'SVCEOF' > "/etc/systemd/system/${svc}.service.d/override.conf"
[Service]
Restart=always
RestartSec=3
SVCEOF
        fi
      done
      systemctl daemon-reload

      # Create Watchdog script
      cat << 'WDEOF' > /opt/eyadtech/watchdog.sh
#!/usr/bin/env bash
source /opt/eyadtech/.env 2>/dev/null || true
LOG="/var/log/eyadtech-pro.log"
IP=$(hostname -I | awk '{print $1}')

alert_tg() {
  [[ -z "$BOT_TOKEN" || -z "$CHAT_ID" ]] && return
  curl -fsSL -X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
    -d "chat_id=${CHAT_ID}" -d "parse_mode=HTML" \
    --data-urlencode "text=$1" >/dev/null 2>&1
}

for svc in ssh dropbear stunnel4 nginx xray v2ray udp-custom badvpn-udpgw slowdns dnstt-server; do
  if systemctl is-enabled --quiet "$svc" 2>/dev/null; then
    if ! systemctl is-active --quiet "$svc"; then
      systemctl restart "$svc"
      sleep 2
      if systemctl is-active --quiet "$svc"; then
        echo "$(date): [RECOVERED] $svc restarted" >> "$LOG"
        alert_tg "⚠️ <b>Watchdog Auto-Recovery</b>%0A🖥 <b>IP:</b> <code>${IP}</code>%0A🔄 <b>Service:</b> <code>${svc}</code> went down and was automatically restarted."
      else
        echo "$(date): [CRITICAL] $svc failed to restart" >> "$LOG"
        alert_tg "🚨 <b>CRITICAL ALERT</b>%0A🖥 <b>IP:</b> <code>${IP}</code>%0A❌ <b>Service:</b> <code>${svc}</code> is DOWN and failed auto-restart!"
      fi
    fi
  fi
done
WDEOF
      chmod +x "$WATCHDOG_FILE"
      (crontab -l 2>/dev/null | grep -v 'watchdog.sh'; echo "* * * * * /opt/eyadtech/watchdog.sh >/dev/null 2>&1") | crontab -
      echo -e "${GREEN}[OK] 24/7 Port Watchdog & Systemd Auto-Heal enabled!${NC}"
      read -rp "Press ENTER to continue..."
      ;;
    2)
      crontab -l 2>/dev/null | grep -v 'watchdog.sh' | crontab -
      echo -e "${YELLOW}[INFO] Watchdog disabled.${NC}"
      read -rp "Press ENTER to continue..."
      ;;
    3)
      echo -e "\n${CYAN}Last 20 Watchdog / Backup events:${NC}"
      tail -n 20 "$LOG_FILE" 2>/dev/null || echo "Log is empty."
      read -rp "Press ENTER to continue..."
      ;;
  esac
}

# ------------------------------------------------------------------------------
# 6. LIVE PORT & PROTOCOL MONITOR + QUICK SSH USER CREATOR
# ------------------------------------------------------------------------------
ports_and_users() {
  banner
  echo -e "${BOLD}[6] LIVE PORTS STATUS & SSH USERS${NC}\n"
  echo -e "${CYAN}Active Listening Ports:${NC}"
  ss -tulpn | grep -E ':22|:53|:80|:443|:444|:8443|:7300|:5300' | awk '{print "  " $1 " -> " $5}'
  echo -e "\n${CYAN}Active SSH Accounts:${NC}"
  awk -F: '$3 >= 1000 && $1 != "nobody" {print $1}' /etc/passwd | while read -r u; do
    exp=$(chage -l "$u" 2>/dev/null | awk -F': ' '/Account expires/{print $2}')
    echo -e "  - ${GREEN}${u}${NC} (Expires: ${YELLOW}${exp}${NC})"
  done
  echo ""
  echo " 1) Create New SSH Account"
  echo " 2) Delete Expired SSH Accounts"
  echo " 0) Back"
  echo ""
  read -rp "Select option: " opt
  case "$opt" in
    1)
      read -rp "Username: " new_u
      read -rp "Password: " new_p
      read -rp "Duration (days) [30]: " new_d
      new_d="${new_d:-30}"
      exp_date=$(date -d "+${new_d} days" +"%Y-%m-%d")
      useradd -M -s /bin/false -e "$exp_date" "$new_u" 2>/dev/null
      echo "${new_u}:${new_p}" | chpasswd
      load_env
      echo -e "\n${GREEN}========================================${NC}"
      echo -e " Host     : ${MAIN_DOMAIN:-$(get_ip)}"
      echo -e " Username : ${new_u}"
      echo -e " Password : ${new_p}"
      echo -e " Expires  : ${exp_date} (${new_d} days)"
      echo -e "${GREEN}========================================${NC}"
      read -rp "Press ENTER to continue..."
      ;;
    2)
      today_sec=$(date +%s)
      awk -F: '$3 >= 1000 && $1 != "nobody" {print $1}' /etc/passwd | while read -r u; do
        exp=$(chage -l "$u" 2>/dev/null | awk -F': ' '/Account expires/{print $2}')
        if [[ -n "$exp" && "$exp" != "never" ]]; then
          exp_sec=$(date -d "$exp" +%s 2>/dev/null || echo 9999999999)
          if (( exp_sec < today_sec )); then
            userdel -f "$u" 2>/dev/null
            echo -e "${RED}[-] Deleted expired user: ${u}${NC}"
          fi
        fi
      done
      read -rp "Press ENTER to continue..."
      ;;
  esac
}

# Handle CLI flag for Cron Auto-Backup
if [[ "$1" == "--auto-backup" ]]; then
  run_backup 1
  exit 0
fi

# Main Loop
while true; do
  banner
  echo " 1) Telegram Bot & Encryption Setup"
  echo " 2) Encrypted Backup & Auto-Schedule (Telegram)"
  echo " 3) Migrate / Restore Accounts on New VPS"
  echo " 4) SSL Manager (Auto-Renew + 10-Year Cert)"
  echo " 5) 24/7 Port Watchdog & Auto-Heal"
  echo " 6) Live Ports Monitor & SSH Accounts"
  echo " 0) Exit"
  echo ""
  read -rp "Select option: " choice
  case "$choice" in
    1) setup_telegram ;;
    2) backup_menu ;;
    3) restore_backup ;;
    4) ssl_manager ;;
    5) setup_watchdog ;;
    6) ports_and_users ;;
    0) exit 0 ;;
  esac
done
