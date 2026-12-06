#!/usr/bin/env bash
# Test step for ssh-hardening-fail2ban.
#   sudo ./test.sh check                           # on the SERVER: verify the configuration
#   (if you set up with PASSWORD_AUTH=no: sudo PASSWORD_AUTH=no ./test.sh check)
#   ./test.sh attack <server-ip> [port] [attempts] # from ANOTHER machine: trigger a ban
#   sudo ./test.sh unban <ip>                      # on the SERVER: remove a ban
set -u

PASS=0; FAIL=0
ok()  { printf '\033[1;32m[PASS]\033[0m %s\n' "$*"; PASS=$((PASS+1)); }
bad() { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*"; FAIL=$((FAIL+1)); }

cmd_check() {
  [[ $EUID -eq 0 ]] || { echo "Run as root: sudo ./test.sh check"; exit 1; }
  local port maxtries root pw expected_pw
  port=$(sshd -T 2>/dev/null | awk '$1=="port"{print $2; exit}')
  root=$(sshd -T 2>/dev/null | awk '$1=="permitrootlogin"{print $2; exit}')
  pw=$(sshd -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2; exit}')
  maxtries=$(sshd -T 2>/dev/null | awk '$1=="maxauthtries"{print $2; exit}')
  [[ -n "$port" ]] && ok "sshd configured port: $port" || { bad "cannot read sshd config"; exit 1; }

  ss -tln | grep -qE ":${port}\b" && ok "sshd listening on $port" || bad "sshd NOT listening on $port"
  if [[ "$port" != "22" ]]; then
    if ss -tln | grep -qE ":22\b"; then bad "something still listens on 22"; else ok "port 22 is closed"; fi
  fi

  [[ "$root" == "no" ]] && ok "root login disabled" || bad "root login not disabled ($root)"
  expected_pw="${PASSWORD_AUTH:-yes}"
  [[ "$pw" == "$expected_pw" ]] && ok "PasswordAuthentication = $pw" || bad "PasswordAuthentication is '$pw', expected '$expected_pw'"
  [[ "${maxtries:-99}" -le 3 ]] && ok "MaxAuthTries <= 3" || bad "MaxAuthTries too high (${maxtries:-?})"

  ufw status | grep -q "Status: active" && ok "UFW active" || bad "UFW inactive"
  ufw status | grep -qE "^${port}/tcp\s+ALLOW" && ok "UFW allows ${port}/tcp" || bad "UFW rule for ${port}/tcp missing"

  systemctl is-active --quiet fail2ban && ok "fail2ban running" || bad "fail2ban not running"
  fail2ban-client status sshd >/dev/null 2>&1 && ok "sshd jail active" || bad "sshd jail not active"

  echo; echo "Result: $PASS passed, $FAIL failed"
  fail2ban-client status sshd 2>/dev/null
  [[ $FAIL -eq 0 ]]
}

cmd_attack() {
  local host="${1:-}" port="${2:-${SSH_PORT:-2222}}" attempts="${3:-5}"
  [[ -n "$host" ]] || { echo "Usage: ./test.sh attack <server-ip> [port] [attempts]"; exit 1; }
  command -v sshpass >/dev/null || { echo "Installing sshpass..."; sudo apt-get install -y sshpass >/dev/null; }

  echo "Sending $attempts failed logins to $host:$port (run this from a machine you do NOT administer from)"
  for i in $(seq 1 "$attempts"); do
    sshpass -p 'wrong-password' ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      -o PubkeyAuthentication=no -o PreferredAuthentications=password \
      -o ConnectTimeout=5 -p "$port" fakeuser@"$host" true >/dev/null 2>&1
    echo "  attempt $i done"
    sleep 1
  done

  sleep 2
  if timeout 5 bash -c "</dev/tcp/${host}/${port}" 2>/dev/null; then
    bad "still able to connect: the IP was NOT banned (check maxretry / ignoreip on the server)"
    exit 1
  else
    ok "connection blocked: this IP is banned"
    echo "On the server verify: sudo fail2ban-client status sshd"
    echo "Unban with:           sudo ./test.sh unban <this-machine-ip>"
  fi
}

cmd_unban() {
  [[ $EUID -eq 0 ]] || { echo "Run as root"; exit 1; }
  [[ -n "${1:-}" ]] || { echo "Usage: sudo ./test.sh unban <ip>"; exit 1; }
  fail2ban-client set sshd unbanip "$1"
}

case "${1:-}" in
  check)  cmd_check ;;
  attack) shift; cmd_attack "$@" ;;
  unban)  shift; cmd_unban "$@" ;;
  *) echo "Usage: $0 {check|attack <server-ip> [port] [attempts]|unban <ip>}"; exit 1 ;;
esac
