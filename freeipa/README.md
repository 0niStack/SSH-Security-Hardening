# freeipa (optional)

Adds an **emergency admin** that logs in through FreeIPA/SSSD and gets root via `sudo`.
Direct `root` SSH login stays **off** (`PermitRootLogin no`). Skip this folder if you do not use FreeIPA.

## Files

| Script | Run on | Purpose |
|--------|--------|---------|
| `01-ipa-server-emergency.sh` | IPA server | Creates the user, SSH key, sudo rule (and HBAC rule if needed) |
| `02-client-check.sh` | Each hardened client | Checks SSSD, sudo and key lookup work |
| `03-local-breakglass.sh` | Each client (optional) | Local key-only admin for when IPA/SSSD is down |

## Steps

```bash
# 1. IPA server
kinit admin
SSH_PUBKEY="ssh-ed25519 AAAA... emergency" ./01-ipa-server-emergency.sh

# 2. Client (after ../setup.sh)
sudo ./02-client-check.sh emergency
ssh emergency@<server-ip> -p 2222        # then: sudo -i

# 3. Optional local fallback
sudo SSH_PUBKEY="ssh-ed25519 AAAA... breakglass" ./03-local-breakglass.sh
```

Options for step 1: `EMERGENCY_USER` (default `emergency`), `RULE_NAME` (default `emergency-admin`), `NOPASSWD=no` to make sudo ask for a password.

## Notes

- **Key-only account:** no password means no password lockout, and sudo needs `NOPASSWD` (default `yes`). Use `NOPASSWD=no` only if you also set a password with `ipa passwd emergency`
- **IPA lockout:** 6 failed logins lock an IPA account. Keep Fail2ban `MAX_RETRY=3` so the IP is banned first
- **Keep `PASSWORD_AUTH=yes`** in `../setup.sh` unless every IPA user has an SSH key stored in IPA
- **Bastion/NAT:** add shared IPs to `IGNORE_IP` in `../setup.sh`, or one typo bans everyone
- **Not covered:** the IPA web UI, Kerberos and LDAP ports need their own jails
- **Audit:** `sudo grep sudo /var/log/auth.log` shows every use of the account
- **Last resort:** EC2 Instance Connect / SSM Session Manager

## Troubleshooting

| Problem | Fix |
|---------|-----|
| `sudo` says not allowed | `sudo sss_cache -E`, then check `sudo -l -U emergency` |
| Login denied | HBAC: the script creates a rule when `allow_all` is disabled, check `ipa hbactest` |
| Key not accepted | `sshd -T \| grep authorizedkeyscommand`, then `ipa user-show emergency --all \| grep -i ssh` |
