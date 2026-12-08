# macOS packages for the probe machine in Russia: manifest

The same tests, verdicts and evidence names as the Windows packages in `../windows/`, for the case that a Mac is the
machine at hand (reached by Remote Desktop, no admin rights, no full-tunnel VPN).

| Folder | Zip | Status | Evidence |
|---|---|---|---|
| `phase2b2c-c-READY-NOT-RUN/` | `probe-phase2b2c-c-mac-ru.zip` | READY, NOT RUN. For server C: test 0 smoke (`mac/smoke-links.sh` v1.0), tests 1+2 tunnel with Xray and sing-box (`mac/diagnose-links.sh` v1.6 `--services --name phase2b-tunnel`, variant rule of the Windows package), test 3 monitor (`mac/link-monitor.sh` v1.0 `--name phase2c-monitor`), summary (`mac/probe-summary.sh` v1.1). Xray 26.11.9 and sing-box 1.14.7, macOS arm64 and amd64. | `evidence/` in the unpacked folder: `EVIDENCE-smoke-*`, `EVIDENCE-phase2b-tunnel-*`, `EVIDENCE-phase2c-monitor-*`, `SUMMARY-*`. Tests 0-2 run 2026-12-08: smoke GO, tunnel PASS (`evidence/rupc-mac-2026-12-08/`); test 3 (monitor) not run, so the folder keeps its name until it is run or dropped. |

## Rules

- Each package folder holds only the run files: the `.command` files, `links.txt` (comments only), `services.txt`,
  `README.txt`. The scripts they run (`mac/*.sh`, `lib/params.sh`) come from the repository when the zip is built.
- **Do not edit executed packages**; copy to a new `phaseX-READY-NOT-RUN/` folder, bump the script versions, and
  rename it to `-EXECUTED` once its evidence is in (with an `EXECUTION-RECORD.md` and `RESULTS/`).
- Zips and binaries are never committed. Build a zip with
  `tools/build-mac-probe.sh <folder> --cache <.private/work/downloads/macos>`: it adds the Xray and sing-box release
  archives for both Mac processors, each checked against the SHA-256 pinned in the builder (the values the releases
  publish), and writes `dist/probe-<name>-mac-ru.zip`.
- End-to-end test of a package: `bash tools/test/test-mac-probe-package.sh <folder>` (Docker, a throwaway Xray server).
