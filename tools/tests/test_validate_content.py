"""tools/validate_content.py + tools/schemalite.py (CONTRACT-0): schemas, canonical and negative fixtures, docs examples."""

from __future__ import annotations

import copy
import io
import json
import re
import shutil
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from typing import Any

from helpers import TOOLS

import validate_content
from schemalite import SchemaStore, Validator, check_schema

REPO = TOOLS.parent
FIX = Path(__file__).resolve().parent / "fixtures" / "content"
CANON = FIX / "canonical"
# 03 CONTRACT-0 brief / R0 C1-10: the 15 schemas; GD-05 (R0 B.1 scoring.json) adds `scoring` -> 16; AI-01 (R0 B.1 order_rules.json) adds `order_rules` -> 17;
# TA-47 (R0 B.9 A-22) adds `quality_tiers` -> 18; FEAT-01 (08 SL-2/3/5) adds wing, callsigns, barks, commander_verbs -> 22; ART-14 adds biome_ramps (content/biome_ramps.json, not a def file) -> 23; TA-33 adds sim_scenario (test/sim/scenarios/*.json, not a def file) -> 24; UX-43 adds ai_tags (content/ui/ai_tags.json, not a def file) -> 25; GD-28 adds medals and progression -> 27; AI-24 adds build_orders (opening books, 05 s7.3) -> 28; TA-75 adds screens (content/ui/screens.json, not a def file) -> 29; UX-08 adds assists (defs/assists.json, AssistDef, 06 s3.6) -> 30; UX-08 adds alerts, pings, glyphs, camera (content/ui/*.json, not def files) -> 34; ART-20 adds icons (content/ui/icons.json) -> 35; GD-29 adds mission (content/campaign/*.json, not a def file) -> 36.
CONTRACT0 = sorted("ships ground_units weapons projectiles structures towers doctrines economy match_rules modes "
                   "bot_promises bot_profiles autopilots build_orders map_recipe rules scoring order_rules quality_tiers "
                   "wing callsigns barks commander_verbs biome_ramps sim_scenario ai_tags medals progression screens assists alerts pings glyphs camera icons mission onboarding".split())
# Tools-only schemas: validated by their own tool, not def files; ART-22 sfx_recipe (tools/audio/recipes/*.json),
# ART-05 asset_budgets (tools/art/asset_budgets.json, loaded and schema-checked by validate_glb.py); NET-22 match_config
# (the per-match allocation, no file in the repo).
TOOLS_ONLY = ["asset_budgets", "match_config", "sfx_recipe", "vfx_prewarm"]
SINGLETONS = {"rules", "economy", "match_rules", "map_recipe", "scoring", "order_rules", "wing", "callsigns", "biome_ramps", "ai_tags", "progression", "screens", "assists", "alerts", "pings", "glyphs", "camera", "icons", "mission", "onboarding"}


def run(root: Path) -> tuple[int, str]:
    buf = io.StringIO()
    with redirect_stdout(buf):
        code = validate_content.main(["--root", str(root)])
    return code, buf.getvalue()


class Tree(unittest.TestCase):
    """A throwaway repo: the real schemas + manifest + docs/examples, and the canonical fixture content."""

    def setUp(self) -> None:
        self.root = Path(tempfile.mkdtemp(prefix="vc_"))
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        shutil.copytree(REPO / "tools" / "schemas", self.root / "tools" / "schemas")
        shutil.copy(REPO / "tools" / "doc_example_schemas.json", self.root / "tools" / "doc_example_schemas.json")
        shutil.copytree(REPO / "docs" / "examples", self.root / "docs" / "examples")
        shutil.copytree(CANON / "godot", self.root / "godot")

    def patch(self, rel: str, op: str, path: list, value: Any = None) -> None:
        f = self.root / rel
        data = json.loads(f.read_text(encoding="utf-8")) if f.exists() else {}
        node = data
        for key in path[:-1]:
            node = node[key]
        if op == "set":
            node[path[-1]] = value
        else:
            del node[path[-1]]
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(json.dumps(data), encoding="utf-8")


