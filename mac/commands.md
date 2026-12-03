# Mac commands (run in Terminal; prompt looks like `~]`)

Server A: `<SERVER_A_IP>` (Time4VPS, Lithuania). SSH key: `~/.ssh/vpn_servers` (ed25519, has a passphrase).
Tip: disconnect GlobalProtect before managing personal servers (otherwise the server sees the corporate IP <EMPLOYER_NET> and the employer sees the connection).

## SSH key (already created on 2026-11-05)
    ssh-keygen -t ed25519 -f ~/.ssh/vpn_servers -C vpn-servers
    cat ~/.ssh/vpn_servers.pub

## New server: put key, log in
    ssh-copy-id -i ~/.ssh/vpn_servers.pub root@SERVER-IP
    ssh -i ~/.ssh/vpn_servers root@SERVER-IP
    # If "REMOTE HOST IDENTIFICATION HAS CHANGED" after a reinstall:
    ssh-keygen -R SERVER-IP

## Copy a script to the server and run it
    scp -i ~/.ssh/vpn_servers server/setup-server.sh root@SERVER-IP:/root/
    ssh -i ~/.ssh/vpn_servers root@SERVER-IP 'bash /root/setup-server.sh'

## Verify password login is really disabled (clean test, ignores local ssh config/agent)
    ssh -F /dev/null -o IdentityAgent=none -o PubkeyAuthentication=no -o PreferredAuthentications=password root@SERVER-IP
    # Expected: "Permission denied (publickey)."

## Check public DNS of a host (bypasses the corporate VPN resolver)
    dig +short HOSTNAME @1.1.1.1

## Server scripts from the Mac (no IP or host is written into any script)
Run from the repository root. `<name>` is a short label (A, B) used in log names; `<ip>` is the server's IPv4.
The key stays in `.private/secrets/vpn_servers` (never copied into HOME); load it once per login session:

    ssh-add --apple-use-keychain .private/secrets/vpn_servers

    bash mac/run-on-server.sh <name> <ip> server/harden-server.sh            # OS baseline; asks before risky steps
    bash mac/run-on-server.sh <name> <ip> server/harden-server.sh --yes      # same, no questions
    bash mac/run-on-server.sh <name> <ip> server/setup-server.sh [--fallback-sni <domain>]
    bash mac/check-server.sh <name> <ip>                                     # route, ports, health report
    bash mac/login-test.sh <name> <ip> --password on|off                     # key login works; password login as expected
    bash mac/run-on-server.sh <name> <ip> server/journal-report.sh [--top N] # what fills the journal; what a cleanup frees
    bash mac/run-on-server.sh <name> <ip> server/journal-report.sh --sieve 1h --source sshd --since 2026-12-01   # one line per kind per hour

Every run writes one log to `.private/evidence-raw/` (redact before committing). Scripts are kept on the server
in `/root/vpn-ninja/`. Links are never printed; read them in an interactive session: `cat /root/vpn-links.txt`.
