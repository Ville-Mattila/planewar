# sim/view - MODULE.md

Contract for the read side of the sim: `SimView`, `LocalSimView`, `TeamStateView`, `PlayerStateView` (PM-08; R0 B.35 A-170, the
B.9 A-21 / B.28 A-143 split applied to `sim/MODULE.md` at 300 / 300 lines after GD-57). The "Public API" block below was moved
verbatim from `sim/MODULE.md`: no signature, comment, ordinal or invariant changed. The four `.gd` files stay in `godot/src/sim/`;
this directory holds only this file. A change to "Public API" is a contract change: contract tests first, same PR (ADR-11);
`tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | The accessor list through which presentation, `ui`, `campaign`, `net` and `sim_ai` read the world (01 s9.4, 03 s15.4), its local implementation's declaration, and the two reused state views. |
| Lane owner tier, May depend on, Must never touch, Autoloads used | As `sim/MODULE.md`: same lane, same rules (`core`, `content` only; no Nodes, `await`, signals, `Thread`). The D1 list of `sim` types other lanes may name stays in `sim/MODULE.md`. |
| Status | Split out by PM-08 (2026-12-01). History of each accessor: the trailing comments below and the `sim/MODULE.md` Status row. |

## Public API

The `# owns:` line makes `tools/gen_module_api.py --check` compare the four files with this file and not with `sim/MODULE.md`
(A-170). "enum below" in a trailing comment means `sim/MODULE.md` "Enumerations", which stays there (A-21).