class SchemaSet(unittest.TestCase):
    def test_exactly_the_contract0_set(self) -> None:
        got = sorted(p.name[: -len(".schema.json")] for p in (TOOLS / "schemas").glob("*.schema.json"))
        self.assertEqual([g for g in got if g not in TOOLS_ONLY], CONTRACT0)
        self.assertEqual(len(got) - len(TOOLS_ONLY), 37)

    def test_meta_clean(self) -> None:
        store = SchemaStore(TOOLS / "schemas")
        for stem in CONTRACT0:
            self.assertEqual(check_schema(store, f"{stem}.schema.json"), [], stem)

    def test_meta_rejects_unsupported_keyword_and_bad_ref(self) -> None:
        d = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, d, ignore_errors=True)
        (d / "x.schema.json").write_text(json.dumps({
            "$schema": "https://json-schema.org/draft/2020-12/schema", "$id": "x.schema.json", "type": "object",
            "additionalProperties": False, "required": ["a"], "properties": {"b": {"if": {}, "$ref": "#/$defs/nope"}}}))
        problems = "\n".join(check_schema(SchemaStore(d), "x.schema.json"))
        self.assertIn("unsupported keyword 'if'", problems)
        self.assertIn("unresolvable $ref", problems)
        self.assertIn("required keys not declared", problems)

    def test_def_envelope_r0_part_b(self) -> None:
        """Every collection entry: id, status (core|candidate), tags required; _doc allowed; no name_key (R0 B, C2-33)."""
        first: dict[str, Any] = {}
        for stem in CONTRACT0:
            if stem == "sim_scenario":   # TA-33: a test-scenario schema, not a def file (no _doc / def envelope)
                continue
            sch = json.loads((TOOLS / "schemas" / f"{stem}.schema.json").read_text(encoding="utf-8"))
            self.assertNotIn("name_key", json.dumps(sch), stem)
            self.assertIn("notes" if stem == "map_recipe" else "_doc", sch["properties"], stem)
            if stem in SINGLETONS:
                continue
            item_ref = sch["properties"][stem]["items"]["$ref"]
            entry = sch["$defs"][item_ref.rsplit("/", 1)[1]]
            self.assertFalse(entry["additionalProperties"], stem)
            for key in ("id", "status", "tags"):
                self.assertIn(key, entry["required"], stem)
            for key in ("_doc", "presentation"):
                self.assertIn(key, entry["properties"], stem)
            for shared in ("status", "tags", "presentation", "doc"):
                first.setdefault(shared, sch["$defs"][shared])
                self.assertEqual(sch["$defs"][shared], first[shared], f"{stem} $defs/{shared} drifted")
        self.assertEqual(first["status"], {"enum": ["core", "candidate"]})

    def test_ship_hover_floor_is_checked_once_in_validate_content(self) -> None:
        """GD-01: the schema carries only the gravity-anchor bound (2 x 5.0); the O-2 floor 2 x rules.gravity
        lives in validate_content.check_cross, so a_thrust 11 is caught there and nowhere else."""
        sch = json.loads((TOOLS / "schemas" / "ships.schema.json").read_text(encoding="utf-8"))
        a_thrust = sch["$defs"]["ship"]["properties"]["a_thrust"]
        self.assertEqual(a_thrust["minimum"], 10.0)
        self.assertIn("validate_content.py check_cross", a_thrust["$comment"])


class Amendments01(unittest.TestCase):
    """R0 B.8 (docs/reviews/R0-amendments-01.md): the schema appends are present and append-only."""

    @staticmethod
    def schema(stem: str) -> dict:
        return json.loads((TOOLS / "schemas" / f"{stem}.schema.json").read_text(encoding="utf-8"))

    def test_a2_range_min_m_is_optional(self) -> None:
        weapon = self.schema("weapons")["$defs"]["weapon"]
        self.assertIn("range_min_m", weapon["properties"])
        self.assertNotIn("range_min_m", weapon["required"])

    def test_a3_weapon_mount_enum_appended_in_both_schemas(self) -> None:
        self.assertEqual(self.schema("weapons")["$defs"]["weapon"]["properties"]["weapon_mount"]["enum"],
                         ["ship", "tower", "ground"])
        sel = self.schema("doctrines")["$defs"]["modifier"]["properties"]["select"]["properties"]["weapon_mount"]
        self.assertEqual(sel["enum"], ["ship", "tower", "ground"])

    def test_a4_fill_rating_weight_is_optional_unit_interval(self) -> None:
        mode = self.schema("modes")["$defs"]["mode"]
        prop = mode["properties"]["fill_rating_weight"]
        self.assertEqual((prop["minimum"], prop["maximum"]), (0, 1))
        self.assertNotIn("fill_rating_weight", mode["required"])

    def test_a6_adjutant_profiles_mirror_normal_cadence(self) -> None:
        defs = json.loads((CANON / "godot/content/defs/bot_profiles.json").read_text(encoding="utf-8"))
        normal = next(p for p in defs["bot_profiles"] if p["id"] == "normal")
        for prof in defs["bot_profiles"]:
            if prof["id"].startswith("adjutant_"):
                self.assertIsNone(prof["promise"], prof["id"])
                self.assertEqual(prof["think_period_ticks"], normal["think_period_ticks"], prof["id"])
                self.assertEqual(prof["reaction_delay_s"], normal["reaction_delay_s"], prof["id"])
                self.assertEqual(prof["max_commands_per_min"], 20, prof["id"])  # 05 s8


