# sim/build - MODULE.md

Contract for `godot/src/sim/build/**`: placement validation of 02 s6.2 and 03 s3.6 (TA-19; R0 C2-12; A-21 split of
`sim/MODULE.md`, which keeps the frozen `Build.Reject` ordinals) and the construction sites of 02 s6.3. A change to "Public API" or
"Invariants" is a contract change: contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines.

| Field | Value |
|---|---|
| Responsibility | `Build.can_place` with the 13 reasons in `Reject` order (first failure wins), footprint generation across cube edges and corners, the build grid (occupancy, resource nodes, slope cache), site creation by `place` / `stamp`, and `Construction` (queued sites, construction slots, payment when assembly starts, progress and HP, completion, cancel refunds). Not here: the pools and the payment rules (`Economy`, sim/economy/), Vision (TA-37). |
| Lane owner tier | Sonnet (Opus review) |
| May depend on | `core`, `content`, `sim` (incl. `sim/world/`: `WorldDefs`, `PlayerTable`, `TeamStats`) |
| Must never touch | Nodes, `net`, `presentation`, `ui`, `sim_ai`; no `await`, signals, `Thread`, autoloads |
| Autoloads used | None |
| Status | implemented (2026-10-14); composed into `SimWorld` by `EconomyHub` (TA-19): `BUILD` -> `can_place` -> `place` -> `Construction.enrol`, state in the "economy" section (format 7) |

## Public API

```gdscript
class_name Build extends RefCounted
enum Reject { OK, ELIMINATED, PREREQ, CAP, OCCUPIED, SLOPE, NODE, NOT_VISIBLE, ENEMY_RADIUS, NO_RADIUS,
              NO_PRESENCE, SPACING, FUNDS, SPEND_LOCKED }                    # 0-13 frozen (sim/MODULE.md Enumerations)
func can_place(player: int, def_id: int, cell: int, rotation: int) -> Build.Reject   # the one placement validator (03 s3.6)
func place(player: int, def_id: int, cell: int, rotation: int) -> int        # site EntityId or 0; reserves the footprint, no payment
func stamp(player: int, def_id: int, cell: int, rotation: int, finished: bool) -> int   # unvalidated `place` (finished: the start kit); 0 when the store is full ; possessable per its def (GD-64)
func release_site(s: int) -> void                                            # frees the footprint of structure slot `s` (death / cancelled site)
func lock_blocks(player: int, cost_ore: int) -> bool                         # early share lock (02 s6.4, C3-08): the one definition, used by can_place and Economy.try_pay
func lock_applies(player: int) -> bool;  func early_spend_left(player: int) -> int                  # GD-47: lock window open and 2+ active teammates; left = max(0, early_share_ore + delivered - spent), -1 when not applying (SimView reads)
func footprint_cells(def_id: int, cell: int, rotation: int) -> PackedInt32Array      # (03) crosses cube edges via neighbour_cell
func _init(defs: WorldDefs, store: EntityStore, players: PlayerTable, terrain: Terrain, rules: MatchRules, grid_n: int = Sphere.GRID_BUILD)
func set_clock(tick: int) -> void                                            # early share lock reads it
func write_state(buf: StreamPeerBuffer) -> void;  func read_state(buf: StreamPeerBuffer) -> bool   # (TA-21, TA-19) S4: ledgers, clock, placed rotations, grid flags
var grid: BuildGrid;  var spent_ore: PackedInt32Array;  var delivered_ore: PackedInt32Array;  var rot: PackedByteArray   # ledgers per player slot (Economy writes them); rot per entity slot
    # thresholds come from economy.json (ADR-09): build_max_slope_deg, outpost_presence_radius_m, outpost_spacing_friendly_m / _enemy_m, site_hp_fraction
class_name BuildGrid extends RefCounted                                      # 6 x n x n flag bytes + lazy slope bytes (0.5 degree steps)
func write_state(buf: StreamPeerBuffer) -> void;  func read_state(buf: StreamPeerBuffer) -> bool   # (TA-21) the non-zero flag bytes as (sorted cells, flags), O(occupied); the slope cache refills from Terrain
const OCCUPIED: int;  const NODE: int;  const COLD_TRAP: int
func cell_count() -> int;  func flags_of(cell: int) -> int;  func occupy(cells: PackedInt32Array) -> void;  func release(cells: PackedInt32Array) -> void
# mark_node is idempotent; `SimWorld.load_map` marks the map's Cold Trap cells (GD-61), hosts need not
func mark_node(cell: int, cold_trap: bool) -> void;  func slope_deg(cell: int) -> float;  func set_slope_deg(cell: int, deg: float) -> void
class_name Construction extends RefCounted                                   # (TA-19) sites of 02 s6.3; progress in the entity's `timer_a`
enum State { NONE, QUEUED, ASSEMBLING }
func _init(store: EntityStore, players: PlayerTable, defs: WorldDefs, events: SimEvents, economy: Economy, build: Build)
var state: PackedByteArray;  var paid_ore: PackedInt32Array;  var paid_ice: PackedInt32Array;  var waiting: PackedByteArray;  var applier: CommandApplier   # per entity slot
func slot_limit(outposts_alive: int) -> int;  func enrol(s: int) -> void;  func is_site(s: int) -> bool;  func progress01(s: int) -> float;  func owed_by_team(team: int) -> Vector2i   # GD-57: Ore / Ice the team's QUEUED sites will be charged (B7), per owner Doctrine; O(live sites) over a derived slot list (rebuilt by `read_state`, no FORMAT change), never on the tick
func cancel(s: int) -> int;  func forget(s: int) -> void;  func step(_t: int, dt: float) -> void   # cancel: refund by state, deferred free; returns Ore refunded
func write_state(buf: StreamPeerBuffer) -> void;  func read_state(buf: StreamPeerBuffer) -> bool
class_name BuildFootprint extends RefCounted                                 # centre-anchored w x h rectangle, rotation 0-3, generated by neighbour_cell stepping
var crossed: bool
func cells(anchor: int, w: int, h: int, rotation: int) -> PackedInt32Array;  func centre_dir() -> Vector3
```

