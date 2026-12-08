import os
import re
import tempfile
import unittest

import helpers
from probe_lib import config, links


def problems(text):
    cfg, p = config.parse_text(text, helpers.package())
    return cfg, p


class TemplateTest(unittest.TestCase):
    def test_shipped_template_lists_only_the_placeholders_as_problems(self):
        cfg, p = problems(helpers.template())
        self.assertIsNone(cfg)
        self.assertEqual([x.key for x in p], ["[server] label", "[server] link_vision", "[server] link_xhttp"])
        self.assertTrue(all(x.what == "not filled yet" for x in p))
        self.assertTrue(all(x.line > 0 for x in p))

    def test_template_link_keys_agree_with_the_package_plan(self):
        keys = set(re.findall(r"(?m)^(link_\w+) =", helpers.template()))
        self.assertEqual(keys, {d["key"] for d in helpers.package()["links"]})

    def test_template_has_a_comment_with_example_and_pattern_above_each_link(self):
        t = helpers.template().splitlines()
        for i, line in enumerate(t):
            if line.startswith("link_"):
                above = "\n".join(t[max(0, i - 3):i])
                self.assertIn("Example:", above)
                self.assertIn("Pattern:", above)

    def test_every_template_key_is_in_the_schema(self):
        cfg, p = problems(helpers.filled(helpers.Keys()))
        self.assertEqual(p, [])


class FilledTest(unittest.TestCase):
    def setUp(self):
        self.k = helpers.Keys()

    def test_filled_config_loads_with_percent_and_hash_inside_links(self):
        cfg, p = problems(helpers.filled(self.k))
        self.assertEqual(p, [])
        v, x = cfg.links["link_vision"], cfg.links["link_xhttp"]
        self.assertEqual((v.uuid, v.pbk, v.sid, v.port, v.flow), (self.k.uuid, self.k.pbk, self.k.sid, 443, "xtls-rprx-vision"))
        self.assertEqual(x.path, "/t123%x")
        self.assertEqual(x.name, "C-xhttp test")
        self.assertEqual(cfg.tests["full_bytes"], 20000000)
        self.assertEqual(cfg.tests["fingerprints_xray_xhttp"], ["chrome", "firefox"])
        self.assertEqual(cfg.sites["blocked"][0], "https://www.instagram.com/")
        self.assertEqual(len(cfg.sites["blocked"]), 10)

    def _one(self, text):
        cfg, p = problems(text)
        self.assertIsNone(cfg)
        self.assertEqual(len(p), 1, [str(x) for x in p])
        return p[0]

    def test_unknown_section_is_named_with_its_line(self):
        t = helpers.filled(self.k) + "\n[extra]\nx = 1\n"
        p = self._one(t)
        self.assertEqual((p.key, p.what), ("[extra]", "unknown section"))
        self.assertEqual(p.line, len(t.splitlines()) - 1)

    def test_unknown_key_is_named(self):
        t = helpers.filled(self.k).replace("series_count = 6", "series_count = 6\nseries_cuont = 7")
        p = self._one(t)
        self.assertEqual((p.key, p.what), ("[tests] series_cuont", "unknown key"))
        self.assertIn("series_count", p.fix)

    def test_duplicate_key(self):
        t = helpers.filled(self.k).replace("series_count = 6", "series_count = 6\nseries_count = 7")
        p = self._one(t)
        self.assertEqual(p.what, "the key is written twice")
        self.assertGreater(p.line, 0)

    def test_text_before_first_section(self):
        p = self._one("hello\n" + helpers.filled(self.k))
        self.assertEqual(p.line, 1)

    def test_missing_required_key(self):
        t = re.sub(r"(?m)^label = .*\n", "", helpers.filled(self.k))
        p = self._one(t)
        self.assertEqual((p.key, p.what), ("[server] label", "missing"))

    def test_missing_optional_key_takes_its_default(self):
        t = re.sub(r"(?m)^series_gap_seconds = .*\n", "", helpers.filled(self.k))
        cfg, p = problems(t)
        self.assertEqual(p, [])
        self.assertEqual(cfg.tests["series_gap_seconds"], 10)

    def test_bad_values(self):
        cases = {"series_count": ("seven", "not a whole number"), "monitor_interval_seconds": ("2", "outside"),
                 "full_bytes": ("20 MB", "not a size"), "exit_ip_url": ("api.ipify.org", "not a web address"),
                 "download_url": ("https://speed.cloudflare.com/__down", "{bytes}"),
                 "fingerprints_singbox": ("chrome opera", "unknown fingerprint opera"),
                 "exit_check": ("maybe", "not one of"), "keep_awake": ("true", "yes or no"),
                 "smoke_fingerprint": ("chrome firefox", "exactly one")}
        for key, (val, msg) in cases.items():
            p = self._one(helpers.filled(self.k, **{key: val}))
            self.assertIn(key, p.key)
            self.assertIn(msg, p.what)
            self.assertGreater(p.line, 0)

    def test_placeholder_left_in_a_tests_key(self):
        p = self._one(helpers.filled(self.k, series_url="<FILL: a blocked site>"))
        self.assertEqual(p.what, "not filled yet")

    def test_evening_must_start_before_it_ends(self):
        p = self._one(helpers.filled(self.k, monitor_evening_from="23", monitor_evening_to="19"))
        self.assertIn("evening", p.what)

    def test_wrong_link_kind_in_a_link_key(self):
        t = helpers.filled(self.k)
        t = re.sub(r"(?m)^link_xhttp = .*$", lambda m: "link_xhttp = " + helpers.vision_link(self.k), t)
        p = self._one(t)
        self.assertEqual(p.key, "[server] link_xhttp")
        self.assertIn("this is a vision link", p.what)

    def test_link_errors(self):
        good = helpers.vision_link(self.k)
        cases = [(good.replace("security=reality", "security=tls"), "security=tls"),
                 (good.replace(self.k.uuid, "not-a-uuid"), "not a UUID"),
                 (good.replace("&pbk=" + self.k.pbk, ""), "pbk="),
                 (good.replace("flow=xtls-rprx-vision&", ""), "flow=xtls-rprx-vision"),
                 (good.replace(":443?", ":99999?"), "port"),
                 (good.replace("sid=" + self.k.sid, "sid=xyz"), "sid="),
                 ("http://example.com/", "vless://")]
        for bad, msg in cases:
            t = re.sub(r"(?m)^link_vision = .*$", lambda m: "link_vision = " + bad, helpers.filled(self.k))
            p = self._one(t)
            self.assertIn(msg, p.what, bad)
            self.assertNotIn(self.k.uuid, str(p))
            self.assertNotIn(self.k.pbk, str(p))

    def test_a_link_split_over_two_lines_is_not_silently_joined(self):
        good = helpers.vision_link(self.k)
        t = re.sub(r"(?m)^link_vision = .*$", lambda m: "link_vision = " + good[:40] + "\n    " + good[40:],
                   helpers.filled(self.k))
        p = self._one(t)
        self.assertEqual(p.key, "[server] link_vision")


