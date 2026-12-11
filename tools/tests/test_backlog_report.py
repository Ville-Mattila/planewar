import contextlib
import io
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import backlog_report as b  # noqa: E402


def task(i: str, ms: str = "M0", **kw) -> dict:
    t = {"id": i, "title": "T " + i, "lane": "tools", "tier": "Sonnet", "size_days": 1.0,
         "depends_on": [], "milestone": ms, "acceptance": "ok", "status": "todo"}
    t.update(kw)
    return t


DOC = ("intro\n\n### 2.2 Earlier\n\ntext\n\n### 2.3 The backlog (1 of 9)\n\nold stuff\n"
       "| old |\n\n## 3. Next\n\nafter\n")


def rows(tasks: list[dict]) -> list[str]:
    return [ln for ln in b.doc_table_lines(tasks) if ln.startswith("| ") and "| ID |" not in ln]


class DocTable(unittest.TestCase):
    def test_sort_milestone_then_id(self) -> None:
        r = rows([task("B-2", "M10"), task("Z-1", "M2"), task("A-9", "M2"), task("C-1", "M0")])
        self.assertEqual([x.split(" | ")[0] for x in r], ["| C-1", "| A-9", "| Z-1", "| B-2"])

    def test_every_task_once_and_columns(self) -> None:
        r = rows([task("A-1", depends_on=["X-1", "X-2"], size_days=2.5), task("A-2")])
        self.assertEqual(len(r), 2)
        self.assertEqual(r[0], "| A-1 | T A-1 | tools | Sonnet | 2.5 | X-1, X-2 | M0 | ok |")
        self.assertIn("| 1 | - | M0 |", r[1])

    def test_escaping(self) -> None:
        r = rows([task("A-1", title="a|b", acceptance="x|y\nz  w")])
        self.assertIn("a\\|b", r[0])
        self.assertTrue(r[0].endswith("| x\\|y z w |"))
        self.assertEqual(len(r), 1)

    def test_acceptance_append_left_out(self) -> None:
        self.assertNotIn("EXTRA", rows([task("A-1", acceptance_append="EXTRA")])[0])

    def test_truncation(self) -> None:
        words = " ".join(["word"] * 100)
        out = b.short_acceptance(words)
        self.assertLessEqual(len(out), 200)
        self.assertTrue(out.endswith("word..."))
        self.assertEqual(b.short_acceptance("a" * 200), "a" * 200)
        self.assertEqual(len(b.short_acceptance("a" * 300)), 200)
        self.assertEqual(b.short_acceptance("short"), "short")

    def test_heading_count(self) -> None:
        new = b.replace_section(DOC, [task("A-1"), task("A-2"), task("A-3")])
        self.assertIn("### 2.3 The backlog (3 tasks of `docs/backlog/backlog.json`)", new)
        self.assertNotIn("old stuff", new)
        self.assertIn("\n\n## 3. Next\n\nafter\n", new)
        self.assertIn("### 2.2 Earlier\n\ntext", new)

    def test_missing_heading_exits(self) -> None:
        with self.assertRaises(SystemExit):
            b.replace_section("no heading\n", [task("A-1")])


class CheckMode(unittest.TestCase):
    def run_mode(self, check: bool, doc: str, tasks: list[dict]) -> tuple[int, str, str]:
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "09.md"
            p.write_text(doc, encoding="utf-8", newline="\n")
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = b.run_doc_table(tasks, p, check)
            return rc, buf.getvalue(), p.read_text(encoding="utf-8")

    def test_check_fails_when_stale_and_does_not_write(self) -> None:
        rc, out, after = self.run_mode(True, DOC, [task("A-1")])
        self.assertEqual(rc, 1)
        self.assertIn("stale", out)
        self.assertEqual(after, DOC)

    def test_check_passes_after_write(self) -> None:
        tasks = [task("A-1"), task("B-1", "M3")]
        rc, _, after = self.run_mode(False, DOC, tasks)
        self.assertEqual(rc, 0)
        rc2, out2, _ = self.run_mode(True, after, tasks)
        self.assertEqual((rc2, "matches" in out2), (0, True))

    def test_check_flags_changed_task(self) -> None:
        _, _, after = self.run_mode(False, DOC, [task("A-1")])
        rc, _, _ = self.run_mode(True, after, [task("A-1", acceptance="changed")])
        self.assertEqual(rc, 1)

    def test_main_check_requires_doc_table(self) -> None:
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            b.main(["--check"])


if __name__ == "__main__":
    unittest.main()