class OpeningBooks(unittest.TestCase):
    """AI-24 (05 s7.3, R0 C2-14): the shipped books and the cross-file rules of `check_books`."""

    DEFS = {"structures": {"structures": [{"id": "outpost"}, {"id": "solar_array"}]},
            "ships": {"ships": [{"id": "dart"}]},
            "doctrines": {"doctrines": [{"id": "vanguard"}]}}

    @staticmethod
    def books() -> list:
        f = REPO / "godot" / "content" / "defs" / "build_orders.json"
        return json.loads(f.read_text(encoding="utf-8"))["build_orders"]

    def findings(self, steps: list, doctrine: str = "vanguard") -> list:
        rep = validate_content.Report()
        defs = dict(self.DEFS, build_orders={"build_orders": [{"id": "b", "doctrine": doctrine, "steps": steps}]})
        validate_content.check_books(rep, defs)
        return rep.errors

    MOVE = {"do": "order", "kind": "move", "unit": "dart", "to": "outpost_site:home_trap"}
    OUTPOST = {"do": "build", "def": "outpost", "near": "outpost_site:home_trap", "when": "presence"}

    def test_three_doctrines_two_variants_each(self) -> None:
        books = [b for b in self.books() if "mode" not in b]   # AI-34: campaign scripts are not opening books
        for doctrine in ("vanguard", "bulwark", "foundry"):
            mine = [b for b in books if b["doctrine"] == doctrine]
            self.assertEqual(len(mine), 2, doctrine)
            self.assertTrue(any(b["id"] == f"{doctrine}_standard" for b in mine), doctrine)
        self.assertEqual(len(books), 6)

    def test_shipped_books_have_no_silo_and_every_outpost_follows_a_presence_move(self) -> None:
        rep = validate_content.Report()
        defs = {stem: json.loads((REPO / "godot" / "content" / "defs" / f"{stem}.json").read_text(encoding="utf-8"))
                for stem in ("structures", "ships", "ground_units", "towers", "doctrines", "build_orders")}
        validate_content.check_books(rep, defs)
        self.assertEqual(rep.errors, [])
        outposts = 0
        for b in self.books():
            for i, st in enumerate(b["steps"]):
                self.assertNotEqual(st.get("def"), "storage_silo", b["id"])
                if st["do"] == "build" and st["def"] == "outpost":
                    outposts += 1
                    self.assertNotIn("|", st["when"], b["id"])
                    self.assertIn("presence", st["when"].replace(" ", "").split("&"), b["id"])
                    self.assertGreater(i, 0, b["id"])   # steps[-1] would wrap to the last step
                    prev = b["steps"][i - 1]
                    self.assertEqual((prev["do"], prev.get("kind"), prev.get("to")), ("order", "move", st["near"]), b["id"])
        self.assertGreaterEqual(outposts, 6)

    def test_a_clean_book_passes(self) -> None:
        self.assertEqual(self.findings([self.MOVE, self.OUTPOST]), [])

    def test_storage_silo_is_refused(self) -> None:
        errs = self.findings([{"do": "build", "def": "storage_silo", "near": "core"}])
        self.assertEqual(len(errs), 1)
        self.assertIn("storage_silo", errs[0])

    def test_outpost_without_presence_or_move_is_refused(self) -> None:
        self.assertIn("presence", self.findings([self.MOVE, dict(self.OUTPOST, when="t>=60")])[0])
        self.assertIn("order move", self.findings([self.OUTPOST])[0])
        other = dict(self.MOVE, to="contested_field")
        self.assertIn("same site", self.findings([other, self.OUTPOST])[0])
        self.assertEqual(self.findings([self.MOVE, dict(self.OUTPOST, when="t>=60&presence")]), [])

    def test_presence_must_be_a_conjunct(self) -> None:
        for when in ("t>=60|presence", "presence|ore>=900", "presence&t>=60|enemy_seen"):
            errs = self.findings([self.MOVE, dict(self.OUTPOST, when=when)])
            self.assertEqual(len(errs), 1, when)
            self.assertIn("must not use |", errs[0], when)
        self.assertIn("presence", self.findings([self.MOVE, dict(self.OUTPOST, when="presences")])[0])
        self.assertEqual(self.findings([self.MOVE, dict(self.OUTPOST, when="ore>=450 & presence")]), [])

    def test_only_an_order_move_may_precede_an_outpost(self) -> None:
        for kind in ("attack", "patrol", "guard"):
            errs = self.findings([dict(self.MOVE, kind=kind), self.OUTPOST])
            self.assertEqual(len(errs), 1, kind)
            self.assertIn("order move", errs[0], kind)
        errs = self.findings([{"do": "produce", "def": "dart", "n": 1}, self.OUTPOST])
        self.assertIn("order move", errs[0])

    def test_unknown_def_and_doctrine_are_refused(self) -> None:
        self.assertIn("unknown def", self.findings([{"do": "produce", "def": "ghost", "n": 1}])[0])
        self.assertIn("unknown doctrine", self.findings([self.MOVE, self.OUTPOST], doctrine="ghost")[0])


