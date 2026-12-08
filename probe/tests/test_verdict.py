import unittest

import helpers  # noqa: F401  (sets the import path)
from probe_lib import verdict


class DownloadTest(unittest.TestCase):
    def test_boundaries(self):
        self.assertEqual(verdict.download_class(0, 19000000, 20000000), "OK")      # 95 % (the Windows kit's 19 MB)
        self.assertEqual(verdict.download_class(0, 18999999, 20000000), "SLOW")
        self.assertEqual(verdict.download_class(28, 20000000, 20000000), "SLOW")   # curl failed: not complete
        self.assertEqual(verdict.download_class(28, 999999, 20000000), "FREEZE")
        self.assertEqual(verdict.download_class(28, 16384, 20000000), "FREEZE")
        self.assertEqual(verdict.download_class(7, 0, 20000000), "FAIL")


class VariantTest(unittest.TestCase):
    def test_80_percent_of_blocked_sites_pass(self):
        self.assertEqual(verdict.variant(True, 6, 6, "OK", 8, 10), "PASS")
        self.assertEqual(verdict.variant(True, 5, 6, "OK", 4, 5), "PASS")

    def test_75_percent_of_blocked_sites_fail(self):
        self.assertEqual(verdict.variant(True, 6, 6, "OK", 3, 4), "PARTIAL")
        self.assertEqual(verdict.variant(True, 6, 6, "OK", 7, 10), "PARTIAL")

    def test_series_needs_count_minus_one(self):
        self.assertEqual(verdict.variant(True, 5, 6, "OK", 10, 10), "PASS")
        self.assertEqual(verdict.variant(True, 4, 6, "OK", 10, 10), "PARTIAL")

    def test_exit_address_must_be_the_server(self):
        self.assertEqual(verdict.variant(False, 6, 6, "OK", 10, 10), "FAIL")

    def test_incomplete_download_is_not_pass(self):
        self.assertEqual(verdict.variant(True, 6, 6, "SLOW", 10, 10), "PARTIAL")

    def test_no_blocked_sites_listed_is_not_pass(self):
        self.assertEqual(verdict.variant(True, 6, 6, "OK", 0, 0), "PARTIAL")

    def test_field_run_2026_12_08_pattern(self):
        """Exit OK, download OK, then every later request timed out: series 0/6, A 0/10. The variant FAILS; the
        link still works because another variant (firefox) passes."""
        bad = verdict.variant(True, 0, 6, "OK", 0, 10)
        good = verdict.variant(True, 6, 6, "OK", 10, 10)
        self.assertEqual(bad, "FAIL")
        self.assertTrue(verdict.link_works([bad, good, bad]))
        self.assertFalse(verdict.link_works([bad, "PARTIAL"]))
        rows = [{"client": "xray", "transport": "vision", "verdict": "PASS"},
                {"client": "xray", "transport": "vision", "verdict": bad},
                {"client": "sing-box", "transport": "vision", "verdict": bad},
                {"client": "sing-box", "transport": "vision", "verdict": "PASS"}]
        rx, rs, st = verdict.tunnel_results(rows, True)
        self.assertTrue(rx.startswith("PASS (1 of 2 Xray variants pass, 1 of them Vision)"))
        self.assertTrue(rs.startswith("PASS (1 of 2"))
        self.assertEqual(st, "PASS")


class TunnelTest(unittest.TestCase):
    def r(self, client, transport, v):
        return {"client": client, "transport": transport, "verdict": v}

    def test_xhttp_only_pass_is_partial(self):
        rx, rs, st = verdict.tunnel_results([self.r("xray", "xhttp", "PASS"), self.r("xray", "vision", "FAIL"),
                                             self.r("sing-box", "vision", "FAIL")], True)
        self.assertTrue(rx.startswith("PARTIAL"))
        self.assertTrue(rs.startswith("FAIL"))
        self.assertEqual(st, "PARTIAL")

    def test_all_fail(self):
        rx, rs, st = verdict.tunnel_results([self.r("xray", "vision", "FAIL"), self.r("sing-box", "vision", "FAIL")], True)
        self.assertEqual(st, "FAIL")

    def test_not_completed_is_incomplete(self):
        rx, rs, st = verdict.tunnel_results([self.r("xray", "vision", "FAIL")], False)
        self.assertTrue(rx.startswith("INCOMPLETE"))
        self.assertTrue(rs.startswith("INCOMPLETE"))
        self.assertEqual(st, "INCOMPLETE")

    def test_xray_pass_singbox_missing_is_partial(self):
        rx, rs, st = verdict.tunnel_results([self.r("xray", "vision", "PASS")], True)
        self.assertTrue(rs.startswith("INCOMPLETE (0 of 0"))
        self.assertEqual(st, "PARTIAL")


class SmokeTest(unittest.TestCase):
    def test_go_partial_stop(self):
        self.assertEqual(verdict.smoke([("a/xray", True), ("a/sing-box", True)])[0], "GO")
        w, line, st = verdict.smoke([("a/xray", True), ("b/xray", False)])
        self.assertEqual((w, st), ("PARTIAL", "PARTIAL"))
        self.assertEqual(line, "SMOKE: PARTIAL - b/xray failed; run the full test, it tells why.")
        self.assertEqual(verdict.smoke([("a/xray", False)])[2], "FAIL")
        self.assertEqual(verdict.smoke([])[0], "STOP")


class MonitorTest(unittest.TestCase):
    H = 3600

    def test_pass_at_97_percent(self):
        n = 71   # 71 x 150 s: just under 3 h
        self.assertEqual(verdict.monitor_link(n, 71, 0, 150, self.H, 3 * self.H, self.H), "NOT YET (needs 3 h including 1 h of evening)")
        n = 72   # 72 x 150 s = 3 h
        self.assertEqual(verdict.monitor_link(n, 70, 0, 150, self.H, 3 * self.H, self.H), "PASS")    # 97.2 %
        self.assertEqual(verdict.monitor_link(n, 69, 0, 150, self.H, 3 * self.H, self.H), "FAIL")    # 95.8 %

    def test_needs_the_evening(self):
        self.assertTrue(verdict.monitor_link(200, 200, 0, 150, self.H - 1, 3 * self.H, self.H).startswith("NOT YET"))

    def test_hour_long_outage_fails(self):
        self.assertEqual(verdict.monitor_link(200, 199, 24, 150, self.H, 3 * self.H, self.H), "FAIL")
        self.assertEqual(verdict.monitor_link(200, 199, 23, 150, self.H, 3 * self.H, self.H), "PASS")

    def test_failing_early(self):
        self.assertTrue(verdict.monitor_link(8, 3, 0, 150, 0, 3 * self.H, self.H).startswith("FAILING"))
        self.assertTrue(verdict.monitor_link(8, 4, 0, 150, 0, 3 * self.H, self.H).startswith("NOT YET"))

    def test_overall(self):
        self.assertTrue(verdict.monitor_overall(["PASS", "PASS"]).startswith("PASS"))
        self.assertTrue(verdict.monitor_overall(["PASS", "FAIL"]).startswith("PARTIAL"))
        self.assertTrue(verdict.monitor_overall(["FAIL", "NOT YET"]).startswith("FAIL"))
        self.assertTrue(verdict.monitor_overall(["NOT YET"]).startswith("INCOMPLETE"))
        self.assertTrue(verdict.monitor_overall([]).startswith("INCOMPLETE"))
        self.assertEqual(verdict.overall(["PASS", "PASS", "NOT"]), "PARTIAL")


if __name__ == "__main__":
    unittest.main()
