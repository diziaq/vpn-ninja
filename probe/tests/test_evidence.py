import os
import shutil
import tempfile
import unittest

import helpers
from probe_lib import evidence, links, util


class MaskingTest(unittest.TestCase):
    def setUp(self):
        self.k = helpers.Keys()
        util.SECRETS._values.clear()
        for s in (self.k.uuid, self.k.pbk, self.k.sid):
            util.SECRETS.add(s)
        self.d = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.d)
        util.SECRETS._values.clear()

    def test_no_uuid_pbk_or_sid_anywhere_in_an_evidence_file(self):
        ev = evidence.Evidence(self.d, "full", "phase2b-tunnel", "pkg", echo=None)
        link, _ = links.parse(helpers.vision_link(self.k))
        ev.say("link: " + helpers.vision_link(self.k))
        ev.say(link.describe())
        ev.row("variant", "start", "FAIL", "xray said: user %s pbk %s sid %s" % (self.k.uuid, self.k.pbk, self.k.sid))
        try:
            raise RuntimeError("boom with " + self.k.uuid)
        except RuntimeError as e:
            ev.error(e, "test")
        ev.params = "sid=" + self.k.sid
        ev.status = "PASS"
        ev.save()
        with open(ev.path, encoding="utf-8") as f:
            text = f.read()
        for s in (self.k.uuid, self.k.pbk, self.k.sid):
            self.assertNotIn(s, text)
        self.assertIn(self.k.uuid[:4] + "...", text)
        self.assertEqual(util.SECRETS.leaks(text), [])

    def test_header_fields(self):
        ev = evidence.Evidence(self.d, "smoke", "smoke", "phase2b2c-c", echo=None)
        ev.status = "PASS"
        ev.params = "x=1"
        ev.say("Result smoke: GO (2 of 2)")
        ev.save()
        self.assertTrue(os.path.basename(ev.path).startswith("EVIDENCE-smoke-"))
        info = evidence.parse_file(ev.path)
        self.assertEqual(info["status"], "PASS")
        self.assertEqual(info["results"]["smoke"], "GO (2 of 2)")
        text = "\n".join(info["lines"])
        for field in ("Script:     probe.py smoke v1.0", "Run ID:     smoke-", "Machine:    ", "Started:    ",
                      "Finished:   ", "Parameters: x=1", "==== END ===="):
            self.assertIn(field, text)

    def test_default_status_is_incomplete(self):
        ev = evidence.Evidence(self.d, "smoke", "smoke", "p", echo=None)
        ev.save()
        self.assertTrue(evidence.parse_file(ev.path)["status"].startswith("INCOMPLETE"))

    def test_a_short_id_is_masked_only_as_a_whole_word(self):
        util.SECRETS.add("ab12")
        self.assertEqual(util.SECRETS.redact("sid ab12, hash 9ab123"), "sid ****, hash 9ab123")
        self.assertEqual(util.SECRETS.leaks("hash 9ab123"), [])
        self.assertEqual(util.SECRETS.leaks("sid=ab12&x"), ["****"])

    def test_list_files_newest_first(self):
        for st in ("20261201-100000", "20261202-100000"):
            with open(os.path.join(self.d, "EVIDENCE-smoke-%s.txt" % st), "w") as f:
                f.write("Status:     PASS\n")
        with open(os.path.join(self.d, "EVIDENCE-smoke-extra-20261203-100000.txt"), "w") as f:
            f.write("Status: X\n")
        f = evidence.list_files(self.d, "smoke")
        self.assertEqual([x["stamp"] for x in f], ["20261202-100000", "20261201-100000"])


if __name__ == "__main__":
    unittest.main()