## Invariants

- B1 `can_place` returns the first failing reason in enum order; unknown / unbuildable def, bad cell or rotation, or unmet team-wide alive prerequisite is PREREQ.
- B2 A footprint is `w x h` unique cells (fewer only at a cube corner, where one quadrant does not exist); anchor = centre cell (steps back floor(w/2), floor(h/2)).
- B3 Outpost: no radius rule; needs a friendly, undocked unit within 300 m (NO_PRESENCE), >= 800 m from friendly and >= 1,500 m from enemy Cores / Outposts incl. sites (SPACING). Every other structure needs the centre inside a finished friendly build radius (NO_RADIUS); any footprint centre inside a finished enemy build radius is ENEMY_RADIUS first.
- B4 NOT_VISIBLE (checked before ENEMY_RADIUS, so fog never leaks enemy structures): centre within the sensor radius of a finished friendly entity (3D distance). Vision (TA-37) is an entity-mask pass with datum occlusion, not a ground-point query, so the stand-in stays.
- B5 Early share lock: team of >= 2 players, tick < `early_share_lock_s * tick_hz`, `spent_ore + cost_ore > early_share_ore + delivered_ore` is SPEND_LOCKED.
- B6 Pure given (store, grid, players, clock): no RNG; the only allocation after `_init` is `place`'s entity slot.
- B7 Construction slots per player: `construction_slots_base` + finished Outposts, at most `construction_slots_max`; sites start in placement order (`spawn_tick`, then slot). Payment is the full cost when assembly starts; a site that cannot pay (Ore, Ice, early share lock) stays QUEUED with one alert per wait. Assembly time ignores power. Site HP is `hp x max(site_hp_fraction, progress)`; a destroyed site leaves no wreck and no refund.
- B8 Cancel (S12 rights are the validator's): a QUEUED site refunds `cancel_refund_queued` and an ASSEMBLING one `cancel_refund_assembly` of what it paid; the spent-Ore ledger falls by the Ore refunded. The footprint is freed with the deferred death (`EconomyHub.on_death`), never earlier.
- B9 The grid is saved sparsely (sorted occupied cells); `read_state` refuses unsorted, out-of-range or zero entries.
- B10 (BUG-3) A structure stands on the terrain: `stamp` / `place` set `pos = c * (PLANET_RADIUS + Terrain.height_at(c))`, `c` = `BuildFootprint.centre_dir()` (03 s7.6 `surface_point` at the footprint centre; the renderer flattens the footprint to it), `up` = `c` (radial, the flatten plane, so the pad plane of Collision / Docking is level). R0 B.33 A-157: radial `up` is the one rule for every structure; `MapRelays` (GD-52) follows it. `can_place`'s 3-D checks (B3 presence, B4 sensor discs) measure from that same point. On the flat datum the placement is bit-identical to the datum radius. `spawn_start_kit` puts its ground unit on the terrain too.

## Test entry points

`godot/test/unit/sim/build/test_build.gd`: every Reject (PREREQ is team-wide, alive and finished: GD-16), cross-edge and corner footprints, Outpost presence and spacing, rotation, determinism, `place`. `godot/test/unit/sim/build/test_construction.gd`: B7-B9, S12 on real sites, S4 mid-construction. `godot/test/unit/sim/build/test_build_terrain.gd`: B10 on cradle (stamp / place / can_place site point, Outpost presence on terrain, flat datum unchanged); `godot/test/sim/structures/test_structures_on_terrain.gd` and `godot/test/sim/ai/test_bug3_cradle_cycle.gd`: the start kit on cradle's ground, Refinery reach, the mine-deliver cycle, S4 on terrain.
