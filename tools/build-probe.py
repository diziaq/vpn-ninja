#!/usr/bin/env python3
"""build-probe.py v1.2 - build a probe bundle zip for exactly one OS from probe/.

    python3 tools/build-probe.py phase2b2c-c [--os win|mac|linux] [--arch both|arm64|x64] [--private DIR] [--dist-dir DIR]
      win              -> dist/probe-<package>-win-<country>.zip          (x64 programs only)
      mac|linux, both  -> dist/probe-<package>-<os>-<country>.zip         (arm64 and x64 programs; the probe picks by
                                                                          the CPU it runs on)
      mac|linux, one   -> dist/probe-<package>-<os>-<arch>-<country>.zip
    Each zip holds one folder of the same name. Without --os the builder asks (1 windows, 2 macos, 3 linux; no
    default; a wrong answer is asked again); for macOS and Linux without --arch it asks 1 both (recommended, Enter),
    2 arm64, 3 x64, after saying how to find out on that machine. Without a terminal a missing answer is exit 2.

The folder: probe.py and probe_lib/ (the framework), package.json and probe.ini (the package: its plan and the
config template, placeholders only), bundle.json (the OS and CPU sets it was built for: the probe's check says
which bundle to build when it runs elsewhere), README.txt and README-RU.txt written for this OS only, the one
launcher of this OS (START.cmd, START.command or start.sh), an empty evidence/, and bin/<os>-<cpu>/ with the
official client release archives, each checked against the SHA-256 pinned in probe/probe_lib/bins.json (the
file the probe's own check reads). Text files of a Windows bundle have CRLF line ends.
Archives come from <private>/work/downloads (any subfolder; the copy whose checksum matches the pin is used); a
missing one is downloaded from its GitHub release (3 tries, 10 s apart), verified and saved into
<private>/work/downloads/probe-bin/ with its SHA256SUMS line. Zips and binaries are never committed (dist/ is ignored).
--private defaults to <repo>/.private, and from a git worktree to the main checkout's .private.
v1.2: archives from <private>/work/downloads (the private folder's sealed/work layout).
v1.1: one OS per bundle (no --os all), --arch both|arm64|x64, OS and CPU asked when not given, per-OS READMEs,
      bundle.json (the sets the bundle holds; the probe's check names the bundle to build when they do not fit).
Exit: 0 built, 1 a check failed (checksum, download, missing file, a link in the template), 2 wrong usage.
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.request
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROBE = os.path.join(ROOT, "probe")
sys.path.insert(0, PROBE)
from probe_lib.clients import load_pins  # noqa: E402

OSES = [("win", "windows"), ("mac", "macos"), ("linux", "linux")]
ARCHES = [("x64", "amd64"), ("arm64", "arm64")]   # the name in the zip, the name of the bin set
HOW_TO_CHECK = {"mac": "Apple menu > About This Mac: 'Chip: Apple M...' = 2, 'Processor: Intel' = 3",
                "linux": "run `uname -m`: aarch64 = 2, x86_64 = 3"}
LAUNCHER = {"win": "START.cmd", "mac": "START.command", "linux": "start.sh"}
EXECUTABLE = {"probe.py", "START.command", "start.sh"}


def fail(msg):
    print("error: " + msg, file=sys.stderr)
    sys.exit(1)


def ask(question, options, read=input, interactive=None, default=None):
    """One numbered question: options [(value, label)]; Enter takes the default when there is one, else nothing;
    a wrong answer is asked again. Without a terminal: exit 2 naming the option to give instead."""
    if interactive is None:
        interactive = sys.stdin.isatty()
    if not interactive:
        print("error: %s not given and no terminal to ask: give it as an option (%s)" %
              (question, ", ".join(v for v, _ in options)), file=sys.stderr)
        sys.exit(2)
    while True:
        print(question)
        for i, (value, label) in enumerate(options, 1):
            print("  %d  %s%s" % (i, label, "   <- recommended (Enter)" if value == default else ""))
        try:
            ans = read("Number: ").strip()
        except EOFError:
            sys.exit(2)
        if ans == "" and default is not None:
            return default
        if ans.isdigit() and 1 <= int(ans) <= len(options):
            return options[int(ans) - 1][0]
        print("Please type one of the numbers 1 to %d." % len(options))


def bundle_sets(os_name, arch):
    """The bin sets of a bundle (arch: both, arm64 or x64; Windows: x64 only)."""
    if os_name == "win":
        return ["win-amd64"]
    if arch == "both":
        return ["%s-arm64" % os_name, "%s-amd64" % os_name]
    return ["%s-%s" % (os_name, dict(ARCHES)[arch])]


def bundle_name(package, os_name, arch, country):
    one = os_name != "win" and arch != "both"
    return "probe-%s-%s%s-%s" % (package, os_name, "-" + arch if one else "", country)


def choose_arch(os_name, given, read=input, interactive=None):
    """The CPU choice: Windows x64 only; macOS and Linux: given, or asked (both recommended)."""
    if os_name == "win":
        if given not in (None, "x64"):
            print("error: --arch %s does not apply: a Windows bundle holds x64 only" % given, file=sys.stderr)
            sys.exit(2)
        return "x64"
    if given:
        return given
    if interactive is None:
        interactive = sys.stdin.isatty()
    if interactive:
        print("How to find out on that machine: %s" % HOW_TO_CHECK[os_name])
    return ask("Which processor?", [("both", "both (safe, about +45-50 MB)"), ("arm64", "Apple chip / ARM (arm64)"),
                                    ("x64", "Intel / x64")], read=read, interactive=interactive, default="both")


def render_readme(os_name, lang):
    """README.txt (lang 'en') or README-RU.txt ('ru') for one OS: the shared text with its OS lines filled in."""
    with open(os.path.join(PROBE, "user", "README.txt" if lang == "en" else "README-RU.txt"), encoding="utf-8") as f:
        text = f.read()
    with open(os.path.join(PROBE, "user", "os-text.json"), encoding="utf-8") as f:
        lines = json.load(f)[os_name]
    sfx = "" if lang == "en" else "_ru"
    for key in ("unpack", "start"):
        mark = "{%s}" % key
        if text.count(mark) != 1:
            fail("%s must appear exactly once in the %s README" % (mark, lang))
        text = text.replace(mark, "\n".join(lines[key + sfx]))
    return text


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def default_private():
    p = os.path.join(ROOT, ".private")
    if os.path.isdir(p):
        return p
    try:
        common = subprocess.run(["git", "-C", ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir"],
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True).stdout.decode().strip()
        q = os.path.join(os.path.dirname(common), ".private")
        if os.path.isdir(q):
            return q
    except (OSError, subprocess.CalledProcessError):
        pass
    return p


def find_archive(downloads, name, want):
    """The first file of that name under downloads (3 levels) whose SHA-256 is the pin."""
    for dirpath, dirnames, files in os.walk(downloads):
        if dirpath[len(downloads):].count(os.sep) >= 3:
            dirnames[:] = []
        if name in files:
            p = os.path.join(dirpath, name)
            if sha256(p) == want:
                return p
    return None


def download(url, dest, want):
    tmp = dest + ".part"
    for attempt in (1, 2, 3):
        try:
            with urllib.request.urlopen(url, timeout=300) as r, open(tmp, "wb") as f:
                shutil.copyfileobj(r, f)
            got = sha256(tmp)
            if got != want:
                os.remove(tmp)
                fail("downloaded %s has SHA-256 %s, pinned %s" % (url, got, want))
            os.replace(tmp, dest)
            return
        except OSError as e:
            print("download try %d of 3 failed: %s (%s)" % (attempt, url, e), file=sys.stderr)
            if os.path.exists(tmp):
                os.remove(tmp)
            if attempt < 3:
                time.sleep(10)
    fail("download of %s failed 3 times" % url)


def crlf(text, on):
    return text.replace("\r\n", "\n").replace("\n", "\r\n") if on else text


def archive_for(downloads, pins, client, e):
    src = find_archive(downloads, e["file"], e["sha256"]) if os.path.isdir(downloads) else None
    if src:
        return src
    version = pins["xray_version" if client == "xray" else "singbox_version"]
    url = pins["urls"][client].format(version=version, file=e["file"])
    dest_dir = os.path.join(downloads, "probe-bin")
    os.makedirs(dest_dir, exist_ok=True)
    src = os.path.join(dest_dir, e["file"])
    print("downloading %s ..." % url)
    download(url, src, e["sha256"])
    with open(os.path.join(dest_dir, "SHA256SUMS"), "a", encoding="utf-8") as f:
        f.write("%s  %s\n" % (e["sha256"], e["file"]))
    return src


def main(argv=None):
    ap = argparse.ArgumentParser(description="Build a probe bundle zip for one OS from probe/.")
    ap.add_argument("package", help="package folder under probe/packages/ (e.g. phase2b2c-c)")
    ap.add_argument("--os", choices=[o for o, _ in OSES], help="win, mac or linux (asked when not given)")
    ap.add_argument("--arch", choices=["both", "arm64", "x64"], help="macOS and Linux: both, arm64 or x64 (asked when "
                    "not given); Windows: x64 only")
    ap.add_argument("--private", default=None, help="the private folder with work/downloads/ (default: .private)")
    ap.add_argument("--dist-dir", default=os.path.join(ROOT, "dist"), help="folder for the zip")
    a = ap.parse_args(argv)
    pkg_dir = os.path.join(PROBE, "packages", a.package)
    if not os.path.isdir(pkg_dir):
        fail("no package folder %s" % pkg_dir)
    os_name = a.os or ask("Which OS is the bundle for?", [(o, label) for o, label in OSES])
    arch = choose_arch(os_name, a.arch)
    with open(os.path.join(pkg_dir, "package.json"), encoding="utf-8") as f:
        plan = json.load(f)
    name = bundle_name(a.package, os_name, arch, plan.get("country", "xx"))
    ini = os.path.join(pkg_dir, "probe.ini")
    with open(ini, encoding="utf-8") as f:
        ini_text = f.read()
    if re.search(r"vless://[0-9a-fA-F]", ini_text):
        fail("%s holds a link; the template must hold placeholders only" % ini)
    downloads = os.path.join(a.private or default_private(), "work", "downloads")
    pins = load_pins()
    win = os_name == "win"
    sets = bundle_sets(os_name, arch)
    bundle = {"os": os_name, "arch": arch, "sets": sets, "package": a.package}
    entries = [("probe.py", os.path.join(PROBE, "probe.py"))]
    for fn in sorted(os.listdir(os.path.join(PROBE, "probe_lib"))):
        if fn.endswith((".py", ".json")):
            entries.append(("probe_lib/" + fn, os.path.join(PROBE, "probe_lib", fn)))
    entries += [("package.json", os.path.join(pkg_dir, "package.json")),
                ("bundle.json", (json.dumps(bundle, indent=2) + "\n").encode()),
                ("probe.ini", crlf(ini_text, win).encode("utf-8")),
                ("README.txt", crlf(render_readme(os_name, "en"), win).encode("utf-8")),
                ("README-RU.txt", crlf(render_readme(os_name, "ru"), win).encode("utf-8")),
                (LAUNCHER[os_name], os.path.join(PROBE, LAUNCHER[os_name]))]
    for set_name in sets:
        for client, e in pins["sets"][set_name].items():
            src = archive_for(downloads, pins, client, e)
            if sha256(src) != e["sha256"]:
                fail("%s does not match its pin" % src)
            print("verified: %s/%s" % (set_name, e["file"]))
            entries.append(("bin/%s/%s" % (set_name, e["file"]), src))
    os.makedirs(a.dist_dir, exist_ok=True)
    out = os.path.join(a.dist_dir, name + ".zip")
    tmp = out + ".part"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        d = zipfile.ZipInfo(name + "/evidence/")
        d.external_attr = (0o40755 << 16) | 0x10
        z.writestr(d, b"")
        for arc, src in entries:
            info = zipfile.ZipInfo(name + "/" + arc, date_time=time.localtime()[:6])
            info.compress_type = zipfile.ZIP_STORED if arc.startswith("bin/") else zipfile.ZIP_DEFLATED
            info.external_attr = ((0o100755 if arc in EXECUTABLE else 0o100644) << 16)
            if isinstance(src, bytes):
                z.writestr(info, src)
            else:
                with open(src, "rb") as s, z.open(info, "w") as dst:
                    shutil.copyfileobj(s, dst, 1 << 20)
    os.replace(tmp, out)
    print("Built: %s" % out)
    print("SHA-256: %s" % sha256(out))
    print("Xray v%s, sing-box %s (%s, SHA-256 verified)" % (pins["xray_version"], pins["singbox_version"],
                                                           ", ".join(sets)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
