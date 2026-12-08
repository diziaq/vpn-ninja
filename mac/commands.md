# Mac commands (run in Terminal; prompt looks like `~]`)

Terms: [glossary](../docs/GLOSSARY.md).

New server from order to working VPN: `docs/NEW-SERVER.md` (step by step). The SSH key is
`.private/sealed/secrets/vpn_servers` (ed25519, with a passphrase; created once on 2026-11-05 as
`ssh-keygen -t ed25519 -C vpn-servers -f .private/sealed/secrets/vpn_servers`, at first under `~/.ssh/`, since 2026-12-01 only in
`.private/sealed/secrets/`; never copied into HOME). Known hosts: `.private/work/known_hosts`.
On the work Mac, disconnect GlobalProtect before managing personal servers (otherwise the server sees the corporate
address <EMPLOYER_NET> and the employer sees the connection).

## Put the key on a new server, log in
    ssh-copy-id -i .private/sealed/secrets/vpn_servers.pub -o UserKnownHostsFile=.private/work/known_hosts -o StrictHostKeyChecking=accept-new root@SERVER-IP
    ssh -i .private/sealed/secrets/vpn_servers -o UserKnownHostsFile=.private/work/known_hosts root@SERVER-IP
    # If "REMOTE HOST IDENTIFICATION HAS CHANGED" after a reinstall:
    ssh-keygen -R SERVER-IP -f .private/work/known_hosts

## Verify password login is really disabled
    bash mac/login-test.sh --name <name> --ip SERVER-IP --password off
    # Expected: "PASS password login is off (server offers only: publickey)"

## Check public DNS of a host (bypasses the corporate VPN resolver)
    dig +short HOSTNAME @1.1.1.1

## Server scripts from the Mac (no IP or host is written into any script)
Run from the repository root. Every script takes its values as parameters; missing ones are asked, and its first
line shows every value used. Set the common ones once per window:

    source .private/work/paths.env                    # key, known hosts, log folder, programs (from tools/templates/)
    export VPN_NAME=C VPN_IP=203.0.113.10
    ssh-add --apple-use-keychain "$VPN_KEY"

    bash mac/run-on-server.sh --script server/harden-server.sh             # OS baseline; asks before risky steps
    bash mac/run-on-server.sh --script server/harden-server.sh -- --yes    # same, no questions
    bash mac/run-on-server.sh --script server/setup-server.sh [-- --fallback-sni <domain>]
    bash mac/check-server.sh                                               # route, ports, health report
    bash mac/login-test.sh --password on|off                               # key login works; password login as expected
    bash mac/run-on-server.sh --script server/journal-report.sh [-- --top N]
    bash mac/load-test.sh --bytes 1G --direct                              # docs/BANDWIDTH-TESTS.md
    bash mac/proxy-state.sh                                                # what the Mac's network does now
    bash <script> --help                                                   # every parameter with its default

Every run writes one log to the --log-dir folder (redact before committing). Scripts are kept on the server in
`/root/vpn-ninja/`. Links are never printed; read them in an interactive session: `cat /root/vpn-links.txt`.