class CampaignScripts(unittest.TestCase):
    """AI-34 (05 s7.10): script entries and the `bots[].script` / tag references of missions."""

    def findings(self, book: dict) -> list:
        rep = validate_content.Report()
        defs = dict(OpeningBooks.DEFS, build_orders={"build_orders": [book]})
        validate_content.check_books(rep, defs)
        return rep.errors

    WAVE = {"do": "wave", "defs": {"dart": 4}, "target": "tag:relay_east", "when": "t>=60"}
    SCRIPT = {"id": "s", "doctrine": None, "mode": "replace", "reactive": False, "steps": [WAVE]}

    def test_a_script_passes_and_its_keys_are_refused_in_a_book(self) -> None:
        self.assertEqual(self.findings(self.SCRIPT), [])
        self.assertIn("only a campaign script", self.findings({"id": "b", "doctrine": "vanguard", "steps": [self.WAVE]})[0])
        self.assertIn("no doctrine", self.findings(dict(self.SCRIPT, doctrine="vanguard"))[0])
        self.assertIn("reactive", self.findings(dict(self.SCRIPT, reactive=None))[0])
        bad = dict(self.WAVE, defs={"ghost": 1})
        self.assertIn("unknown unit", self.findings(dict(self.SCRIPT, steps=[bad]))[0])

    def test_mission_script_ids_and_tags_resolve(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            f = root / "godot/content/defs/build_orders.json"
            f.parent.mkdir(parents=True)
            f.write_text(json.dumps({"build_orders": [self.SCRIPT]}), encoding="utf-8")
            placed = {"rules": {"start_kit": [{"def": "relay_pylon", "tag": "relay_east"}]}, "bots": [{"script": "s"}]}
            rep = validate_content.Report()
            validate_content.check_mission_scripts(rep, root, "m.json", placed)
            self.assertEqual(rep.errors, [])
            validate_content.check_mission_scripts(rep, root, "m.json", {"bots": [{"script": "nope"}]})
            validate_content.check_mission_scripts(rep, root, "m.json", {"bots": [{"script": "s"}]})
            self.assertIn("unknown script", rep.errors[0])
            self.assertIn("relay_east", rep.errors[1])


class Amendments02(unittest.TestCase):
    """R0 B.9 (docs/reviews/R0-amendments-02.md): the schema appends are present and append-only."""

    @staticmethod
    def schema(stem: str) -> dict:
        return json.loads((TOOLS / "schemas" / f"{stem}.schema.json").read_text(encoding="utf-8"))

    @staticmethod
    def defs(stem: str) -> dict:
        return json.loads((REPO / "godot" / "content" / "defs" / f"{stem}.json").read_text(encoding="utf-8"))

    def test_a13_brake_fade_mps_is_required_in_flight_common(self) -> None:
        fc = self.schema("ships")["$defs"]["flight_common"]
        self.assertEqual((fc["properties"]["brake_fade_mps"]["minimum"], fc["properties"]["brake_fade_mps"]["maximum"]), (1, 30))
        self.assertIn("brake_fade_mps", fc["required"])
        canon = json.loads((CANON / "godot/content/defs/ships.json").read_text(encoding="utf-8"))
        self.assertEqual(canon["flight_common"]["brake_fade_mps"], 10)  # 03 s5.3 `clamp(v_fwd / 10, 0, 1)`

    def test_a29_a35_flight_common_appends_required_with_canonical_values(self) -> None:
        fc = self.schema("ships")["$defs"]["flight_common"]
        want = {"flip_speed_retain": 0.75, "scrape_clear_s": 0.5, "fuel_burn_boost_per_s": 2.0, "fuel_burn_brake_per_s": 0.6,
                "fuel_burn_idle_per_s": 0.05, "landing_damage_tilt_deg": 45, "auto_dock_latch_mult": 5}
        for name in want:
            self.assertIn(name, fc["required"], name)
        for path in (CANON / "godot/content/defs/ships.json", REPO / "godot/content/defs/ships.json"):
            common = json.loads(path.read_text(encoding="utf-8"))["flight_common"]
            for name, value in want.items():
                self.assertEqual(common[name], value, f"{path.name}:{name}")

    def test_a16_pause_scope_optional_enum_and_coop_listen_host(self) -> None:
        mode = self.schema("modes")["$defs"]["mode"]
        self.assertEqual(mode["properties"]["pause_scope"]["enum"], ["in_process", "listen_host"])
        self.assertNotIn("pause_scope", mode["required"])
        by_id = {m["id"]: m for m in self.defs("modes")["modes"]}
        self.assertEqual((by_id["coop"]["pause_save"], by_id["coop"]["pause_scope"]), (True, "listen_host"))
        for mid in ("skirmish", "campaign"):
            self.assertTrue(by_id[mid]["pause_save"])
            self.assertNotIn("pause_scope", by_id[mid])  # omitted = in_process

    def test_a17_caps_web_mobile_optional_lite_for_in_process_modes(self) -> None:
        mode = self.schema("modes")["$defs"]["mode"]
        self.assertEqual(mode["properties"]["caps_web_mobile"]["enum"], ["standard", "reduced", "lite"])
        self.assertNotIn("caps_web_mobile", mode["required"])
        by_id = {m["id"]: m for m in self.defs("modes")["modes"]}
        self.assertEqual([by_id[m].get("caps_web_mobile") for m in ("skirmish", "campaign", "pvp_1v1", "custom")],
                         ["lite", "lite", None, None])

    def test_a18_promise_locale_keys(self) -> None:
        for prom in self.defs("bot_promises")["bot_promises"]:
            self.assertEqual(prom["audience_key"], f"promise.{prom['id']}.audience")
            self.assertEqual(prom["human_target_key"], f"promise.{prom['id']}.human_target")

    def test_a19_launch_pad_optional_bool_shipyard_only(self) -> None:
        struct = self.schema("structures")["$defs"]["structure"]
        self.assertEqual(struct["properties"]["launch_pad"]["type"], "boolean")
        self.assertNotIn("launch_pad", struct["required"])
        launch = [s["id"] for s in self.defs("structures")["structures"] if s.get("launch_pad")]
        self.assertEqual(launch, ["shipyard"])
        shipyard = next(s for s in self.defs("structures")["structures"] if s["id"] == "shipyard")
        self.assertNotIn("pads", shipyard)


class Validation(unittest.TestCase):
    def setUp(self) -> None:
        self.store = SchemaStore(TOOLS / "schemas")
        self.v = Validator(self.store)

    def errs(self, x: Any, schema: dict) -> list:
        return self.v.validate(x, schema, "rules.schema.json")

    def test_bool_is_not_a_number(self) -> None:
        self.assertTrue(self.errs(True, {"type": "integer"}))
        self.assertTrue(self.errs(1, {"enum": [True]}))
        self.assertFalse(self.errs(6000.0, {"const": 6000}))
        self.assertFalse(self.errs(3.0, {"type": "integer"}))

    def test_one_of_exactly_one(self) -> None:
        sch = {"oneOf": [{"type": "number"}, {"type": "integer"}]}
        self.assertIn("2 oneOf branches matched", self.errs(1, sch)[0][1])
        self.assertFalse(self.errs(1.5, sch))

    def test_ref_into_other_file(self) -> None:
        self.assertTrue(self.errs("Bad", {"$ref": "ships.schema.json#/$defs/id"}))
        self.assertFalse(self.errs("dart", {"$ref": "ships.schema.json#/$defs/id"}))


class Repo(unittest.TestCase):
    def test_real_repo_passes(self) -> None:
        code, out = run(REPO)
        self.assertEqual(code, 0, out)
        self.assertIn(f"{37 + len(TOOLS_ONLY)} schemas", out)


class Canonical(Tree):
    def test_canonical_r0_values_pass(self) -> None:
        code, out = run(self.root)
        self.assertEqual(code, 0, out)
        self.assertIn("14 def files, 1 map recipes", out)

    def test_negative_fixtures(self) -> None:
        cases = json.loads((FIX / "negative.json").read_text(encoding="utf-8"))["cases"]
        self.assertGreaterEqual(len(cases), 10)
        pristine = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, pristine, ignore_errors=True)
        shutil.copytree(self.root / "godot", pristine / "godot")
        for case in cases:
            with self.subTest(case["name"]):
                shutil.rmtree(self.root / "godot")
                shutil.copytree(pristine / "godot", self.root / "godot")
                self.patch(case["file"], case["op"], case["path"], case.get("value"))
                code, out = run(self.root)
                self.assertEqual(code, 1, out)
                self.assertIn(case["expect"], out)
                if case.get("sole"):  # GD-01/TA-07: the fixture trips its target rule and nothing else
                    m = re.search(r"(\d+) violations", out)
                    self.assertEqual(int(m.group(1)) if m else 0, 1, out)


