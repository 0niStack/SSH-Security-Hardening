#!/usr/bin/env bash
# Run on an enrolled CLIENT (the host you hardened with setup.sh).
#   sudo ./02-client-check.sh [emergency-user]
set -u
U="${1:-emergency}"
PASS=0; FAIL=0
ok()  { printf '\033[1;32m[PASS]\033[0m %s\n' "$*"; PASS=$((PASS+1)); }
bad() { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*"; FAIL=$((FAIL+1)); }

[[ $EUID -eq 0 ]] || { echo "Run as root: sudo ./02-client-check.sh"; exit 1; }

systemctl is-active --quiet sssd && ok "sssd running" || bad "sssd not running"
grep -E '^sudoers:.*sss' /etc/nsswitch.conf >/dev/null && ok "nsswitch sudoers uses sss" \
  || bad "sudoers: sss missing in /etc/nsswitch.conf (client installed with --no-sudo?)"
sss_cache -E >/dev/null 2>&1
id "$U" >/dev/null 2>&1 && ok "user $U resolves through SSSD" || bad "user $U not found (check ipa client enrolment)"
sudo -l -U "$U" 2>/dev/null | grep -q 'ALL' && ok "$U has sudo rights" || bad "$U has no sudo rights (check the IPA sudo rule)"
sshd -T 2>/dev/null | awk '$1=="authorizedkeyscommand"{f=1} END{exit !f}' \
  && ok "sshd reads SSH keys from IPA (AuthorizedKeysCommand)" \
  || bad "AuthorizedKeysCommand not set: IPA keys will not work"
[[ "$(sshd -T 2>/dev/null | awk '$1=="permitrootlogin"{print $2}')" == "no" ]] \
  && ok "direct root SSH login stays disabled" || bad "root SSH login is not disabled"

echo; echo "Result: $PASS passed, $FAIL failed"
echo "Final test from your PC: ssh ${U}@<server-ip> -p <port>  then: sudo -i"
[[ $FAIL -eq 0 ]]
