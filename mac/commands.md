# Mac commands (run in Terminal; prompt looks like `~]`)

Terms: [glossary](../docs/GLOSSARY.md).

New server from order to working VPN: `docs/NEW-SERVER.md` (step by step). The SSH key is
`.private/secrets/vpn_servers` (ed25519, with a passphrase; created once on 2026-11-05 as
`ssh-keygen -t ed25519 -C vpn-servers -f .private/secrets/vpn_servers`, at first under `~/.ssh/`, since 2026-12-01 only in
`.private/secrets/`; never copied into HOME). Known hosts: `.private/known_hosts`.
On the work Mac, disconnect GlobalProtect before managing personal servers (otherwise the server sees the corporate
address <EMPLOYER_NET> and the employer sees the connection).

## Put the key on a new server, log in
    ssh-copy-id -i .private/secrets/vpn_servers.pub -o UserKnownHostsFile=.private/known_hosts -o StrictHostKeyChecking=accept-new root@SERVER-IP
    ssh -i .private/secrets/vpn_servers -o UserKnownHostsFile=.private/known_hosts root@SERVER-IP
    # If "REMOTE HOST IDENTIFICATION HAS CHANGED" after a reinstall:
    ssh-keygen -R SERVER-IP -f .private/known_hosts

## Verify password login is really disabled
    bash mac/login-test.sh <name> SERVER-IP --password off
    # Expected: "PASS password login is off (server offers only: publickey)"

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
