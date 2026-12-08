# Guide: reliable internet from inside a restrictive network

A reusable handbook for setting up your own VPN: VLESS + Reality servers on Xray, client apps on the computer and
the phone, an OpenWrt travel router with Podkop, and a probe machine inside the restrictive network. It works for
any country and situation, and every step uses the scripts of this repository.

**For** a confident computer user with no network knowledge, with this repository checked out and a computer with
a terminal. Start with the Map page.

## Read it

Open `guide/index.html` in a browser: one offline file, one tab per page, readable without JavaScript and printable.
The pages themselves are `guide/pages/NN-name.md` (plain Markdown, also readable on their own).

## Build and check

```
python3 guide/src/build_guide.py
python3 tools/guide-lint.py
bash tools/test/test-guide.sh
```

- `build_guide.py` turns `guide/pages/*.md` into `guide/index.html`, in file-name order; a tab is labelled with its
  page's `# Title`. A link `30-router.md#flash` becomes a tab link. It stops (exit 1) and names the page and the link
  when a link points to a missing page or anchor. `--pages DIR --out FILE` builds from another folder.
- `guide-lint.py` checks the pages for the genericity rules below and prints `file:line:rule:text` per hit (exit 1
  on any hit). `--paths FILE ...` checks other files. The words it refuses are in `tools/guide-denylist.txt`.
- `test-guide.sh` tests both with two small pages in a temporary folder.

Edit the pages, then rebuild; never edit `guide/index.html` by hand. Run the lint before every commit of a page.

## Genericity rules

1. No countries, places, providers, hosting companies, marketplaces, workplaces or people: say "restrictive
   network", "the VPN server", "the probe machine"; hosters are chosen by criteria, never by name.
2. No dates, no stories and no record ids of this project: an incident becomes a symptom or a rule.
3. No real address: placeholders in angle brackets (`<SERVER_IP>`, `<CAMOUFLAGE_SITE>`), examples from 192.0.2.x,
   198.51.100.x, 203.0.113.x; "the computer", "macOS" only where a step needs it, "MAC address" in full.
4. Every procedure: Prepare, Act, Check, Expected, If unexpected; by script first, then by hand.
5. Every `bash <script>` shown exists in this repository with those flags; what this project did not prove is
   marked **Not proven:**.
