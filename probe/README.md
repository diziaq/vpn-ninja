# probe/: one Python probe package for every OS

A reusable probe framework: the same test stages, verdicts and evidence on Windows, macOS and Linux, driven from
one interactive entry point. It replaces in function the PowerShell kit (`windows/phase2b2c-c-READY-NOT-RUN/`)
and the macOS kit (`macos-probe/`, `mac/*-links.sh`); those stay as they are.

## Layout

| Path | What |
|---|---|
| `probe.py` | the single entry point (`python3 probe.py [--config FILE]`); refuses Python older than 3.9 |
| `probe_lib/` | the framework (standard library only): `app` (check, then menu), `check`, `smoke`, `full`, `monitor` (runs in the foreground of its window; one lock file), `pack`, `summary`, `state` (recommendation), `verdict` (the rules, pure functions), `config` (strict `probe.ini` loader), `links` (vless parsing, client configs), `clients` (bin sets, checksums, running a client), `evidence`, `net` (curl), `ui`, `util` |
| `probe_lib/bins.json` | the client release archives per OS and CPU with their pinned SHA-256: read by the builder and by the probe's check (declared once) |
| `packages/<package>/` | a package: `package.json` (its plan: link keys and their transport, evidence names, country) and `probe.ini` (the config template, placeholders only) |
| `user/` | `README.txt`, `README-RU.txt` for whoever sits at the probe machine, with `{unpack}` and `{start}` filled per OS from `os-text.json` by the builder |
| `START.cmd`, `START.command`, `start.sh` | thin launchers (one per bundle): refuse to run from inside the zip, find Python 3.9+, run `probe.py` |
| `tests/` | `python3 -m unittest discover -s tests` (run from `probe/`, also with macOS's `/usr/bin/python3` 3.9) |

## Build and test

```
python3 tools/build-probe.py phase2b2c-c [--os win|mac|linux] [--arch both|arm64|x64]
    # one OS per bundle; asked when not given. win: x64 only -> dist/probe-phase2b2c-c-win-ru.zip
    # mac, linux: both CPUs -> dist/probe-phase2b2c-c-<os>-ru.zip; one CPU -> ...-<os>-<arch>-ru.zip
    # bundle.json in the bundle names its sets; the probe's check says which bundle to build when they do not fit
cd probe && python3 -m unittest discover -s tests                 # unit tests
bash tools/test/test-probe-py.sh [mac|linux|all]                  # end to end, Docker, a throwaway Xray server
```

## A new package

Copy `packages/phase2b2c-c/` to `packages/<name>/`, change `package.json` (link keys with `transport` vision or
xhttp, evidence names, country) and the `[server]` keys of `probe.ini` to match (a unit test checks the template's
link keys against the plan), adjust the site defaults for the country. Stages and verdict rules are shared.

## Why Python 3.9 and no type checker gate

The probe runs on machines we do not control: macOS ships `/usr/bin/python3` 3.9.6, so the code keeps to 3.9 and
the standard library (the general rule of 3.11+ does not apply: it must run where 3.11 is not available). mypy and
ruff were not installed on the machine this was built on; the code is untyped and checked by its unit tests and the
end-to-end test only.