class Examples(Tree):
    def test_unmapped_example_fails(self) -> None:
        (self.root / "docs/examples/02/new-block-99.json").write_text("{}", encoding="utf-8")
        code, out = run(self.root)
        self.assertEqual(code, 1)
        self.assertIn("02/new-block-99.json: not mapped", out)

    def test_stale_manifest_entry_fails(self) -> None:
        (self.root / "docs/examples/02/2-4-ship-notes-01.json").unlink()
        code, out = run(self.root)
        self.assertEqual(code, 1)
        self.assertIn("which does not exist", out)

    def test_ship_example_is_schema_checked(self) -> None:
        f = self.root / "docs/examples/02/2-4-ship-notes-01.json"
        data = json.loads(f.read_text(encoding="utf-8"))
        data["a_thrust"] = 11
        f.write_text(json.dumps(data), encoding="utf-8")
        code, out = run(self.root)
        self.assertEqual(code, 1)
        self.assertIn("2-4-ship-notes-01.json:/a_thrust", out)

    def test_keyed_autopilot_example_is_schema_checked(self) -> None:
        f = self.root / "docs/examples/05/4-4-parameter-set-in-json-01.json"
        data = json.loads(f.read_text(encoding="utf-8"))
        bad = copy.deepcopy(data)
        bad["ap_dart"]["flight"]["kp_path"] = 50
        f.write_text(json.dumps(bad), encoding="utf-8")
        code, out = run(self.root)
        self.assertEqual(code, 1)
        self.assertIn(":/ap_dart:/flight/kp_path", out)

    def test_meteor_sets_fragment_is_wrapped_and_checked(self) -> None:
        f = self.root / "docs/examples/08/sl-6-meteor-fall-the-moon-almanac-i-21-v1-x-built-before-sl-06.json"
        text = f.read_text(encoding="utf-8")
        with self.assertRaises(ValueError):
            json.loads(text)  # the doc block really is a bare member, not a JSON document
        f.write_text(text.replace('"midnight_pole"', '"equator"'), encoding="utf-8")
        code, out = run(self.root)
        self.assertEqual(code, 1)
        self.assertIn("sl-06.json:/2/anchor", out)

    def test_parse_only_needs_a_reason(self) -> None:
        m = self.root / "tools/doc_example_schemas.json"
        data = json.loads(m.read_text(encoding="utf-8"))
        data["examples"]["05/7-3-opening-books-per-doctrine-data-02.json"].pop("reason")
        m.write_text(json.dumps(data), encoding="utf-8")
        code, out = run(self.root)
        self.assertEqual(code, 1)
        self.assertIn("has no schema and no reason", out)


