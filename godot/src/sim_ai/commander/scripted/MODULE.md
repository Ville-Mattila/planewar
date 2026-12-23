# sim_ai/commander/scripted - MODULE.md

Contract for the campaign bot scripts (05 s7.10, AI-34). Sub-module of `sim_ai/commander` (R0 B.9 A-21 split pattern): the
six files sit in `commander/` and are documented here. Allowed deps and rules are `commander/MODULE.md`'s. A change to
"Public API" or "Invariants" is a contract change (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines.

| Field | Value |
|---|---|
| Responsibility | Run a `build_orders.json` entry with `mode` as an extra command source of a Commander bot slot: `wave`, `ping` and tagged `order` steps (the other steps are the s7.3 grammar run by `OpeningBook`). |
| Lane owner tier | Opus (Commander); Sonnet for recipes against this file |
| Status | implemented (AI-34). Scripts: `godot/content/defs/build_orders.json` (`m05_marrow_dusk`); cross-file rules in `tools/validate_content.py` (`check_script_keys`, `check_mission_scripts`, `check_ping_names`). |

## Public API

```gdscript
# owns: godot/src/sim_ai/commander/script_place.gd, godot/src/sim_ai/commander/script_step.gd
# owns: godot/src/sim_ai/commander/script_slot.gd, godot/src/sim_ai/commander/scripted_director.gd
# owns: godot/src/sim_ai/commander/script_route.gd, godot/src/sim_ai/commander/script_marks.gd
class_name ScriptPlace extends RefCounted          # `tag:<name>`, `enemy_start` or an s7.3 location token
const TAG_PREFIX: String;  const ENEMY_START: String
var tag: StringName;  var enemy_start: bool;  var token: SiteToken;  var written: String   # the script's text
static func parse(text: String) -> ScriptPlace     # null outside the grammar

class_name ScriptStep extends RefCounted           # payload of a WAVE / TASK / PING step (compiled by OpeningBook)
var kind: int;  var defs: PackedInt32Array;  var counts: PackedInt32Array;  var target: ScriptPlace;  var route: Array[ScriptPlace]
var order_kind: int;  var escort_mode: int;  var escort_slot: int;  var focus: ScriptPlace;  var ping: StringName
static func needed_for_order(s: Dictionary) -> bool            # false: the plain s7.3 `order move`
static func read(s: Dictionary, do_kind: int, c: ContentSet, units: Dictionary, where: String, errors: Array[String]) -> ScriptStep

class_name ScriptSlot extends RefCounted           # one bot slot's script, run and held units (S4: `write` / `read`)
var slot: int;  var book: OpeningBook;  var run: BookRun;  var held: PackedInt32Array;  var wave: PackedInt32Array
func _init(bot_slot: int, script: OpeningBook) -> void
func reset() -> void;  func write(b: StreamPeerBuffer) -> void;  func read(b: StreamPeerBuffer) -> bool

class_name ScriptRoute extends RefCounted          # arrival test of a route leg (`order_rules.json` arrival radii)
var ship_m: float;  var ground_m: float
func _init(ship_radius_m: float, ground_radius_m: float) -> void;  static func from_content(c: ContentSet) -> ScriptRoute
static func arc_m(from: Vector3, to: Vector3) -> float
func farthest_m(v: SimView, ids: PackedInt32Array, to: Vector3) -> float
func limit_s(v: SimView, ids: PackedInt32Array, length_m: float, p: BookParams) -> float   # a leg's flight limit
func arrived(v: SimView, ids: PackedInt32Array, point: Vector3) -> bool        # any member within its radius (ground distance)

class_name ScriptMarks extends RefCounted          # the mission tags and undrained pings (S4: `write` / `read`)
var pings: Array[Dictionary]
func set_tag(tag: StringName, id: int, dir: Vector3) -> void;  func id_of(tag: StringName) -> int;  func dir_of(tag: StringName) -> Vector3
func write(b: StreamPeerBuffer) -> void;  func read(b: StreamPeerBuffer) -> bool

class_name ScriptedDirector extends RefCounted     # one per session, on `CommanderBrain.director`
var st_waves: int;  var st_tasks: int;  var st_pings: int
func _init(params: BookParams, sites: MapSites, tick_hz: int, route: ScriptRoute) -> void
func add_script(script: OpeningBook) -> void;  func bind_script(slot: int, script_id: StringName) -> bool
func set_tag(tag: StringName, id: int, dir: Vector3) -> void   # a mission entity (id 0: a location only)
func has_scripts() -> bool;  func slot_of(slot: int) -> ScriptSlot;  func drain_pings() -> Array[Dictionary]   # {slot, ping, dir}
func think(slot: int, tick: int, view: SimView, perc: Perception, host: CommanderHost, ctx: BookContext, budget: int) -> void
func act(step: ScriptStep, host: CommanderHost) -> int         # an OpeningBook.Out
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool
```

## Invariants

- SD1: a script is a `build_orders.json` entry with `mode` (`doctrine` null or absent, `reactive` set); it is never drawn as
  a doctrine's book. `replace` runs no opening book (the slot's `BookRun` is an empty finished one); `prepend` runs the
  script to its end, then the doctrine book. `reactive: false` keeps economy, production and military off for the whole
  match; with `replace` and `reactive: true` they run from the first think beside the script. A script has no
  `book_end_s` hand-over; OB3's `stall_s` skip applies.
