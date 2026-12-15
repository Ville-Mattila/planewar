#!/usr/bin/env python3
"""Web-export smoke test with IndexedDB/storage blocked (TA-70; 06 platforms, 03 s11.4, TA-36).

Serves an exported web build over loopback, injects a probe into index.html that
  - replaces indexedDB with a stub whose open() fails (the Firefox/Safari private-mode behaviour) and makes
    localStorage/sessionStorage/caches throw,
  - forwards console output, window.onerror and unhandledrejection to this server,
then drives the browser already installed on the CI runner (headless Chrome; no pip/npm packages, no
network beyond 127.0.0.1) and asserts the engine boots and no uncaught error is reported.

Exit 0 = pass, 1 = assertion failed, 2 = usage/environment error. Failures print `web_smoke: FAIL <reason>`.
  python tools/web_smoke.py build/web [--ready-marker TEXT] [--timeout 90] [--settle 5] [--chrome PATH]
--ready-marker: a console line that proves the main menu is up (default: only the engine banner; CI passes
"planewar: main_menu ready", which the app lane logs on entering the main menu).
"""
from __future__ import annotations

import argparse
import http.server
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ENGINE_BANNER = "Godot Engine v"
PROBE_PATH = "/__smoke/event"
INJECT_MARK = "<!--web_smoke-probe-->"

PROBE_JS = r"""
(function () {
  function send(kind, text) {
    try {
      var body = JSON.stringify({kind: kind, text: String(text).slice(0, 2000)});
      var x = new XMLHttpRequest();
      x.open('POST', '/__smoke/event', true);
      x.send(body);
    } catch (e) {}
  }
  function blocked(name) {
    return function () { throw new DOMException(name + ' is blocked by the smoke test', 'SecurityError'); };
  }
  var fakeIdb = {
    open: function () {
      var req = {error: new DOMException('IndexedDB blocked', 'SecurityError'), result: undefined,
                 onerror: null, onsuccess: null, onupgradeneeded: null, onblocked: null, readyState: 'done'};
      setTimeout(function () { if (req.onerror) { req.onerror({target: req, preventDefault: function () {}, stopPropagation: function () {}}); } }, 0);
      return req;
    },
    deleteDatabase: function () { return fakeIdb.open(); },
    databases: function () { return Promise.reject(new DOMException('IndexedDB blocked', 'SecurityError')); },
    cmp: blocked('IndexedDB')
  };
  Object.defineProperty(window, 'indexedDB', {value: fakeIdb, configurable: true});
  // A headless browser has had no gesture; the app would stop at its web "Tap to start" gate (06 s9.1). The smoke test
  // asserts the boot reaches the main menu, so it reports a prior user activation.
  try { Object.defineProperty(navigator, 'userActivation', {value: {hasBeenActive: true, isActive: true}, configurable: true}); } catch (e) {}
  ['localStorage', 'sessionStorage', 'caches'].forEach(function (n) {
    try { Object.defineProperty(window, n, {get: blocked(n), configurable: true}); } catch (e) {}
  });
  ['log', 'info', 'warn', 'error'].forEach(function (lvl) {
    var orig = console[lvl];
    console[lvl] = function () {
      send('console.' + lvl, Array.prototype.join.call(arguments, ' '));
      return orig.apply(console, arguments);
    };
  });
  window.addEventListener('error', function (e) {
    send('uncaught', (e.message || 'error') + ' @ ' + e.filename + ':' + e.lineno);
  });
  window.addEventListener('unhandledrejection', function (e) {
    send('uncaught', 'unhandled rejection: ' + (e.reason && e.reason.stack ? e.reason.stack : e.reason));
  });
  send('probe', 'installed');
})();
"""


def inject_probe(html: str) -> str:
    """Put the probe first in <head> so it runs before the engine loader. Idempotent."""
    if INJECT_MARK in html:
        return html
    tag = f"{INJECT_MARK}<script>{PROBE_JS}</script>"
    low = html.lower()
    i = low.find("<head>")
    if i >= 0:
        i += len("<head>")
        return html[:i] + tag + html[i:]
    return tag + html


class Verdict:
    """Collects events and decides pass/fail; pure so it is unit-testable."""

    def __init__(self, ready_marker: str = "") -> None:
        self.ready_marker = ready_marker
        self.events: list[dict] = []
        self.lock = threading.Lock()

    def add(self, ev: dict) -> None:
        with self.lock:
            self.events.append(ev)

    def _texts(self, prefix: str) -> list[str]:
        return [e.get("text", "") for e in self.events if str(e.get("kind", "")).startswith(prefix)]

    def uncaught(self) -> list[str]:
        with self.lock:
            return self._texts("uncaught")

    def engine_booted(self) -> bool:
        with self.lock:
            return any(ENGINE_BANNER in t for t in self._texts("console."))

    def menu_ready(self) -> bool:
        if not self.ready_marker:
            return True
        with self.lock:
            return any(self.ready_marker in t for t in self._texts("console."))

    def probe_installed(self) -> bool:
        with self.lock:
            return any(e.get("kind") == "probe" for e in self.events)


