"""TA-70: tools/web_smoke.py. Positive and negative fixtures; the browser cases skip when no Chrome is installed."""
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import web_smoke  # noqa: E402

CHROME = web_smoke.find_chrome(None)


def page(body: str) -> str:
    return f"<!DOCTYPE html><html><head><title>t</title></head><body><script>{body}</script></body></html>"


GOOD = page("""
var r = indexedDB.open('/userfs');
r.onerror = function () { console.log('Godot Engine v4.7.2.stable.official - fixture; idb blocked'); console.log('[INFO] app: screen main_menu'); };
""")
BAD_UNCAUGHT = page("console.log('Godot Engine v4.7.2 fixture'); setTimeout(function () { throw new Error('boom'); }, 200);")
BAD_NO_BOOT = page("console.log('nothing useful');")
BAD_IDB_UNBLOCKED_USE = page("""
try { localStorage.setItem('a', 'b'); console.log('Godot Engine v4.7.2 storage worked'); } catch (e) { throw e; }
""")


BAD_SESSION = page("try { sessionStorage.setItem('a', 'b'); console.log('Godot Engine v4.7.2 session worked'); } catch (e) { throw e; }")
BAD_CACHES = page("console.log('Godot Engine v4.7.2 caches'); var c = window.caches; console.log('caches reachable');")


class InjectTests(unittest.TestCase):
    def test_probe_goes_first_in_head_and_is_idempotent(self):
        out = web_smoke.inject_probe("<html><head><title>x</title></head></html>")
        self.assertTrue(out.index(web_smoke.INJECT_MARK) < out.index("<title>"))
        self.assertEqual(out, web_smoke.inject_probe(out))

    def test_no_head_prepends(self):
        self.assertTrue(web_smoke.inject_probe("<p>x</p>").startswith(web_smoke.INJECT_MARK))


class VerdictTests(unittest.TestCase):
    def test_boot_and_marker(self):
        v = web_smoke.Verdict("main_menu")
        v.add({"kind": "console.log", "text": "Godot Engine v4.7.2"})
        self.assertTrue(v.engine_booted())
        self.assertFalse(v.menu_ready())
        v.add({"kind": "console.log", "text": "[INFO] app: screen main_menu"})
        self.assertTrue(v.menu_ready())
        self.assertEqual(v.uncaught(), [])

    def test_uncaught_recorded(self):
        v = web_smoke.Verdict()
        v.add({"kind": "uncaught", "text": "x"})
        self.assertEqual(v.uncaught(), ["x"])

    def test_console_error_is_not_uncaught(self):
        v = web_smoke.Verdict()
        v.add({"kind": "console.error", "text": "handled engine error"})
        self.assertEqual(v.uncaught(), [])


@unittest.skipUnless(CHROME, "no Chrome/Chromium installed")
class BrowserTests(unittest.TestCase):
    def run_page(self, html: str, marker: str = "", timeout: float = 20.0) -> int:
        with tempfile.TemporaryDirectory() as d:
            Path(d, "index.html").write_text(html, encoding="utf-8")
            return web_smoke.main([d, "--timeout", str(timeout), "--settle", "1", "--ready-marker", marker])

    def test_good_page_passes_with_marker(self):
        self.assertEqual(self.run_page(GOOD, "screen main_menu"), 0)

    def test_uncaught_fails(self):
        self.assertEqual(self.run_page(BAD_UNCAUGHT), 1)

    def test_no_boot_fails(self):
        self.assertEqual(self.run_page(BAD_NO_BOOT, timeout=4), 1)

    def test_missing_marker_fails(self):
        self.assertEqual(self.run_page(GOOD, "never printed", timeout=4), 1)

    def test_storage_is_really_blocked(self):
        self.assertEqual(self.run_page(BAD_IDB_UNBLOCKED_USE), 1)


    def test_session_storage_blocked(self):
        self.assertEqual(self.run_page(BAD_SESSION), 1)

    def test_caches_blocked(self):
        self.assertEqual(self.run_page(BAD_CACHES), 1)


class PostGuardTests(unittest.TestCase):
    def test_missing_content_length_is_400(self):
        import http.client
        import threading
        with tempfile.TemporaryDirectory() as d:
            srv = web_smoke.http.server.ThreadingHTTPServer(("127.0.0.1", 0), web_smoke.make_handler(Path(d), web_smoke.Verdict()))
            threading.Thread(target=srv.serve_forever, daemon=True).start()
            try:
                c = http.client.HTTPConnection("127.0.0.1", srv.server_address[1], timeout=5)
                c.putrequest("POST", web_smoke.PROBE_PATH)
                c.putheader("Content-Length", "abc")
                c.endheaders()
                self.assertEqual(c.getresponse().status, 400)
            finally:
                srv.shutdown()


class CliTests(unittest.TestCase):
    def test_missing_index_is_usage_error(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(web_smoke.main([d]), 2)


if __name__ == "__main__":
    unittest.main()