```gdscript
# owns: godot/src/sim/sim_view.gd, godot/src/sim/local_sim_view.gd, godot/src/sim/team_state_view.gd, godot/src/sim/player_state_view.gd
class_name SimView extends RefCounted                                        # LocalSimView (direct arrays) and NetSimView (replicated) implement it
func alive(id: int) -> bool                                                  # 01 s9.4 accessors from here ...
func pos(id: int) -> Vector3;  func vel(id: int) -> Vector3;  func basis(id: int) -> Basis
func def_id(id: int) -> int;  func owner(id: int) -> int;  func team(id: int) -> int   # live projectile id: ProjectileDef id, shooter owner/team at spawn (A-133)
func hp01(id: int) -> float;  func fuel01(id: int) -> float;  func ammo(id: int) -> int;  func bombs(id: int) -> int
func control_state(id: int) -> int                                           # Control state enum below
func possessor(id: int) -> int                                               # player slot or -1
func ids_in_cell(cell: int) -> PackedInt32Array;  func ids_near(p: Vector3, radius: float, mask: int) -> PackedInt32Array
func stockpile(team: int) -> Vector3                                         # ore, ice, power_ratio
func visible_to(team: int, id: int) -> bool                                  # ... to here
func tick() -> int
func visible_ids(team: int) -> PackedInt32Array;  func visible_enemy_ships(team: int, out: PackedInt32Array) -> int   # visible_ids allocates; walks every live slot. enemy ships: vision/MODULE.md V10 (TA-63)
func ships() -> PackedInt32Array;  func structures() -> PackedInt32Array;  func wrecks() -> PackedInt32Array   # (03) live-slot lists
func flags(id: int) -> int;  func radius(id: int) -> float;  func def_kind(id: int) -> int      # (03); projectile id: radius_m, def_kind -1 (A-133)
func cargo(id: int) -> float;  func cargo_kind(id: int) -> int;  func link(id: int) -> int                       # (03)
func boost_state(id: int) -> int;  func boost_cooldown01(id: int) -> float;  func flip_cooldown01(id: int) -> float;  func rockets(id: int) -> int   # boost_cooldown01 GD-46: share to run, 1 boosting / just used, 0 ready
func dock_state(id: int) -> int                                              # Dock state enum below
func service_progress(id: int) -> Vector3                                    # fuel, ammo, repair 0..1
func service_state(id: int) -> int                                           # Service state enum below
func pad_queue(pad: int) -> PackedInt32Array;  func pad_occupant(pad: int) -> int;  func nearest_friendly_pad(id: int) -> int
func order_head(id: int) -> OrderSpec                                        # = standing order
func order_issuer(id: int) -> int;  func pending_order(id: int) -> OrderSpec
func incoming_rockets(id: int) -> int;  func projectiles_near(p: Vector3, r: float, team_mask: int) -> PackedInt32Array
func overlay(id: int) -> int                                                 # (TA-59) the replicated overlay byte, ControlMachine.Overlay; 0 for a dead id
func ai_tag(id: int) -> int;  func field_remaining(node: int) -> int;  func path_grid_version(face: int) -> int
func stockpile_cap(team: int) -> Vector2i;  func power_balance(team: int) -> Vector2;  func unit_count(player: int) -> int
func supply01(id: int) -> float;  func shield01(id: int) -> float            # tower ammo / ammo_pool, 0 otherwise (GD-18); dome charge / cap, 0 none / down, -1 no data (GD-38, sim/combat SH11)
func production_queue(factory: int) -> PackedInt32Array;  func production_progress01(factory: int) -> float;  func wreck_ore(id: int) -> float;  func wreck_life_s(id: int) -> float   # wreck_ore: a live wreck's remaining Ore (hp), 0 otherwise, -1 no data (GD-41, A-108); wreck_life_s: remaining seconds of a live wreck (W4), 0 otherwise, -1 no data (R0 A-186.2; needs net: NetSimView inherits -1 until a codec carries the wreck age)
func tech_available(team: int, def_id: int) -> bool;  func auto_replenish_target(player: int, def_id: int) -> int
func player_score(slot: int) -> Vector2i                                     # pilot, commander (banked == total; no banking); GD-27 `ScoreKeeper` (sim/scoring/MODULE.md); match_result(): the 02 s17.1 result fields
func landing_grade_last(id: int) -> int;  func barrel_elevation(id: int) -> float   # LandingGrade.Grade; GD-50: ground barrel radians above the horizontal (0.0 none / dead / not received; R0 B.31 A-152)
func team_state(team: int) -> TeamStateView;  func player_state(slot: int) -> PlayerStateView;  func team_owed(team: int) -> Vector2   # (03) reused per-slot views, refilled on call (S3); GD-57 (R0 B.34 A-169) team_owed: x Ore, y Ice the sim will still charge for the team's QUEUED sites (B7) and unstarted queue items (P2) at the charging slot's Doctrine; ZERO for an invalid team and on the base view; NetSimView ZERO with field_unknown true (never replicated); not called by the tick
func terrain_height(dir: Vector3) -> float                                   # (03) convenience over Terrain
func match_arc() -> int;  func match_phase() -> int;  func match_clock_s() -> float
func read_poses(ids: PackedInt32Array, pos: PackedVector3Array, rot: PackedVector4Array) -> int   # R0 B.11 A-56: pos[i], rot[i] = quaternion (x, y, z, w) of basis(ids[i]); dead -> ZERO / identity; caller pre-sizes (S3); returns alive count
class_name LocalSimView extends SimView   # (TA-18) SimWorld.view(). NetSimView: non-replicated fields = def default + `unknown` (04 s5.6); sample(render_tick: float)

class_name TeamStateView extends RefCounted                                  # sim/team_state_view.gd (R0 B.8 A-8): read-only view of 03 s3.2 `TeamState`; wire form 04 TEAM_STATE 0x85
var team: int; var unknown: bool                                             # unknown: NetSimView only, true when no TEAM_STATE for this team (other teams)
var ore: int; var ice: int; var ore_cap: int; var ice_cap: int               # team pool and stockpile cap (B.1 storage_ore/ice summed)
var power_supply: float; var power_demand: float
var unit_cap: int; var structure_cap: int                                    # per player, from MatchRules.caps
var members: PackedInt32Array                                                # player slots on the team; per-player counts via player_state(slot)
var eliminated: bool; var flags: int                                         # eliminated = no Core left on the team
const CORE_EXPOSURE := 1; const LOW_POWER := 2; const CORE_SHIELD_UP := 4; const SPEND_LOCK_ACTIVE := 8   # flags bits, 04 0x85 order; LOCK = Build.lock_applies for a member (GD-47)
class_name PlayerStateView extends RefCounted                                # sim/player_state_view.gd (R0 B.8 A-8): read-only view of 03 s3.2 `PlayerState`
var slot: int; var team: int; var kind: int; var unknown: bool              # kind = PlayerKind; unknown as above (TEAM_DETAIL players / PLAYER_STATUS not received)
var doctrine: StringName; var possessed: int                                 # possessed = EntityId or 0
var commander_rights: bool; var eliminated: bool                             # eliminated = own Core lost (02 s12.1); rights false once eliminated
var connected: bool; var disconnect_tick: int                                # disconnect_tick -1 while connected; bots are always connected
var adjutant_profile: int; var adjutant_toggles: int                         # profile -1 off, else SET_ADJUTANT profile (0 assist, 1 caretaker, 2 economy); toggles bit0..3
var unit_count: int; var structure_count: int                                # counted against unit_cap / structure_cap
var early_spend_left_ore: int                                                # -1 = lock over / alone on the team (NetSimView also: not own team); else max(0, early_share_ore + delivered - spent) (LocalSimView: GD-47, Build.early_spend_left)
```

## Invariants

None of its own. S3 (`view()` reads are valid until the next `step()`; no allocation on read except list getters), S14 and every
other S-rule are in `sim/MODULE.md` "Invariants" and bind these classes unchanged. `NetSimView` is `net/client/MODULE.md`; the
accessor -> wire source table is 04 s3.7 (R0 B.23 A-116).

## Appending an accessor

A new public function on `SimView` is an append (10 s4.1): the TEST-02 contract clause first, then the signature at the end of
the `SimView` list above, the base default in `sim_view.gd`, `LocalSimView`, and a 04 s3.7 row with `NetSimView`'s answer.

## Test entry points

`godot/test/unit/sim/contract/test_simview_contract.gd` (TEST-02: one clause list run against every view through
`godot/test/unit/sim/contract/factories/`), `godot/test/unit/sim/test_local_sim_view.gd`,
`godot/test/unit/sim/test_local_view_spend_lock.gd`, `godot/test/unit/net/test_net_sim_view.gd`,
`tools/tests/test_gen_module_api.py` (`test_nested_contract_owns_parent_files`: the `# owns:` line).
