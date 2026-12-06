#!/usr/bin/env bash
# SSH hardening + UFW + Fail2ban for Debian / Ubuntu / Kali.
# Usage: sudo ./setup.sh
#        sudo SSH_PORT=2200 MAX_RETRY=5 ./setup.sh
set -Eeuo pipefail

SSH_PORT="${SSH_PORT:-2222}"
PERMIT_ROOT_LOGIN="${PERMIT_ROOT_LOGIN:-no}"
PASSWORD_AUTH="${PASSWORD_AUTH:-yes}"      # set to "no" ONLY after your SSH key works
MAX_RETRY="${MAX_RETRY:-3}"
FIND_TIME="${FIND_TIME:-10m}"
BAN_TIME="${BAN_TIME:-1h}"
BAN_MULTIPLIERS="${BAN_MULTIPLIERS:-1 3 9 27 81}"   # x BAN_TIME per repeat ban
BAN_MAX_TIME="${BAN_MAX_TIME:-7d}"                  # cap, no ban is longer than this
DB_PURGE_AGE="${DB_PURGE_AGE:-30d}"                 # how long an IP is remembered
IGNORE_IP="${IGNORE_IP:-127.0.0.1/8 ::1}"  # add your admin IP, space separated
SKIP_UPGRADE="${SKIP_UPGRADE:-0}"

DROPIN_DIR="/etc/ssh/sshd_config.d"
DROPIN="${DROPIN_DIR}/00-hardening.conf"   # 00 = read first, wins over 50-cloud-init.conf
SSHD_MAIN="/etc/ssh/sshd_config"

log()  { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
trap 'die "Failed at line $LINENO: $BASH_COMMAND"' ERR

[[ $EUID -eq 0 ]] || die "Run as root: sudo ./setup.sh"
[[ "$SSH_PORT" =~ ^[0-9]+$ ]] && (( SSH_PORT >= 1 && SSH_PORT <= 65535 )) || die "Invalid SSH_PORT: $SSH_PORT"
command -v apt-get >/dev/null || die "This script supports Debian/Ubuntu/Kali (apt) only"

export DEBIAN_FRONTEND=noninteractive

# 1. Update + install
log "Step 1/5: update system and install packages"
apt-get update -y
if [[ "$SKIP_UPGRADE" != "1" ]]; then apt-get upgrade -y; fi
apt-get install -y openssh-server ufw fail2ban

# 2. SSH hardening
log "Step 2/5: harden SSH (port ${SSH_PORT})"
mkdir -p "$DROPIN_DIR" /run/sshd
BACKUP="${SSHD_MAIN}.bak.$(date +%Y%m%d%H%M%S)"
cp -a "$SSHD_MAIN" "$BACKUP"
rm -f "${DROPIN_DIR}/99-hardening.conf"    # leftover from the older version

# Include must be at the top (sshd is first-match-wins)
if ! grep -Eq '^\s*Include\s+/etc/ssh/sshd_config\.d/' "$SSHD_MAIN"; then
  sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' "$SSHD_MAIN"
fi

# "Port" is cumulative: comment out every other Port line or sshd listens on both
sed -i -E 's/^\s*Port\s+.*/# &  (disabled by setup.sh)/' "$SSHD_MAIN"
for f in "$DROPIN_DIR"/*.conf; do
  if [[ -e "$f" && "$f" != "$DROPIN" ]]; then
    sed -i -E 's/^\s*Port\s+.*/# &  (disabled by setup.sh)/' "$f"
  fi
done

cat > "$DROPIN" << CONF
# Managed by ssh-hardening-fail2ban/setup.sh
Port ${SSH_PORT}
PermitRootLogin ${PERMIT_ROOT_LOGIN}
PasswordAuthentication ${PASSWORD_AUTH}
PermitEmptyPasswords no
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
CONF

if ! sshd -t; then
  warn "sshd config test failed, restoring backup"
  cp -a "$BACKUP" "$SSHD_MAIN"
  rm -f "$DROPIN"
  die "Nothing was changed. Check the sshd -t output above."
fi
log "sshd config OK"

# Verify the values sshd will really use (catches overrides from other config files)
EFF_ROOT=$(sshd -T | awk '$1=="permitrootlogin"{print $2; exit}')
EFF_PASS=$(sshd -T | awk '$1=="passwordauthentication"{print $2; exit}')
[[ "$EFF_ROOT" == "$PERMIT_ROOT_LOGIN" ]] || die "Effective PermitRootLogin is '$EFF_ROOT', expected '$PERMIT_ROOT_LOGIN' (another config file overrides it)"
[[ "$EFF_PASS" == "$PASSWORD_AUTH" ]] || die "Effective PasswordAuthentication is '$EFF_PASS', expected '$PASSWORD_AUTH' (another config file overrides it)"
log "Effective: PermitRootLogin=$EFF_ROOT PasswordAuthentication=$EFF_PASS"

# 3. Firewall: allow the SSH port BEFORE enabling UFW
log "Step 3/5: configure UFW"
ufw default deny incoming
ufw default allow outgoing
ufw allow "${SSH_PORT}/tcp" comment 'SSH'
if [[ "$SSH_PORT" != "22" ]]; then
  ufw delete allow 22/tcp >/dev/null 2>&1 || true
  ufw delete allow OpenSSH >/dev/null 2>&1 || true
fi
ufw --force enable

# 4. Restart SSH
log "Step 4/5: restart SSH"
if systemctl cat ssh.socket >/dev/null 2>&1; then
  systemctl disable --now ssh.socket >/dev/null 2>&1 || true   # socket activation would keep port 22
fi
if systemctl cat ssh.service >/dev/null 2>&1; then SSH_UNIT=ssh; else SSH_UNIT=sshd; fi
systemctl enable "$SSH_UNIT" >/dev/null 2>&1 || true
systemctl restart "$SSH_UNIT"

# 5. Fail2ban
log "Step 5/5: configure Fail2ban"
mkdir -p /etc/fail2ban/jail.d
cat > /etc/fail2ban/jail.d/sshd-hardening.local << CONF
# Managed by ssh-hardening-fail2ban/setup.sh
[DEFAULT]
ignoreip  = ${IGNORE_IP}
bantime   = ${BAN_TIME}
findtime  = ${FIND_TIME}
maxretry  = ${MAX_RETRY}
banaction = ufw

# Repeat offenders: each new ban is longer (1h -> 3h -> 9h ...)
bantime.increment   = true
bantime.multipliers = ${BAN_MULTIPLIERS}
bantime.maxtime     = ${BAN_MAX_TIME}

[sshd]
enabled = true
port    = ${SSH_PORT}
backend = systemd
mode    = aggressive
CONF

# Keep ban history long enough, default is 1 day and then the counter resets
cat > /etc/fail2ban/fail2ban.local << CONF
# Managed by ssh-hardening-fail2ban/setup.sh
[Definition]
dbpurgeage = ${DB_PURGE_AGE}
CONF

systemctl enable fail2ban >/dev/null 2>&1 || true
systemctl restart fail2ban
sleep 2

echo
log "Done."
ss -tlnp | grep -E ":${SSH_PORT}\b" || warn "sshd is not listening on ${SSH_PORT}"
fail2ban-client status sshd || warn "sshd jail not active yet"
echo
warn "KEEP THIS SESSION OPEN. In a NEW terminal verify:  ssh <user>@<server-ip> -p ${SSH_PORT}"
warn "AWS: open TCP ${SSH_PORT} in the EC2 security group before you log out."
warn "Rollback: cp ${BACKUP} ${SSHD_MAIN} && rm ${DROPIN} && systemctl restart ${SSH_UNIT}"
