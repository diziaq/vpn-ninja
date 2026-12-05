# Ethernet adapters for a MacBook without a LAN port

For the user buying an adapter to set up the router (the [router setup](src/pages/router-setup.html) needs a cable for
flashing and for recovery mode). Terms: [glossary](GLOSSARY.md). Checked 2026-12-05 against the sources linked.

**What matters:** works on current macOS **without installing a driver** (a driver install is a hurdle on a fresh or
managed Mac, and macOS has broken third-party network drivers before). Speed hardly matters: the firmware is
9.5 MB, the router kit 13 MB.

**Rule of thumb:** a **Realtek RTL8153** chip works without a driver; **ASIX AX88179** (older units) needed a driver
on newer macOS, the newer **AX88179A** does not ([Plugable on ASIX and macOS](https://kb.plugable.com/en_US/asix-driver-fixes-macos-11-big-sur-ethernet)).

## Confirmed by the maker: no driver on macOS

| # | Model | Plugs into | Chip | Maker's statement |
|---|---|---|---|---|
| 1 | **TP-Link UE300C** | USB-C | RTL8153 | "Plug and Play in ... Mac OS X (10.9 and later)" ([TP-Link UE300C](https://www.tp-link.com/products/details/ue300c.html)) |
| 2 | **TP-Link UE300** | USB-A (with a USB-A to USB-C adapter) | RTL8153 | "Driver Free Installation for ... macOS 10.9 and later" ([TP-Link UE300](https://www.tp-link.com/products/details/ue300.html)) |
| 3 | **Plugable USBC-TE1000** | USB-C | Realtek | "a perfect match for macOS with no driver install" ([Plugable USBC-TE1000](https://plugable.com/products/USBC-TE1000)) |
| 4 | **Belkin INC001** (Ethernet + charging) | USB-C | not stated | "plug-and-play ... works universally with Mac" ([Belkin INC001](https://www.belkin.com/us/support-article?articleNum=317131)) |

TP-Link is the easiest to find in Russia and Georgia (assumption, not checked per shop).

## Likely, but not confirmed by the maker for current macOS

| Model | Plugs into | Why only "likely" |
|---|---|---|
| Belkin F2CU040 (gigabit) | USB-C | A retailer lists native macOS support (10.10+); one user report of trouble on macOS Monterey ([Apple Community](https://discussions.apple.com/thread/253584729)). |
| Plugable USBC-E1000 | USB-C | Plug-and-play only for newer AX88179A units; older units needed a driver ([Plugable USBC-E1000](https://plugable.com/products/usbc-e1000)). |
| StarTech US1GC30A | USB-C | RTL8153, "Mac OS 10.15.6 or later" on the datasheet, which does not say driver-free ([datasheet](https://media.startech.com/cms/pdfs/us1gc30a_datasheet.pdf)). |
| Anker USB-C to Ethernet (A83130A2) | USB-C | Retailer says "no drivers"; some Anker units use ASIX chips ([B&H listing](https://www.bhphotovideo.com/c/product/1907783-REG/anker_a83130a2_usb_c_to_ethernet_adapter.html)). |

Unknown models (for example 5BITES UA3C-45-08BK, specifications not found): buy only with a return option.

## Check it the same day

1. Plug it in; **System Settings → Network** must show a new Ethernet / USB LAN entry, with nothing installed.
2. Cable to the router's LAN port: the entry turns green with an address like `192.168.8.x` (stock firmware).
3. The chip is shown in **System Information → USB** if anything does not work.
