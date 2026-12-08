"""Where everything is: the package folder, its plan, probe.ini, evidence/, the private .work/ folder."""

import json
import os

from . import config as configmod
from .util import SECRETS, secret_tokens


class Ctx:
    def __init__(self, root, ini=None, echo=print):
        self.root = os.path.abspath(root)
        self.ini = os.path.abspath(ini) if ini else os.path.join(self.root, "probe.ini")
        self.evdir = os.path.join(self.root, "evidence")
        self.work = os.path.join(self.root, ".work")
        with open(os.path.join(self.root, "package.json"), encoding="utf-8") as f:
            self.package = json.load(f)
        self.name = self.package["package"]
        # bundle.json: the OS and CPU sets the bundle was built for (absent in a repository checkout: any set)
        try:
            with open(os.path.join(self.root, "bundle.json"), encoding="utf-8") as f:
                self.bundle = json.load(f)
        except (OSError, ValueError):
            self.bundle = None
        self.cfg = None
        self.problems = []
        self.exes = {}        # client -> program path (after the check)
        self.versions = {}    # client -> version line, '' when it does not start
        self.bin_set = ""
        self.echo = echo
        os.makedirs(self.evdir, exist_ok=True)
        os.makedirs(self.work, exist_ok=True)
        # evidence never names the folder or the home folder (both hold the user's name)
        SECRETS.add_path(self.root, "<package>")
        SECRETS.add_path(os.path.expanduser("~"), "~")

    def evname(self, stage):
        return self.package.get("evidence", {}).get(stage, stage)

    def load_config(self):
        # every secret in the file is known before anything is validated or written (a link in a wrong key too)
        try:
            with open(self.ini, encoding="utf-8-sig", errors="replace") as f:
                for s in secret_tokens(f.read()):
                    SECRETS.add(s)
        except OSError:
            pass
        self.cfg, self.problems = configmod.load(self.ini, self.package)
        if self.cfg:
            for link in self.cfg.links.values():
                for s in link.secrets:
                    SECRETS.add(s)
        return self.cfg

    def rel(self, path):
        """A path as written into evidence: relative to the package folder."""
        p = os.path.abspath(path)
        return os.path.relpath(p, self.root) if p.startswith(self.root + os.sep) else "<outside the package>/" + os.path.basename(p)

    def rundir(self, ev):
        """Raw files of one run (client logs): .work/runs/<name>-<stamp>/ (kept on the machine, not packed)."""
        d = os.path.join(self.work, "runs", "%s-%s" % (ev.name, ev.stamp))
        os.makedirs(d, exist_ok=True)
        return d

    def sites(self):
        """[(group, url)] in the order X control, A blocked, C foreign, B local (the Windows kit's groups)."""
        s = self.cfg.sites
        return ([("X", u) for u in s["control"]] + [("A", u) for u in s["blocked"]] +
                [("C", u) for u in s["foreign"]] + [("B", u) for u in s["local"]])

    def link_list(self):
        return [(k, self.cfg.links[k]) for k in self.cfg.link_keys if k in self.cfg.links]

    def exit_matches(self, ip, link):
        from .net import resolve
        return bool(ip) and ip in resolve(link.host)
