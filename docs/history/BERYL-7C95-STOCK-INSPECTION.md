# BERYL-7C95: first access and inspection on the stock firmware (unit 1, before OpenWrt)

For whoever unpacks the next GL-MT3000 or wants to know what this unit came with. BERYL-7C95 was then flashed with
OpenWrt 25.12.6 and set up by the Router setup tab (state: `docs/STATUS.md`, section Router).

## First access (stock GL.iNet firmware)

1. Press the reset button on the side to be asked for a new admin password.
2. The Wi-Fi password is on the back label, third line.
3. Join the Wi-Fi `GL-MT3000-...` with it, then open `http://192.168.8.1/` in a browser.
4. Set the admin password (password manager entry `<router_1_password>`; at first it was the same as the Wi-Fi password).
5. To give it internet without a cable: repeater mode, joined to any Wi-Fi at hand.

## What the stock firmware reports

Over SSH (`ssh root@192.168.8.1`, the admin password):

```
BusyBox v1.33.2 (2026-09-24 07:46:22 UTC) built-in shell (ash)
OpenWrt 21.02-SNAPSHOT, r15812+926-46b6ee7ffc

root@GL-MT3000:~# ubus call system board
{
	"kernel": "5.4.211",
	"hostname": "GL-MT3000",
	"system": "ARMv8 Processor rev 4",
	"model": "GL.iNet GL-MT3000",
	"board_name": "glinet,mt3000-snand",
	"release": {
		"distribution": "OpenWrt",
		"version": "21.02-SNAPSHOT",
		"revision": "r15812+926-46b6ee7ffc",
		"target": "mediatek/mt7981",
		"description": "OpenWrt 21.02-SNAPSHOT r15812+926-46b6ee7ffc"
	}
}

root@GL-MT3000:~# free -m
              total        used        free      shared  buff/cache   available
Mem:         491320      198044      200940        5408       92336      271612
Swap:             0           0           0

root@GL-MT3000:~# cat /proc/device-tree/compatible; echo
glinet,mt3000-snandmediatek,mt7981

root@GL-MT3000:~# cat /proc/gl-hw-info/country_code; echo
CN
```

| Finding | Value |
|---|---|
| Firmware | GL.iNet stock, OpenWrt 21.02-SNAPSHOT r15812+926, kernel 5.4.211 |
| Board | `glinet,mt3000-snand`, target `mediatek/mt7981` (official OpenWrt lists this board, so its image fits) |
| Memory | about 480 MB (the numbers `free -m` printed are kilobytes: 491320 KB), no swap |
| Region | `CN` (a CN unit; accepted as MAIN after the Wi-Fi checks W1-W3, D-22) |

## Values this unit needs later (real values in `.private/`, never here)

- **BERYL-7C95's own WAN MAC address:** `<BERYL_7C95_WAN_MAC>` (shown by `router/wan-mac.sh -- --show`).
- **TPLINK-2195's WAN status** (`http://192.168.0.1` &rarr; Status &rarr; WAN): MAC address `<TPLINK_2195_WAN_MAC>`, a
  provider address with a /16 mask and its gateway, two provider DNS servers. The provider's line lets through only
  that MAC address (L62); borrowing it on BERYL: cookbook "Show another device's MAC address on the WAN socket (and back)".
- Real values: `.private/evidence-raw/router-unit1-2026-12-06/home-network-values.md`.
