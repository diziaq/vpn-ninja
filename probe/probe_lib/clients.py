"""The client programs (Xray, sing-box): the bin set for this machine, checksum checks against bins.json, unpacking
into the package's own .work folder, version checks, and running one client as a local proxy on 127.0.0.1."""

import atexit
import json
import os
import shutil
import stat
import subprocess
import tarfile
import tempfile
import time
import zipfile

from . import links as linkmod
from .net import tcp_ok
from .util import NO_WINDOW, SECRETS, WINDOWS, cpu_key, os_key, run, sha256_file, write_atomic

HERE = os.path.dirname(os.path.abspath(__file__))
CLIENTS = ("xray", "sing-box")


def load_pins(path=None):
    with open(path or os.path.join(HERE, "bins.json"), encoding="utf-8") as f:
        pins = json.load(f)
    for s in pins["sets"].values():
        for c, e in s.items():
            e["file"] = e["file"].format(version=pins["xray_version" if c == "xray" else "singbox_version"])
    return pins


def auto_set():
    return "%s-%s" % (os_key(), cpu_key())


class BinProblem(Exception):
    pass


def wrong_bundle(bundle, set_name, package):
    """'' when this bundle has programs for set_name (or there is no bundle.json: a repository checkout); else
    a plain sentence naming the bundle to build instead."""
    if not bundle or set_name in bundle.get("sets", []):
        return ""
    os_name, _, cpu = set_name.partition("-")
    if os_name not in ("win", "mac", "linux") or (os_name == "win" and cpu != "amd64"):
        return ("This computer (%s) is not one the probe has programs for (Windows x64, macOS, Linux x64 or arm64)."
                % set_name)
    cmd = "python3 tools/build-probe.py %s --os %s" % (package, os_name)
    if os_name != "win":
        cmd += " --arch %s" % ("x64" if cpu == "amd64" else cpu)
    how = {"mac": " (Apple menu > About This Mac: 'Chip: Apple M...' = arm64, 'Processor: Intel' = x64)",
           "linux": " (`uname -m`: aarch64 = arm64, x86_64 = x64)"}.get(os_name, "")
    return ("This bundle is for %s %s, but this computer is %s%s. Ask the agent for the right bundle (%s)." %
            (bundle.get("os"), bundle.get("arch"), set_name, how, cmd))


