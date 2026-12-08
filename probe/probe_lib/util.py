"""Small shared helpers: platform, time stamps, hashing, secret masking, atomic writes, processes."""

import datetime
import hashlib
import os
import platform
import re
import socket
import subprocess
import sys
import tempfile

WINDOWS = os.name == "nt"
MACOS = sys.platform == "darwin"
# On Windows every console program we start (curl, the clients) gets no window of its own.
NO_WINDOW = 0x08000000 if WINDOWS else 0


def os_key():
    """'win', 'mac' or 'linux' (anything else: the platform name, which has no bin set)."""
    if WINDOWS:
        return "win"
    if MACOS:
        return "mac"
    if sys.platform.startswith("linux"):
        return "linux"
    return sys.platform


def cpu_key():
    """'amd64' or 'arm64' (others: the machine name, which has no bin set)."""
    m = (platform.machine() or "").lower()
    if WINDOWS:
        # Windows on ARM runs amd64 programs (emulation); our Windows set is amd64 only.
        arch = os.environ.get("PROCESSOR_ARCHITEW6432") or os.environ.get("PROCESSOR_ARCHITECTURE") or m
        return "amd64" if arch.lower() in ("amd64", "x86_64", "arm64") else arch.lower()
    if m in ("x86_64", "amd64"):
        return "amd64"
    if m in ("arm64", "aarch64"):
        return "arm64"
    return m


def now():
    return datetime.datetime.now().astimezone()


def stamp(t=None):
    """yyyyMMdd-HHmmss: the time part of every evidence file name."""
    return (t or now()).strftime("%Y%m%d-%H%M%S")


def iso(t):
    return t.strftime("%Y-%m-%dT%H:%M:%S")


def local_utc(t):
    return "%s local / %s UTC" % (iso(t), iso(t.astimezone(datetime.timezone.utc)))


def fmt_dur(sec):
    sec = max(0, int(sec))
    return "%dh%02dm" % (sec // 3600, (sec % 3600) // 60)


def machine_id():
    """A hash of the computer name, never the name itself."""
    name = socket.gethostname() or "unknown"
    return hashlib.sha256(name.encode("utf-8", "replace")).hexdigest()[:12]


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def mask(value):
    """A secret shown as its first 4 characters (never more)."""
    value = value or ""
    if len(value) <= 8:
        return "****"
    return value[:4] + "..."


UUID_RE = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
LINK_TOKEN_RE = re.compile(r"vless://[^\s\"'<>]+", re.I)


def looks_secret(text):
    """A text that holds a link or a client ID: never shown, never written."""
    return bool(LINK_TOKEN_RE.search(text or "") or UUID_RE.search(text or ""))


def safe_echo(value, limit=20):
    """A value from a file or the keyboard, for a message: shown only when short and harmless."""
    value = "" if value is None else str(value)
    if len(value) > limit or looks_secret(value) or "@" in value or "://" in value:
        return "(value not shown)"
    return value


def secret_tokens(text):
    """The client IDs, public keys and short ids in any text: every vless:// token's ID, pbk= and sid=, and every
    UUID. Read leniently, so a link in the wrong place or a broken one is still recognised."""
    from urllib.parse import unquote
    found = set(UUID_RE.findall(text or ""))
    for tok in LINK_TOKEN_RE.findall(text or ""):
        rest = tok[len("vless://"):]
        if "@" in rest:
            found.add(unquote(rest.split("@", 1)[0]))
        for m in re.finditer(r"[?&](pbk|sid)=([^&#\s]+)", tok):
            found.add(unquote(m.group(2)))
    return [x for x in found if x]


class Secrets:
    """Every secret value known to this run; redact() replaces each one in any text that leaves the program, and
    the package folder and the home folder (they hold the user's name) by short stand-ins."""

    def __init__(self):
        self._values = set()
        self._paths = []   # (path, stand-in), longest first

    def add_path(self, path, standin):
        for p in {path, os.path.realpath(path)}:
            if p and len(p) > 1 and (p, standin) not in self._paths:
                self._paths.append((p, standin))
        self._paths.sort(key=lambda x: len(x[0]), reverse=True)

    def add(self, value):
        if value and len(value) >= 4:
            self._values.add(value)

    def values(self):
        return sorted(self._values, key=len, reverse=True)

    def redact(self, text):
        if not text:
            return text
        for p, standin in self._paths:
            text = text.replace(p, standin)
        for v in self.values():
            if len(v) < 12:
                # short values (a short id) only as a whole word, so other text stays readable
                text = re.sub(r"(?<![0-9A-Za-z])%s(?![0-9A-Za-z])" % re.escape(v), mask(v), text)
            else:
                text = text.replace(v, mask(v))
        return text

    def leaks(self, text):
        """The masked names of the secrets found in text (for the last check before packing)."""
        found = []
        for v in self.values():
            if len(v) < 12:
                if re.search(r"(?<![0-9A-Za-z])%s(?![0-9A-Za-z])" % re.escape(v), text):
                    found.append(mask(v))
            elif v in text:
                found.append(mask(v))
        return found


SECRETS = Secrets()


def write_atomic(path, text, newline="\n", mode=0o644):
    """Write a text file so that a reader never sees half of it (temp file + rename)."""
    d = os.path.dirname(os.path.abspath(path))
    os.makedirs(d, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".tmp-", suffix=".part")
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline=newline) as f:
            f.write(text)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.remove(tmp)
        except OSError:
            pass
        raise


def run(cmd, timeout, cwd=None):
    """Run a program; returns (exit code, stdout text). Never raises for the program's own failure:
    -1 when it could not start, -2 when it ran past the time limit (it is killed)."""
    try:
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, stdin=subprocess.DEVNULL,
                           timeout=timeout, cwd=cwd, creationflags=NO_WINDOW)
        return p.returncode, p.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return -2, ""
    except OSError:
        return -1, ""


def pid_alive(pid):
    """True when a process with this PID exists (without signalling it)."""
    if not pid or pid <= 0:
        return False
    if WINDOWS:
        import ctypes
        k = ctypes.windll.kernel32
        h = k.OpenProcess(0x1000, False, int(pid))   # PROCESS_QUERY_LIMITED_INFORMATION
        if not h:
            return False
        code = ctypes.c_ulong()
        ok = k.GetExitCodeProcess(h, ctypes.byref(code))
        k.CloseHandle(h)
        return bool(ok) and code.value == 259     # STILL_ACTIVE
    try:
        os.kill(int(pid), 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except OSError:
        return False
    # a zombie (ended, not yet collected) does not count as alive
    rc, out = run(["ps", "-o", "stat=", "-p", str(int(pid))], 5)
    return not (rc == 0 and out.strip().startswith("Z"))