if __name__ == "__main__":
    unittest.main()


class PadQueueRadius(Tree):
    """R0 B.24 A-125: pad_queue_radius_m minimum = the largest pad_radius_m (50, the pad_radius_m schema maximum)."""

    def test_minimum_matches_the_largest_possible_pad_radius(self) -> None:
        eco = json.loads((REPO / "tools" / "schemas" / "economy.schema.json").read_text(encoding="utf-8"))
        st = json.loads((REPO / "tools" / "schemas" / "structures.schema.json").read_text(encoding="utf-8"))
        pad_max = st["$defs"]["structure"]["properties"]["pad_radius_m"]["maximum"]
        self.assertEqual(eco["properties"]["pad_queue_radius_m"]["minimum"], pad_max)

    def test_below_the_minimum_fails_once(self) -> None:
        self.patch("godot/content/defs/economy.json", "set", ["pad_queue_radius_m"], 49)
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("pad_queue_radius_m", out)
        self.assertIn("1 violations", out)

    def test_at_the_minimum_passes(self) -> None:
        self.patch("godot/content/defs/economy.json", "set", ["pad_queue_radius_m"], 50)
        code, out = run(self.root)
        self.assertEqual(code, 0, out)


class Feat01Defs(Tree):
    """FEAT-01 (08 SL-1, SL-2, SL-3, SL-5): the real defs pass; each negative trips exactly one rule."""

    def setUp(self) -> None:
        super().setUp()
        for name in ("scoring", "wing", "callsigns", "barks", "commander_verbs"):
            shutil.copy(REPO / "godot" / "content" / "defs" / f"{name}.json", self.root / "godot" / "content" / "defs")

    def _edit(self, stem: str, mutate: Any) -> None:
        f = self.root / "godot" / "content" / "defs" / f"{stem}.json"
        data = json.loads(f.read_text(encoding="utf-8"))
        mutate(data)
        f.write_text(json.dumps(data), encoding="utf-8")

    def _expect_sole(self, fragment: str) -> None:
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn(fragment, out)
        self.assertIn("1 violations", out)

    def test_real_files_pass(self) -> None:
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_landing_grade_weights_must_sum_to_one(self) -> None:
        def bump(d: dict) -> None:  # both copies move together, so only the sum rule fires
            d["landing_grade"]["weights"]["v_vert"] = 0.36
            d["landing"]["q_weights"]["v_vert"] = 0.36
        self._edit("scoring", bump)
        self._expect_sole("weights sum to 1.01, must be 1.0")

    def test_lock_break_flip_min_above_max_fails(self) -> None:
        self._edit("projectiles", lambda d: d["projectiles"][0].update(
            {"lock_break_flip_min_m": 600, "lock_break_flip_max_m": 500}))
        self._expect_sole("lock_break_flip_min_m 600 must be <= lock_break_flip_max_m 500")

    def test_landing_grade_must_mirror_the_02_block(self) -> None:
        self._edit("scoring", lambda d: d["landing_grade"]["points"].update({"ace": 49}))
        self._expect_sole("differs from the 02 landing block")

    def test_bark_source_outside_the_table_fails(self) -> None:
        self._edit("barks", lambda d: d["barks"][0].update({"source": "NOPE"}))
        self._expect_sole("NOPE")

    def test_commander_verb_must_stay_candidate(self) -> None:
        self._edit("commander_verbs", lambda d: d["commander_verbs"][0].update({"status": "core"}))
        self._expect_sole("core")

    def test_wing_fuel_gate_out_of_unit_range_fails(self) -> None:
        self._edit("wing", lambda d: d.update({"min_fuel01": 1.5}))
        self._expect_sole("1.5")

    def test_callsign_slot_outside_0_to_7_fails(self) -> None:
        self._edit("callsigns", lambda d: d["callsigns"].update({"8": d["callsigns"]["0"]}))
        self._expect_sole("8")