def make_handler(root: Path, verdict: Verdict):
    class Handler(http.server.SimpleHTTPRequestHandler):
        extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map,
                          ".wasm": "application/wasm", ".js": "text/javascript", ".pck": "application/octet-stream"}

        def __init__(self, *a, **kw):
            super().__init__(*a, directory=str(root), **kw)

        def log_message(self, *_a):  # quiet
            pass

        def do_POST(self):
            if self.path != PROBE_PATH:
                self.send_error(404)
                return
            try:
                n = int(self.headers.get("Content-Length", ""))
                if n < 0:
                    raise ValueError
            except ValueError:
                self.send_error(400, "missing or invalid Content-Length")
                return
            try:
                verdict.add(json.loads(self.rfile.read(n).decode("utf-8", "replace")))
            except ValueError:
                pass
            self.send_response(204)
            self.end_headers()

        def do_GET(self):
            path = self.path.split("?", 1)[0]
            if path in ("/", "/index.html"):
                f = root / "index.html"
                if not f.is_file():
                    self.send_error(404, "index.html missing")
                    return
                data = inject_probe(f.read_text(encoding="utf-8")).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            super().do_GET()

    return Handler


def find_chrome(explicit: str | None) -> str | None:
    cands = [explicit, os.environ.get("CHROME_BIN")]
    cands += [shutil.which(n) for n in ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome")]
    cands += [r"C:\Program Files\Google\Chrome\Application\chrome.exe",
              r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe"]
    for c in cands:
        if c and Path(c).is_file():
            return c
    return None


def run(root: Path, chrome: str, ready_marker: str, timeout: float, settle: float) -> int:
    verdict = Verdict(ready_marker)
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), make_handler(root, verdict))
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    profile = tempfile.mkdtemp(prefix="web_smoke_")
    args = [chrome, "--headless=new", "--no-sandbox", "--disable-gpu-sandbox", f"--user-data-dir={profile}",
            "--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist",
            "--autoplay-policy=no-user-gesture-required", "--no-first-run", "--disable-extensions",
            f"http://127.0.0.1:{port}/index.html"]
    proc = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    fail = ""
    try:
        deadline = time.time() + timeout
        while time.time() < deadline:
            if proc.poll() is not None:
                fail = f"browser exited early (rc={proc.returncode})"
                break
            if verdict.uncaught():
                break
            if verdict.engine_booted() and verdict.menu_ready():
                time.sleep(settle)  # let any late uncaught error surface
                break
            time.sleep(0.5)
        if not fail:
            if not verdict.probe_installed():
                fail = "probe never reported: the page did not load"
            elif verdict.uncaught():
                fail = "uncaught error: " + " | ".join(verdict.uncaught()[:3])
            elif not verdict.engine_booted():
                fail = f"engine did not boot within {timeout:.0f} s (no '{ENGINE_BANNER}' console line)"
            elif not verdict.menu_ready():
                fail = f"main menu marker '{ready_marker}' not seen within {timeout:.0f} s"
    finally:
        proc.terminate()
        try:
            proc.wait(10)
        except subprocess.TimeoutExpired:
            proc.kill()
        srv.shutdown()
        shutil.rmtree(profile, ignore_errors=True)
    if fail:
        print(f"web_smoke: FAIL {fail}")
        for e in verdict.events[-15:]:
            print(f"  [{e.get('kind')}] {str(e.get('text', ''))[:200]}")
        return 1
    print(f"web_smoke: OK engine booted with IndexedDB blocked, {len(verdict.events)} events, no uncaught error")
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("build_dir")
    ap.add_argument("--ready-marker", default=os.environ.get("WEB_SMOKE_MENU_MARKER", ""))
    ap.add_argument("--timeout", type=float, default=90.0)
    ap.add_argument("--settle", type=float, default=5.0)
    ap.add_argument("--chrome", default=None)
    a = ap.parse_args(argv)
    root = Path(a.build_dir)
    if not (root / "index.html").is_file():
        print(f"web_smoke: {root}/index.html not found", file=sys.stderr)
        return 2
    chrome = find_chrome(a.chrome)
    if chrome is None:
        print("web_smoke: no Chrome/Chromium found (set CHROME_BIN)", file=sys.stderr)
        return 2
    return run(root, chrome, a.ready_marker, a.timeout, a.settle)


if __name__ == "__main__":
    sys.exit(main())
