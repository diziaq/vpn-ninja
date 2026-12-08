"""Stage 5: one zip of evidence/ to send back. The summary is rewritten first; every file is checked for the
secrets of probe.ini (none may be inside: the zip is refused otherwise); EVIDENCE-pack-<time>.txt lists what went in."""

import os
import zipfile

from . import summary
from .evidence import Evidence
from .util import SECRETS, looks_secret, sha256_file


def run(ctx, say):
    summary.write(ctx)
    ev = Evidence(ctx.evdir, "pack", ctx.evname("pack"), ctx.name, echo=None)
    names = sorted(f for f in os.listdir(ctx.evdir)
                   if f.endswith(".txt") and (f.startswith("EVIDENCE-") or f.startswith("SUMMARY-")))
    leaks = []
    for f in names:
        with open(os.path.join(ctx.evdir, f), encoding="utf-8", errors="replace") as fh:
            text = fh.read()
        found = SECRETS.leaks(text)
        if looks_secret(text):   # independent of what is known: a link or a client ID is never packed
            found.append("a VPN link or a client ID")
        if found:
            leaks.append("%s (%s)" % (f, ", ".join(found)))
    if leaks:
        say("NOT PACKED: these files hold a secret: %s. Tell the agent; do not send them." % "; ".join(leaks))
        return None
    ev.params = "files=%d" % len(names)
    for f in names:
        ev.say("%s  sha256 %s" % (f, sha256_file(os.path.join(ctx.evdir, f))))
    ev.status = "PASS (%d files packed)" % len(names)
    ev.say("Result pack: %s" % ev.status)
    ev.save()
    zpath = os.path.join(ctx.root, "probe-evidence-%s-%s-%s.zip" % (ctx.name, ev.machine, ev.stamp))
    tmp = zpath + ".part"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for f in names + [os.path.basename(ev.path)]:
            z.write(os.path.join(ctx.evdir, f), "evidence/" + f)
    os.replace(tmp, zpath)
    say("Packed %d files into:" % (len(names) + 1))
    say("   %s" % zpath)
    say("Send this one file back (it holds no keys). Afterwards delete the links from probe.ini.")
    return zpath