class QualityTiers(Tree):
    """TA-47 (03 s13, R0 B.9 A-22): the real quality_tiers.json passes; each negative trips exactly one rule."""

    def setUp(self) -> None:
        super().setUp()
        shutil.copy(REPO / "godot" / "content" / "defs" / "quality_tiers.json", self.root / "godot" / "content" / "defs")

    def _tiers(self) -> dict:
        return json.loads((self.root / "godot/content/defs/quality_tiers.json").read_text(encoding="utf-8"))

    def _write(self, data: dict) -> None:
        (self.root / "godot/content/defs/quality_tiers.json").write_text(json.dumps(data), encoding="utf-8")

    def test_real_file_passes(self) -> None:
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_missing_high_tier_fails_once(self) -> None:
        data = self._tiers()
        data["quality_tiers"] = data["quality_tiers"][:2]
        self._write(data)
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("exactly one entry each for LOW, MEDIUM, HIGH", out)
        # minItems 3 (schema) and the cross-file tier set both fire on a two-entry list: two rules, no others.
        self.assertIn("2 items < minItems 3", out)
        self.assertIn("2 violations", out)

    def test_id_must_match_tier_name_fails_once(self) -> None:
        data = self._tiers()
        data["quality_tiers"][1]["id"] = "mid"
        self._write(data)
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("must be 'medium' for tier MEDIUM", out)
        self.assertIn("1 violations", out)

    def test_msaa_outside_enum_fails_once(self) -> None:
        data = self._tiers()
        data["quality_tiers"][2]["msaa_samples"] = 3
        self._write(data)
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)


class Ap47Harvester(Tree):
    """AI-47 (R0 B.29 A-144, brains/MODULE.md HV5): ap_harvester requires follow; the negative trips exactly one rule."""

    def _edit_harvester(self, mutate: Any) -> None:
        f = self.root / "godot" / "content" / "defs" / "autopilots.json"
        data = json.loads(f.read_text(encoding="utf-8"))
        ap = [a for a in data["autopilots"] if a["id"] == "ap_harvester"][0]
        mutate(ap)
        f.write_text(json.dumps(data), encoding="utf-8")

    def test_harvester_without_follow_fails(self) -> None:
        self._edit_harvester(lambda ap: ap.pop("follow"))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn('got "ap_harvester"', out)   # schemalite reports the anyOf branch, not the key


class Ap18Crawler(Tree):
    """AI-18 (R0 B.29 A-145, brains/MODULE.md CR5): ap_crawler requires follow; the negative trips exactly one rule."""

    def _edit_crawler(self, mutate: Any) -> None:
        f = self.root / "godot" / "content" / "defs" / "autopilots.json"
        data = json.loads(f.read_text(encoding="utf-8"))
        ap = [a for a in data["autopilots"] if a["id"] == "ap_crawler"][0]
        mutate(ap)
        f.write_text(json.dumps(data), encoding="utf-8")

    def test_crawler_without_follow_fails(self) -> None:
        self._edit_crawler(lambda ap: ap.pop("follow"))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn("missing required key 'follow'", out)

    def _siege(self, **kw: Any) -> None:
        self._edit_crawler(lambda ap: ap["siege"].update(kw))

    def test_the_shipped_crawler_with_the_siege_block_passes(self) -> None:
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_crawler_without_siege_fails(self) -> None:
        self._edit_crawler(lambda ap: ap.pop("siege"))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)

    def test_a_siege_block_missing_one_key_fails(self) -> None:
        self._edit_crawler(lambda ap: ap["siege"].pop("relocate_tries"))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn("relocate_tries", out)

    def test_spot_min_not_below_spot_max_fails(self) -> None:
        self._siege(spot_min_m=1150)
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn("must be < spot_max_m", out)

    def test_solve_tol_above_loft_tol_fails(self) -> None:
        self._siege(solve_tol_m=20)
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn("must be <= loft_tol_m", out)

    def test_the_band_outside_the_weapon_range_fails(self) -> None:
        self._siege(spot_max_m=1300)
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn("must lie inside the weapon's", out)


class B30Capture(Tree):
    """GD-23 (R0 B.30 A-148): capture_s / contest_radius_m come as a pair on a structure with a pad; each negative trips exactly one rule."""

    def setUp(self) -> None:
        super().setUp()
        shutil.copy(REPO / "godot" / "content" / "defs" / "structures.json", self.root / "godot" / "content" / "defs")

    def _edit_relay(self, mutate: Any) -> None:
        f = self.root / "godot" / "content" / "defs" / "structures.json"
        data = json.loads(f.read_text(encoding="utf-8"))
        mutate([x for x in data["structures"] if x["id"] == "relay_station"][0])
        f.write_text(json.dumps(data), encoding="utf-8")

    def test_the_shipped_relay_station_passes(self) -> None:
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_capture_s_without_contest_radius_fails(self) -> None:
        self._edit_relay(lambda s: s.pop("contest_radius_m"))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn("required as a pair", out)

    def test_a_capturable_structure_without_a_pad_fails(self) -> None:
        self._edit_relay(lambda s: s.update({"pads": 0}))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn("needs pads >= 1", out)


