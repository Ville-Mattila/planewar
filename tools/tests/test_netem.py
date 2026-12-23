"""tools/netem.sh (NET-24): presets equal FaultModel.preset (godot/src/net/fault_model.gd), and apply / run / clear
drive tc correctly against a fake tc (no root, no netem needed)."""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
SCRIPT = "tools/netem.sh"
FAULT_MODEL = REPO / "godot" / "src" / "net" / "fault_model.gd"


def find_bash() -> str | None:
    """Git Bash on Windows (System32\\bash.exe is WSL and cannot see Windows paths), else bash on PATH."""
    if os.name != "nt":
        return shutil.which("bash")
    git = shutil.which("git")
    if git is None:
        return None
    for up in Path(git).resolve().parents:
        cand = up / "bin" / "bash.exe"
        if cand.is_file():
            return str(cand)
    return None


BASH = find_bash()


def fault_presets() -> dict[str, tuple[float, ...]]:
    """name -> (latency, jitter, loss, reorder, duplicate) read from FaultModel.preset."""
    text = FAULT_MODEL.read_text(encoding="utf-8")
    body = text[text.index("static func preset("):text.index("static func _fill(")]
    out: dict[str, tuple[float, ...]] = {}
    for block in re.split(r"(?=\n\t\tPreset\.)", body)[1:]:
        name = re.match(r"\n\t\tPreset\.(\w+):", block).group(1)
        fill = re.search(r"_fill\(m, ([^)]*)\)", block)
        out[name] = tuple(float(v) for v in fill.group(1).split(",")) if fill else (0.0,) * 5
    return out


def netem_values(args: str) -> tuple[float, ...]:
    def pct(key: str) -> float:
        m = re.search(rf"\b{key} ([\d.]+)%", args)
        return round(float(m.group(1)) / 100.0, 6) if m else 0.0

    delay = re.search(r"\bdelay ([\d.]+)ms ([\d.]+)ms", args)
    lat, jit = (float(delay.group(1)), float(delay.group(2))) if delay else (0.0, 0.0)
    return (lat, jit, pct("loss"), pct("reorder"), pct("duplicate"))


@unittest.skipIf(BASH is None, "bash not found")
class NetemTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.log = Path(self.tmp.name) / "tc.log"
        self.fake = Path(self.tmp.name) / "fake-tc"
        # Records every call; holds the installed qdisc in a file; FAKE_TC_FAIL makes `replace` fail.
        self.fake.write_bytes(
            b'#!/usr/bin/env bash\n'
            b'echo "$*" >> "$TC_LOG"\n'
            b'state="$TC_LOG.state"\n'
            b'case "$2" in\n'
            b'  replace) [ -z "${FAKE_TC_FAIL:-}" ] || exit 2; echo "qdisc netem" > "$state" ;;\n'
            b'  del) [ -f "$state" ] || exit 2; rm "$state" ;;\n'
            b'  show) cat "$state" 2>/dev/null || echo "qdisc noqueue" ;;\n'
            b'esac\n')
        self.fake.chmod(0o755)

    def netem(self, *args: str, **env: str) -> subprocess.CompletedProcess[str]:
        e = dict(os.environ, NETEM_TC=self.fake.as_posix(), TC_LOG=self.log.as_posix(), **env)
        return subprocess.run([BASH, SCRIPT, *args], cwd=REPO, env=e, capture_output=True, text=True, timeout=60)

    def calls(self) -> list[str]:
        return self.log.read_text().splitlines() if self.log.exists() else []

    def test_presets_match_the_fault_model(self) -> None:
        presets = fault_presets()
        self.assertEqual(set(presets), {"LAN", "GOOD", "TARGET", "BAD", "MOBILE_SWITCH", "TAB_STALL"})
        for name, want in presets.items():
            r = self.netem("print", name)
            self.assertEqual(r.returncode, 0, r.stderr)
            first = (r.stdout.splitlines() or [""])[0]
            self.assertEqual(netem_values(first), want, name)
        self.assertEqual(self.calls(), [])

    def test_blackout_windows_match_the_fault_model(self) -> None:
        text = FAULT_MODEL.read_text(encoding="utf-8")

        def const(name: str) -> float:
            return float(re.search(rf"const {name}: \w+ = ([\d.]+)", text).group(1))

        want = {
            "MOBILE_SWITCH": (const("MOBILE_SWITCH_TICK") / const("TICK_HZ"),
                              const("MOBILE_SWITCH_TICKS") / const("TICK_HZ")),
            "TAB_STALL": (const("TAB_STALL_TICK") / const("TICK_HZ"), const("TAB_STALL_MS") / 1000.0),
        }
        for name, (at, length) in want.items():
            out = self.netem("print", name).stdout
            self.assertIn(f"blackout at {at:.0f}s for {length:.0f}s", out, name)

    def test_the_parser_sees_a_drifted_number(self) -> None:
        self.assertNotEqual(netem_values("delay 100ms 15ms loss 2% reorder 1%"), fault_presets()["TARGET"])

    def test_unknown_preset_and_bad_usage_exit_2_without_touching_tc(self) -> None:
        for args in (("apply", "WIFI"), ("print",), ("run", "TARGET", "echo"), ("frob",)):
            self.assertEqual(self.netem(*args).returncode, 2, args)
        self.assertEqual(self.calls(), [])

    def test_run_applies_runs_clears_and_keeps_the_exit_code(self) -> None:
        r = self.netem("run", "TARGET", "--", BASH, "-c", "echo ran; exit 7")
        self.assertEqual(r.returncode, 7, r.stderr)
        self.assertIn("ran", r.stdout)
        calls = self.calls()
        self.assertIn("qdisc replace dev lo root netem delay 100ms 15ms loss 3% reorder 1%", calls)
        self.assertIn("qdisc del dev lo root", calls)
        self.assertFalse(Path(str(self.log) + ".state").exists())

    def test_a_refusing_tc_exits_3_and_does_not_run_the_command(self) -> None:
        r = self.netem("run", "TARGET", "--", BASH, "-c", "echo ran", FAKE_TC_FAIL="1")
        self.assertEqual(r.returncode, 3, r.stderr)
        self.assertNotIn("ran", r.stdout.split())

    def test_apply_lan_and_clear_remove_the_qdisc(self) -> None:
        self.assertEqual(self.netem("apply", "BAD").returncode, 0)
        state = Path(str(self.log) + ".state")
        self.assertTrue(state.exists())
        self.assertEqual(self.netem("apply", "LAN").returncode, 0)
        self.assertFalse(state.exists())
        self.assertEqual(self.netem("clear").returncode, 0)


if __name__ == "__main__":
    unittest.main()
