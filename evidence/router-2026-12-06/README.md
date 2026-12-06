# BERYL-7C95 set-up, 2026-12-06: the logs that show each milestone

Redacted copies (addresses and MAC addresses replaced); the raw logs, every repeated attempt included, are in
`.private/evidence-raw/router-unit1-2026-12-06/`. Steps: Router setup tab; problems: `docs/LESSONS.md`.

| Log | Shows |
|---|---|
| `router-reach-...082033`, `...082938`, `...084045` | the computer could not reach the router: no address, then no answer, then a VPN tunnel in the way (L61) |
| `router-state-...085124`, `...085507` | settings storage NOT READY, then READY (L61) |
| `router-set-lan-...085525`, `router-reach-...085734` | LAN moved to 10.77.0.1, reachable there after the reboot |
| `router-uplink-...090723`, `...091321` | NO INTERNET on the provider's line itself, ONLINE behind TPLINK-2195 (L62) |
| `router-kit-copy-...`, `router-kit-install-...` | Podkop installed from the offline kit, podkop-engine version proven |
| `router-vpn-V2-...`, `-V4-`, `-V5-`, `-no-wan-`, `-repeater-` | traffic through server C; after a reboot (V4) and a cable cut (V5); no internet without WAN; as a repeater |
| `router-podkop-check-...155146` | Podkop's own check: all 20 passed |
| `router-snapshot-...172606` | storage and memory at the end of the day: no anomaly |
| `speed-urlcheck-...153001` | which download sources the network lets through (chose speed-test.sh's defaults) |
