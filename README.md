# ssh-hardening-fail2ban

SSH hardening + UFW + Fail2ban in one script (Ubuntu / Debian / Kali). Tested flow on Ubuntu EC2.

## Files

| File | Purpose |
|------|---------|
| `setup.sh` | Install and configure everything (safe to re-run) |
| `test.sh`  | `check` config, `attack` to trigger a ban, `unban` |
| `freeipa/` | **Optional**: IPA emergency admin account (see `freeipa/README.md`) |

## Quick start

```bash
chmod +x setup.sh test.sh
sudo ./setup.sh                      # SSH on port 2222
sudo SSH_PORT=22 ./setup.sh          # keep port 22 instead
```

**Before closing your session:**
1. Open TCP `2222` in the AWS security group (UFW now blocks 22).
2. From a second terminal: `ssh ubuntu@<server-ip> -p 2222`

## What it sets

- SSH (`/etc/ssh/sshd_config.d/00-hardening.conf`): custom port, root login off, `MaxAuthTries 3`, `LoginGraceTime 30`, no empty passwords, no X11. Validated with `sshd -t`, auto-rollback on error
- Setup verifies the values sshd really uses (`sshd -T`) for root login and password auth, and stops if another file overrides them
- UFW: deny incoming, allow SSH port **before** enabling, close 22
- Ubuntu `ssh.socket` disabled so SSH does not keep listening on 22
- Fail2ban (`/etc/fail2ban/jail.d/sshd-hardening.local`): 3 failures / 10 min = 1 h ban, bans via UFW
- Repeat offenders get longer bans: 1h, 3h, 9h, 27h, 81h (max 7d, remembered 30d)

## Options

```bash
sudo SSH_PORT=2200 MAX_RETRY=5 BAN_TIME=2h ./setup.sh
sudo BAN_MULTIPLIERS="1 2 4 8" BAN_MAX_TIME=3d ./setup.sh   # custom ban increase
sudo IGNORE_IP="127.0.0.1/8 ::1 203.0.113.10" ./setup.sh   # never ban your own IP
sudo PASSWORD_AUTH=no ./setup.sh                            # only after your SSH key works
```

## Test

```bash
sudo ./test.sh check                      # on the server: all lines should be [PASS]
sudo PASSWORD_AUTH=no ./test.sh check    # same, if you set up with PASSWORD_AUTH=no
./test.sh attack <server-ip>              # from ANOTHER machine: 5 bad logins, expect "banned"
sudo fail2ban-client status sshd          # on the server: banned IP is listed
sudo ./test.sh unban <ip>                 # remove the ban
sudo grep -i increase /var/log/fail2ban.log   # shows the longer ban on repeat offenders
```

## Rollback

```bash
sudo rm /etc/ssh/sshd_config.d/00-hardening.conf
sudo cp /etc/ssh/sshd_config.bak.<timestamp> /etc/ssh/sshd_config
sudo systemctl restart ssh && sudo ufw allow 22/tcp
```

## Troubleshooting

| Problem | Fix |
|---------|-----|
| Script stops | It prints `Failed at line N: <command>`, fix that command and re-run |
| Attack test says not banned | Your IP is in `IGNORE_IP`, or attempts < `MAX_RETRY` |
| Cannot connect on new port | Open the port in the EC2 security group |
| Locked out | Use EC2 Instance Connect / console, then Rollback |