class SetValueTest(unittest.TestCase):
    def test_set_value_keeps_comments_and_line_endings(self):
        k = helpers.Keys()
        for nl in ("\n", "\r\n"):
            with tempfile.TemporaryDirectory() as d:
                path = os.path.join(d, "probe.ini")
                with open(path, "w", encoding="utf-8", newline="") as f:
                    f.write(helpers.template().replace("\n", nl))
                config.set_value(path, "server", "link_vision", helpers.vision_link(k))
                with open(path, encoding="utf-8", newline="") as f:
                    text = f.read()
                self.assertEqual(text.count("#"), helpers.template().count("#") + 1)   # +1: the link's own #
                self.assertEqual(text.count("\r\n") > 0, nl == "\r\n")
                cfg, p = config.parse_text(text, helpers.package())
                self.assertEqual([x.key for x in p], ["[server] label", "[server] link_xhttp"])


class LinkTest(unittest.TestCase):
    def test_describe_masks_secrets(self):
        k = helpers.Keys()
        link, p = links.parse(helpers.vision_link(k))
        d = link.describe()
        for s in (k.uuid, k.pbk, k.sid):
            self.assertNotIn(s, d)

    def test_configs_hold_the_link_values(self):
        k = helpers.Keys()
        link, _ = links.parse(helpers.xhttp_link(k))
        x = links.xray_config(link, "safari", 10999)
        self.assertIn('"path": "/t123%x"', x)
        self.assertIn('"fingerprint": "safari"', x)
        self.assertIn('"listen": "127.0.0.1"', x)
        v, _ = links.parse(helpers.vision_link(k))
        s = links.singbox_config(v, "firefox", 10998)
        self.assertIn('"listen_port": 10998', s)
        self.assertIn('"flow": "xtls-rprx-vision"', s)


if __name__ == "__main__":
    unittest.main()
