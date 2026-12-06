#!/usr/bin/env bash
# Run on the FreeIPA SERVER as a user with an admin ticket (kinit admin).
# Creates a key-only emergency admin that gets root through an IPA sudo rule.
#
#   SSH_PUBKEY="ssh-ed25519 AAAA... emergency" ./01-ipa-server-emergency.sh
#   EMERGENCY_USER=ops-admin NOPASSWD=no SSH_PUBKEY="..." ./01-ipa-server-emergency.sh
set -Eeuo pipefail

EMERGENCY_USER="${EMERGENCY_USER:-emergency}"
RULE_NAME="${RULE_NAME:-emergency-admin}"
SSH_PUBKEY="${SSH_PUBKEY:-}"
NOPASSWD="${NOPASSWD:-yes}"   # yes = sudo needs no password (needed for key-only users)

log()  { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
trap 'die "Failed at line $LINENO: $BASH_COMMAND"' ERR

command -v ipa >/dev/null || die "ipa command not found, run this on the IPA server or an enrolled client"
klist -s 2>/dev/null || die "No Kerberos ticket. Run: kinit admin"
[[ -n "$SSH_PUBKEY" ]] || die 'Set SSH_PUBKEY="ssh-ed25519 AAAA... comment"'

# 1. User
if ipa user-show "$EMERGENCY_USER" >/dev/null 2>&1; then
  warn "User $EMERGENCY_USER already exists, updating key only"
else
  log "Creating user $EMERGENCY_USER"
  ipa user-add "$EMERGENCY_USER" --first=Emergency --last=Admin
fi
ipa user-mod "$EMERGENCY_USER" --sshpubkey="$SSH_PUBKEY" >/dev/null
log "SSH public key set"

# 2. Sudo rule: full root through sudo on all hosts
if ipa sudorule-show "$RULE_NAME" >/dev/null 2>&1; then
  warn "Sudo rule $RULE_NAME already exists"
else
  log "Creating sudo rule $RULE_NAME"
  ipa sudorule-add "$RULE_NAME" --hostcat=all --cmdcat=all --runasusercat=all --runasgroupcat=all
fi
ipa sudorule-add-user "$RULE_NAME" --users="$EMERGENCY_USER" >/dev/null 2>&1 || true
if [[ "$NOPASSWD" == "yes" ]]; then
  ipa sudorule-add-option "$RULE_NAME" --sudooption='!authenticate' >/dev/null 2>&1 || true
  log "sudo will not ask for a password (key-only account)"
fi

# 3. HBAC: only needed when allow_all has been disabled
if ipa hbacrule-show allow_all --all 2>/dev/null | grep -qi 'Enabled: True'; then
  log "HBAC allow_all is enabled, no extra HBAC rule needed"
else
  HBAC="${RULE_NAME}-ssh"
  if ! ipa hbacrule-show "$HBAC" >/dev/null 2>&1; then
    log "allow_all is disabled, creating HBAC rule $HBAC"
    ipa hbacrule-add "$HBAC" --hostcat=all
    ipa hbacrule-add-service "$HBAC" --hbacsvcs=sshd >/dev/null
  fi
  ipa hbacrule-add-user "$HBAC" --users="$EMERGENCY_USER" >/dev/null 2>&1 || true
fi

echo
log "Done. Next, on each client: ./02-client-check.sh $EMERGENCY_USER"
warn "Keep the PRIVATE key offline (password manager / USB). Never store it on the servers."
