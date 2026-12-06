#!/usr/bin/env bash
# Local key-only fallback admin, used when IPA / SSSD is down.
#   sudo SSH_PUBKEY="ssh-ed25519 AAAA... breakglass" ./03-local-breakglass.sh
set -Eeuo pipefail

BG_USER="${BG_USER:-breakglass}"
SSH_PUBKEY="${SSH_PUBKEY:-}"

[[ $EUID -eq 0 ]] || { echo "Run as root: sudo ./03-local-breakglass.sh"; exit 1; }
[[ -n "$SSH_PUBKEY" ]] || { echo 'Set SSH_PUBKEY="ssh-ed25519 AAAA... comment"'; exit 1; }

id "$BG_USER" >/dev/null 2>&1 || adduser --disabled-password --gecos "" "$BG_USER"
install -d -m 700 -o "$BG_USER" -g "$BG_USER" "/home/${BG_USER}/.ssh"
echo "$SSH_PUBKEY" > "/home/${BG_USER}/.ssh/authorized_keys"
chown "$BG_USER:$BG_USER" "/home/${BG_USER}/.ssh/authorized_keys"
chmod 600 "/home/${BG_USER}/.ssh/authorized_keys"

echo "${BG_USER} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/90-${BG_USER}"
chmod 440 "/etc/sudoers.d/90-${BG_USER}"
visudo -cf "/etc/sudoers.d/90-${BG_USER}" >/dev/null

echo "[+] Local break-glass user '${BG_USER}' ready (key-only, no password)."
echo "[!] Keep the private key offline. Check logins with: sudo grep sudo /var/log/auth.log"
