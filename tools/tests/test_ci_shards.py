"""TA-71/TA-73/TA-77: every gdUnit4 test file under godot/test is selected by exactly one CI shard (TA-67 coverage guard)."""
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CI = (ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
ENTRY = re.compile(r'- \{ name: (\S+), layer: (\w+), shard: ("[^"]*"|[^,\s]+)(?:, dirs: "([^"]*)")? \}')
# Layers that hold test_*.gd suites but are deliberately outside the gdUnit matrix: perf notes (dev box) and long soaks (nightly.yml).
NOT_IN_CI = {"perf", "soak"}


def entries():
    return [(n, l, s.strip('"'), d) for n, l, s, d in ENTRY.findall(CI)]


def uncovered_layers(test_root):
    """Top-level entries of godot/test that hold test_*.gd suites but have no gdUnit shard."""
    layers = {l for _, l, _, _ in entries()}
    found = {f.relative_to(test_root).parts[0] for f in test_root.rglob("test_*.gd")}
    return found - layers - NOT_IN_CI


def selected(name, layer, shard, dirs):
    env = dict(os.environ, GODOT_BIN="godot", GDUNIT_DRY_RUN="1", RUNNER_TEMP=tempfile.mkdtemp(), SHARD_DIRS=dirs or "")
    out = subprocess.run(["bash", ".github/scripts/gdunit_shard.sh", layer, shard, name], cwd=ROOT, env=env,
                         capture_output=True, text=True, check=True).stdout
    files = set()
    for m in re.finditer(r"-a res://(\S+)", out):
        p = ROOT / "godot" / m.group(1)
        files.update(p.rglob("test_*.gd") if p.is_dir() else [p])
    return files


@unittest.skipUnless(shutil.which("bash"), "bash required")
class CiShardCoverage(unittest.TestCase):
    def _partition(self, layer, minimum):
        shards = [e for e in entries() if e[1] == layer]
        self.assertGreaterEqual(len(shards), minimum)
        seen = {}
        for n, l, s, d in shards:
            sel = selected(n, l, s, d)
            self.assertTrue(sel, f"shard {n} selects no test files")
            for f in sel:
                self.assertTrue(f.exists(), f"{n} selects a missing path {f}")
                self.assertNotIn(f, seen, f"{f} is in both {seen.get(f)} and {n}")
                seen[f] = n
        every = set((ROOT / "godot/test" / layer).rglob("test_*.gd"))
        self.assertEqual(every - set(seen), set(), f"test files covered by no {layer} shard")

    def test_unit_shards_partition_the_layer(self):
        self._partition("unit", 3)

    def test_sim_shards_partition_the_layer(self):
        self._partition("sim", 2)

    def test_net_shards_partition_the_layer(self):
        self._partition("net", 2)


class CiShardLayers(unittest.TestCase):
    def test_every_matrix_line_is_parsed(self):
        matrix = CI.split("\n  gdunit:\n", 1)[1].split("\n    steps:\n", 1)[0]
        lines = [line for line in matrix.splitlines() if line.strip().startswith("- {")]
        self.assertEqual(len(lines), len(entries()), "a matrix line does not match ENTRY; its shard would go unchecked")

    def test_every_test_directory_has_a_shard(self):
        self.assertEqual(uncovered_layers(ROOT / "godot/test"), set(), "test directories in no gdUnit shard")

    def test_a_new_test_directory_without_a_shard_is_reported(self):
        with tempfile.TemporaryDirectory() as d:
            for rel in ("unit/a/test_a.gd", "perf/test_p.gd", "integration/test_i.gd", "fixtures/helper.gd"):
                p = Path(d) / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text("", encoding="utf-8")
            self.assertEqual(uncovered_layers(Path(d)), {"integration"})


if __name__ == "__main__":
    unittest.main()