def prepare(root, set_name, pins=None):
    """Checks the archives of set_name in root/bin/<set>/ against the pins and unpacks each into
    root/.work/bin/<set>/<client>/ (once; again when the unpacked program is missing or changed).
    Returns {client: path of the program}; raises BinProblem with a plain sentence and its fix."""
    pins = pins or load_pins()
    if set_name not in pins["sets"]:
        raise BinProblem("this machine (%s) has no client programs in this package (sets: %s). "
                         "Ask for the package built for it." % (set_name, ", ".join(pins["sets"])))
    src = os.path.join(root, "bin", set_name)
    out = {}
    for client, e in pins["sets"][set_name].items():
        arch = os.path.join(src, e["file"])
        if not os.path.isfile(arch):
            raise BinProblem("bin/%s/%s is missing%s. Unpack the package again; if it disappears again, the "
                             "antivirus removes it: tell the agent." %
                             (set_name, e["file"], " (antivirus?)" if WINDOWS else ""))
        if sha256_file(arch) != e["sha256"]:
            raise BinProblem("bin/%s/%s is damaged (checksum differs). Unpack the package again." % (set_name, e["file"]))
        dest = os.path.join(root, ".work", "bin", set_name, client)
        exe = os.path.join(dest, e["exe"])
        stampf = os.path.join(dest, "unpacked.txt")
        want = e["sha256"]
        fresh = False
        try:
            with open(stampf, encoding="utf-8") as f:
                a, x = f.read().split()
            fresh = a == want and os.path.isfile(exe) and sha256_file(exe) == x
        except (OSError, ValueError):
            fresh = False
        if not fresh:
            shutil.rmtree(dest, ignore_errors=True)
            os.makedirs(dest, exist_ok=True)
            _unpack(arch, dest, e["exe"])
            if not os.path.isfile(exe):
                raise BinProblem("%s could not be unpacked from bin/%s/%s%s." %
                                 (e["exe"], set_name, e["file"],
                                  " (the antivirus may have removed it right away: tell the agent)" if WINDOWS else ""))
            if not WINDOWS:
                os.chmod(exe, os.stat(exe).st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
            write_atomic(stampf, "%s %s\n" % (want, sha256_file(exe)))
        out[client] = exe
    return out


def _unpack(archive, dest, exe):
    """Only the program and the libraries next to it, flattened into dest (no paths from the archive are used)."""
    def wanted(name):
        base = os.path.basename(name)
        return base == exe or base.lower().endswith(".dll")
    if archive.endswith(".zip"):
        with zipfile.ZipFile(archive) as z:
            for info in z.infolist():
                if not info.is_dir() and wanted(info.filename):
                    with z.open(info) as s, open(os.path.join(dest, os.path.basename(info.filename)), "wb") as d:
                        shutil.copyfileobj(s, d)
    else:
        with tarfile.open(archive, "r:gz") as t:
            for m in t.getmembers():
                if m.isfile() and wanted(m.name):
                    s = t.extractfile(m)
                    with s, open(os.path.join(dest, os.path.basename(m.name)), "wb") as d:
                        shutil.copyfileobj(s, d)


def version(exe, timeout):
    """First line of '<exe> version', or '' when it does not start or answer in time (antivirus scan, policy)."""
    rc, out = run([exe, "version"], timeout)
    if rc != 0:
        return ""
    return (out.strip().splitlines() or [""])[0].strip()


_LIVE = []   # every client started by this process and not stopped yet


def stop_all():
    """Stops every client this process started (the menu's exit, Ctrl+C, an error)."""
    for c in list(_LIVE):
        c.stop()


atexit.register(stop_all)

_JOB = []


def _to_job(proc):
    """Windows: put the client into a job object that kills it when this process ends (a closed window, a crash),
    since the client runs without a console of its own and would not see Ctrl+C or the window closing.
    Never fatal: without the job, stop_all() still stops the clients on every orderly end."""
    if not WINDOWS:
        return
    try:
        import ctypes
        from ctypes import wintypes
        k = ctypes.windll.kernel32
        if not _JOB:
            class IO(ctypes.Structure):
                _fields_ = [(n, ctypes.c_ulonglong) for n in ("r", "w", "o", "rb", "wb", "ob")]

            class BASIC(ctypes.Structure):
                _fields_ = [("PerProcessUserTimeLimit", ctypes.c_longlong), ("PerJobUserTimeLimit", ctypes.c_longlong),
                            ("LimitFlags", wintypes.DWORD), ("MinimumWorkingSetSize", ctypes.c_size_t),
                            ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", wintypes.DWORD),
                            ("Affinity", ctypes.c_size_t), ("PriorityClass", wintypes.DWORD),
                            ("SchedulingClass", wintypes.DWORD)]

            class EXT(ctypes.Structure):
                _fields_ = [("BasicLimitInformation", BASIC), ("IoInfo", IO), ("ProcessMemoryLimit", ctypes.c_size_t),
                            ("JobMemoryLimit", ctypes.c_size_t), ("PeakProcessMemoryUsed", ctypes.c_size_t),
                            ("PeakJobMemoryUsed", ctypes.c_size_t)]
            k.CreateJobObjectW.restype = wintypes.HANDLE
            job = k.CreateJobObjectW(None, None)
            if not job:
                return
            info = EXT()
            info.BasicLimitInformation.LimitFlags = 0x2000          # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            if not k.SetInformationJobObject(wintypes.HANDLE(job), 9, ctypes.byref(info), ctypes.sizeof(info)):
                return                                              # 9: JobObjectExtendedLimitInformation
            _JOB.append(job)
        k.AssignProcessToJobObject(wintypes.HANDLE(_JOB[0]), wintypes.HANDLE(int(proc._handle)))
    except Exception:
        pass


class Client:
    """One running client: kind ('xray'|'sing-box'), proc, port, up, log path."""

    def __init__(self, kind, exe, link, fp, port, logdir, tag, wait_sec=10):
        self.kind, self.port, self.link = kind, port, link
        self.log = os.path.join(logdir, "%s-%s.log" % (kind, tag))
        os.makedirs(logdir, exist_ok=True)
        cfgdir = tempfile.mkdtemp(prefix="probe-")   # private (0700): the config holds the client ID
        cfg = os.path.join(cfgdir, "client.json")
        text = linkmod.xray_config(link, fp, port) if kind == "xray" else linkmod.singbox_config(link, fp, port)
        fd = os.open(cfg, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        self.up = False
        self.proc = None
        try:
            with open(self.log, "ab") as lf:
                self.proc = subprocess.Popen([exe, "run", "-c", cfg], stdout=lf, stderr=lf,
                                             stdin=subprocess.DEVNULL, creationflags=NO_WINDOW)
            _LIVE.append(self)
            _to_job(self.proc)
            until = time.monotonic() + max(1, wait_sec)
            while time.monotonic() < until:
                if tcp_ok("127.0.0.1", port, 0.3):
                    self.up = True
                    break
                if self.proc.poll() is not None:
                    break
                time.sleep(0.3)
        except OSError:
            self.up = False
        except BaseException:
            # Ctrl+C (or any error) while it starts: the program never outlives this
            self.stop()
            raise
        finally:
            # the config is deleted as soon as the client listens (or the wait ends)
            shutil.rmtree(cfgdir, ignore_errors=True)

    @property
    def pid(self):
        return self.proc.pid if self.proc else 0

    def alive(self):
        return self.proc is not None and self.proc.poll() is None

    def stop(self):
        if self.proc and self.proc.poll() is None:
            try:
                self.proc.kill()
                self.proc.wait(10)
            except (OSError, subprocess.TimeoutExpired):
                pass
        if self in _LIVE:
            _LIVE.remove(self)

    def tail(self, n=5):
        """The last log lines, secrets masked."""
        try:
            with open(self.log, encoding="utf-8", errors="replace") as f:
                lines = [x.rstrip() for x in f.readlines() if x.strip()]
        except OSError:
            return []
        return [SECRETS.redact(x) for x in lines[-n:]]