class B31Barrel(Tree):
    """CONTENT-5 (R0 B.31 A-151): the real ground_units.json passes; each negative trips exactly one rule."""

    def setUp(self) -> None:
        super().setUp()
        shutil.copy(REPO / "godot" / "content" / "defs" / "ground_units.json", self.root / "godot" / "content" / "defs")

    def _edit_unit(self, unit_id: str, mutate: Any) -> None:
        f = self.root / "godot" / "content" / "defs" / "ground_units.json"
        data = json.loads(f.read_text(encoding="utf-8"))
        mutate([x for x in data["ground_units"] if x["id"] == unit_id][0])
        f.write_text(json.dumps(data), encoding="utf-8")

    def test_the_shipped_units_pass(self) -> None:
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_barrel_min_above_max_fails(self) -> None:
        self._edit_unit("siege_crawler", lambda u: u.update({"barrel_min_deg": 50}))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn("must be <= barrel_max_deg", out)

    def test_barrel_key_on_a_weaponless_unit_fails(self) -> None:
        self._edit_unit("harvester", lambda u: u.update({"barrel_slew_dps": 10}))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("1 violations", out)
        self.assertIn("need a weapon", out)


SCREENS_REAL = REPO / "godot" / "content" / "ui" / "screens.json"


class Art20Icons(Tree):
    """ART-20: content/ui/icons.json has a schema and no dangling icon id."""
    MAP = REPO / "godot" / "content" / "ui" / "icons.json"
    ATLAS = REPO / "godot" / "assets" / "ui" / "icons_atlas.json"

    def _put(self, rel: str, text: str) -> None:
        f = self.root / rel
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(text, encoding="utf-8")

    def _install(self, mutate: Any = None) -> None:
        data = json.loads(self.MAP.read_text(encoding="utf-8"))
        if mutate:
            mutate(data)
        self._put(validate_content.ICONS_JSON, json.dumps(data))
        self._put(validate_content.ICON_ATLAS_JSON, self.ATLAS.read_text(encoding="utf-8"))

    def test_shipped_icons_json_passes(self) -> None:
        self._install()
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_dangling_icon_id_fails(self) -> None:
        self._install(lambda d: d["resource"].update({"ore": "ico_res_nope"}))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("dangling icon id 'ico_res_nope'", out)

    def test_dangling_id_in_the_team_array_fails(self) -> None:
        self._install(lambda d: d["team_shape"].__setitem__(3, "ico_team_gone"))
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("/team_shape/3", out)

    def test_schema_violations_fail(self) -> None:
        for mutate in (lambda d: d.pop("_doc"), lambda d: d.update({"bogus": {}}), lambda d: d["alert"].update({"0": "core"}),
                       lambda d: d.update({"team_shape": d["team_shape"][:7]})):
            self._install(mutate)
            code, out = run(self.root)
            self.assertEqual(code, 1, out)


class Ta75DuplicateKeysAndScreens(Tree):
    """TA-75: a duplicate object key in any content JSON fails; screens.json has a schema."""

    def _put(self, rel: str, text: str) -> None:
        f = self.root / rel
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(text, encoding="utf-8")

    def test_shipped_screens_json_passes(self) -> None:
        self._put("godot/content/ui/screens.json", SCREENS_REAL.read_text(encoding="utf-8"))
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_duplicate_key_in_a_def_file_fails(self) -> None:
        f = self.root / "godot" / "content" / "defs" / "rules.json"
        text = f.read_text(encoding="utf-8")
        f.write_text(text.replace("{", '{"gravity": 1, "gravity": 2,', 1), encoding="utf-8")
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("duplicate object key 'gravity'", out)

    def test_duplicate_key_in_a_ui_and_a_locale_file_fails(self) -> None:
        self._put("godot/content/ui/hud.json", '{"a": 1, "a": 1}')
        self._put("godot/content/locale/en.json", '{"k": {"x": "1", "x": "2"}}')
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("godot/content/ui/hud.json: invalid JSON: duplicate object key 'a'", out)
        self.assertIn("godot/content/locale/en.json: invalid JSON: duplicate object key 'x'", out)

    def test_distinct_keys_in_sibling_objects_are_fine(self) -> None:
        self._put("godot/content/ui/hud.json", '{"a": {"x": 1}, "b": {"x": 2}}')
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_screens_unnormalised_weights_pass(self) -> None:
        data = json.loads(SCREENS_REAL.read_text(encoding="utf-8"))
        data.update({"loading_map_weight": 2, "loading_prewarm_weight": 1, "loading_ready_weight": 1})
        self._put("godot/content/ui/screens.json", json.dumps(data))
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_screens_unknown_missing_and_low_gap_factor_fail(self) -> None:
        good = json.loads(SCREENS_REAL.read_text(encoding="utf-8"))
        for label, mutate, needle in (
            ("unknown", lambda d: d.update({"bogus": 1}), "bogus"),
            ("missing", lambda d: d.pop("focus_gap_factor"), "focus_gap_factor"),
            ("low", lambda d: d.update({"focus_gap_factor": 1}), "focus_gap_factor"),
            ("zero weights", lambda d: d.update({"loading_map_weight": 0, "loading_prewarm_weight": 0, "loading_ready_weight": 0}), "total > 0"),
        ):
            data = copy.deepcopy(good)
            mutate(data)
            self._put("godot/content/ui/screens.json", json.dumps(data))
            code, out = run(self.root)
            self.assertEqual(code, 1, f"{label}: {out}")
            self.assertIn(needle, out, label)
