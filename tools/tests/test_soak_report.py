"""TA-34: tools/soak_report.py (the nightly soak log check)."""
import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import soak_report  # noqa: E402

CONFIGS = Path(__file__).resolve().parents[2] / "godot" / "test" / "soak" / "configs"
RUN_ROW = {"type": "run", "config": "standard", "caps_profile": "standard", "sim_ticks": 3600, "matches": 1,
           "wall_s": 40, "tick_us": {"p50": 1, "p95": 2, "p99": 3, "max": 4, "mean": 1},
           "peak": {"ships": 5, "ground": 6, "structures": 7, "projectiles": 8}}


def good_log() -> list[str]:
    return ["SOAK_START config=standard",
            "SOAK_MINUTE 1 tick_p95_us=2 tick_max_us=3", "SOAK_MINUTE 2 tick_p95_us=2 tick_max_us=3",
            "SOAK_ROW " + json.dumps(RUN_ROW), "SOAK_END ticks=3600 ok=1"]


def run(tmp_path: Path, lines: list[str], minutes: int = 2) -> tuple[int, str]:
    log = tmp_path / "soak.log"
    log.write_text("\n".join(lines) + "\n", encoding="utf-8")
    out = tmp_path / "results.jsonl"
    code = soak_report.main([str(log), "--out", str(out), "--summary", str(tmp_path / "s.md"),
                             "--min-minutes", str(minutes)])
    return code, out.read_text(encoding="utf-8")


def test_a_passing_log_appends_its_rows(tmp_path: Path, capsys) -> None:
    code, out = run(tmp_path, good_log())
    assert code == 0
    assert json.loads(out.splitlines()[0])["config"] == "standard"
    assert "| standard | standard | 2 | 1 |" in capsys.readouterr().out
    code2, out2 = run(tmp_path, good_log())
    assert code2 == 0 and len(out2.splitlines()) == 2, "rows are appended, not overwritten"


@pytest.mark.parametrize("change, message", [
    (lambda ls: ls[:-1], "no SOAK_END"),
    (lambda ls: ls[:-1] + ["SOAK_END ticks=3600 ok=0"], "ok=0"),
    (lambda ls: ls + ["SOAK_FAIL non-finite entity slot 3"], "non-finite"),
    (lambda ls: ls + ["SCRIPT ERROR: Invalid access"], "SCRIPT ERROR"),
    (lambda ls: ls + ["SOAK_CONFIG_ERROR no such config"], "no such config"),
    (lambda ls: [l for l in ls if not l.startswith("SOAK_MINUTE 2")], "SOAK_MINUTE lines"),
    (lambda ls: [l for l in ls if not l.startswith("SOAK_ROW")], "no run row"),
    (lambda ls: ls + ["SOAK_ROW {nope"], "not JSON"),
])
def test_a_bad_log_fails_with_file_and_line(tmp_path: Path, capsys, change, message: str) -> None:
    code, _ = run(tmp_path, change(good_log()))
    printed = capsys.readouterr().out
    assert code == 1
    assert message in printed
    assert "soak.log:" in printed


def test_a_short_run_fails(tmp_path: Path, capsys) -> None:
    code, _ = run(tmp_path, good_log(), minutes=30)
    assert code == 1
    assert "need 30 sim-minutes" in capsys.readouterr().out


def test_the_three_caps_profiles_have_a_thirty_minute_config() -> None:
    for profile in ("standard", "reduced", "lite"):
        cfg = json.loads((CONFIGS / f"{profile}.json").read_text(encoding="utf-8"))
        assert (cfg["name"], cfg["caps_profile"], cfg["minutes"]) == (profile, profile, 30)