- SD2: every command goes through `CommanderHost.submit` (governor, tier cap); a script never possesses. Within a think it
  runs before the book, on the same cap. A step's commands count against `cmds_per_think`; a ping is no command.
- SD3 (no cheating): a tagged entity is targeted by id only while the bot's team owns or knows it, else the order goes to
  the tag's mission position. Placement data (`set_tag`) is the mission's, never read from the sim.
- SD4: a wave is exact: it goes out only when every class has its count free (one ORDER of <= 32 ids per leg). A unit is
  free when own, not POSSESSED, not in a squad, not held, not flying home and not under another player's order inside the
  lock. Undocked units first. A `route` is flown leg by leg: one MOVE per point, then the ATTACK, none queued. The sim
  completes no MOVE, so the next leg goes out once any member is within the arrival radius of `order_rules.json` (150 m
  ships, 40 m ground; ground distance to the leg point). Flight time is outside `stall_s`: a leg no member reaches within min(`leg_timeout_s`, `leg_slack_s` + `leg_factor` x
  length / slowest live member's cruise speed) of game time from its ORDER (`BookRun.wait_tick`) is skipped with one
  `Log.warn` naming script, slot, step, leg and place; length is from the route point before it, for the first leg from the
  farthest member at issue (kept in `BookRun.rejects`, unused by a wave, so no new saved field). Then the wave goes on to the next leg or the ATTACK. Also, the step's `when` and
  `skip_if_have` are not re-read after the first leg, and later steps wait for the ATTACK. `BookRun.issued` = legs sent,
  `BookRun.cand_k` = legs passed (all three S4). A member that dies, is possessed, takes another player's order or is flying
  home leaves the wave and the reservation; the others fly on; an empty wave fails the step.
- SD5: units a script ordered are `held` while alive with an order and not possessed or ordered by another player:
  `MilitaryManager.reserved` keeps squads off them and no later step takes them again.
- SD6 (S4): `CommanderBrain.serialize` writes FORMAT 5 (FORMAT 4 plus the director section) only when a script is bound,
  else FORMAT 4 bytes are unchanged. The director section holds the slots, the mission tags (entity ids come from the
  original spawn; a load spawns nothing) and the undrained pings. Scripts and assignments are session configuration:
  `set_bot_script` before `SimWorld.deserialize` (no `set_tag` needed); bytes naming other assignments are refused.
- SD7: tags are a content error in `validate_content.py`: every `bots[].script` names a script, and each `tag:` it uses is
  a `tag` under the mission's `rules.start_kit` (interim: a real mission field for placed entities is an Architect
  question). `m05_marrow_dusk` is the only script id 02 names; the M2 and M3 scripts belong to GD-30, the M4a, M4b, M6 and
  M8 scripts to GD-31 (script orders have no HARVEST_HERE, which the M6 convoy may need).

## Session use

`AiSession.make` compiles the scripts into `director`; the bootstrap then calls `AiDriver.set_bot_script(slot, id)` (05
s1.3; also before a load), `director.set_tag` per entity a new match places (a load restores the tags), and each tick (or
less often) `director.drain_pings` to relay as quick pings.

## Test entry points

`godot/test/unit/sim_ai/commander/test_scripted_director.gd` (grammar, SD1-SD6), `godot/test/sim/ai/test_sc50_scripted_director_wave.gd` (SC-50), `godot/test/sim/ai/test_sc50_route_leg_timeout.gd` (SD4 flight clock), `tools/tests/test_validate_content.py` `CampaignScripts` (SD7).

## Perf

05 s10 Commander row: a script step is at most one pass over the team's own list per unit picked (<= 32) with a squad
scan, only on the thinks a `wave` or `order` step is due; a waiting wave costs the same pass once per think, a wave on its
route one distance test over its <= 32 members per think. No per-tick work.
