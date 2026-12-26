# presentation - MODULE.md

Contract for `godot/src/presentation/**` except `planet/` (which has its own MODULE.md, R0 B.9 A-21). Entity views,
MultiMesh pools, pooled effects and the unit material cache (03 s7.9-7.10, s10; R0 C1-07, C1-17; 07 s3-s6;
TA-26, ART-03). A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR (ADR-11);
`tools/gen_module_api.py --check` must pass.

| Field | Value |
|---|---|
| Responsibility | Draws the entities a `SimView` exposes: pooled `EntityView` meshes nearest-first up to the tier cap (200 / 400 / 800), `_Far` meshes through per-class MultiMesh pools past the cap or the `_Far` switch, icon glyphs past the icon band; the per-frame `set_local_override` pose of the possessed unit; projectile (six cube faces), trail and decal pools; `VfxRouter` mapping `SimEvent` kinds to pooled effects and the pre-warm list; the shared `unit_lit` material cache. Placeholder primitive meshes stand in until ART-04/05 deliver GLBs. Does not own the planet (`planet/`), the camera, HUD, or any sim state. Audio runtime (ART-25) lives in `audio/` with its own MODULE.md. |
| Lane owner tier | Sonnet |
| May depend on | `core`, `content`; named sim types `SimView`, `SimEvent`, `Terrain`; net `NetSimView` (`tools/deps.json`) |
| Must never touch | the sim beyond `SimView` reads; `net`; `camera`; `ui`; no autoloads; no threads; no hard-coded 6,000 or 8,192 |
| Autoloads used | none |
| Status | implemented (TA-26 entity views, pools, VfxRouter; ART-03 `UnitMaterialCache`); placeholder meshes and effect looks. Scope confirmed as the contract for `presentation/**` except `planet/` by R0 B.11 A-57 (`docs/reviews/R0-amendments-04.md`); the shader library under `presentation/shaders/` is this lane's, `planet/shaders/` the planet's |

## Public API

VFX classes (`VfxCatalog`, `VfxPool`, `VfxPrewarm`, `VfxRouter`, set A: `VfxBudget`, `DebrisPool`, `WeaponVfx`): `vfx/MODULE.md`.
Anything not listed is private (`_` prefix). Caps and distances come from `quality_tiers.json` via `EntityViewConfig`.
`UnitMaterialCache` (ART-03): one shared `unit_lit` ShaderMaterial per (team 8 x state 5) = 40, created lazily.

```gdscript
class_name EntityClassTable extends RefCounted
const BIG_FOOTPRINT_CELLS: int = 3
static func from_content(c: ContentSet) -> EntityClassTable
func group_count() -> int
func group_name(group: int) -> StringName
func group_kind(group: int) -> int;  func group_mesh(group: int) -> ArrayMesh   # placeholder of the group; a def with pad_radius_m > 0 draws pad_mesh()
func group_of(def_id: int) -> int

class_name EntityView extends MeshInstance3D
var id: int = 0
var group: int = -1
var team: int = -1
var state: int = -1
var linger_until: float = -1.0
var prev_pos: Vector3 = Vector3.ZERO
var cur_pos: Vector3 = Vector3.ZERO
var prev_q: Quaternion = Quaternion.IDENTITY
var cur_q: Quaternion = Quaternion.IDENTITY
var seen_tick: int = -1
var scale_m: float = 1.0

class_name EntityViewConfig extends RefCounted
const DEFAULT_FAR_PX: float = 24.0
const DEFAULT_LINGER_S: float = 2.0
const DEFAULT_VIEW_CAP: int = 200
const DEFAULT_ICON_BAND_M: float = 2500.0
var tier_id: StringName = &"low"
var view_cap: int = DEFAULT_VIEW_CAP
var icon_band_start_m: float = DEFAULT_ICON_BAND_M
var projectile_pool: int = 1024
var trails_enabled: bool = false
var trail_segments: int = 0
var far_px: float = DEFAULT_FAR_PX
var linger_s: float = DEFAULT_LINGER_S
static func from_dict(d: Dictionary) -> EntityViewConfig
static func from_def(def: QualityTierDef) -> EntityViewConfig
func bounded_by(profile_nodes: int) -> EntityViewConfig

class_name EntityViewPool extends Node3D
const MODE_VIEW: int = 0
const MODE_FAR: int = 1
const MODE_ICON: int = 2
const STATE_REFRESH_TICKS: int = 4
const DEFAULT_TICK_HZ: float = 30.0
const DEFAULT_PX_PER_M: float = 704.0
const FAR_CAPACITY: int = 1280
const WRECK_TINT: float = 0.35
const FLAG_BUILDING: int = 16
var cam_pos: Vector3 = Vector3.ZERO
var px_per_m: float = DEFAULT_PX_PER_M
var viewer_team: int = 0
var tick_hz: float = DEFAULT_TICK_HZ
var wreck_ease: WreckEase = null
var far: FarPools = null
var icons: IconPool = null
var last_views: int = 0
var last_far: int = 0
var last_icons: int = 0
func setup(cfg: EntityViewConfig, classes: EntityClassTable, materials: UnitMaterialCache, far_capacity: int = FAR_CAPACITY) -> void
func set_local_override(id: int, p: Vector3, b: Basis) -> void
func clear_local_override() -> void
func invalidate() -> void
func view_capacity() -> int
func bound_count() -> int
func view_for(id: int) -> EntityView
func draw_calls() -> int
func sync(view: SimView, render_time: float) -> void

class_name PoseStager extends RefCounted
const STAGGER_MIN: int = 64
var ids_lo: PackedInt32Array = PackedInt32Array()
var ids_hi: PackedInt32Array = PackedInt32Array()
var pos_lo: PackedVector3Array = PackedVector3Array()
var rot_lo: PackedVector4Array = PackedVector4Array()
var pos_hi: PackedVector3Array = PackedVector3Array()
var rot_hi: PackedVector4Array = PackedVector4Array()
var pending: bool = false
var split: int = 0
func begin(ids: PackedInt32Array) -> void
func read_head(view: SimView) -> void;  func read_tail(view: SimView) -> void;  func reset() -> void

class_name PlaceholderMeshes extends RefCounted
const TEAM_PAINT_CELL: int = 18
const ATLAS_COLS: int = 16
const HEX_SIDES: int = 6
const FAR_TRI_BUDGET: int = 48
const QUAD_HALF: float = 0.5;  const PAD_CLEAR: float; const PAD_DECK_TOP: float; const PAD_DECK_BOTTOM: float; const PAD_BLOCK_Z: float; const PAD_BLOCK_HALF: Vector2; const PAD_BLOCK_HEIGHT: float; const PAD_CELL: int; const DECK_SIDE_CELL: int
static func mesh_for(kind: int) -> ArrayMesh;  static func pad_mesh() -> ArrayMesh   # faces clockwise from outside; pad: flat deck, clear landing circle, tower block at +Z (rear)
static func triangle_count(kind: int) -> int;  static func triangles_of(mesh: ArrayMesh) -> int
static func icon_quad() -> QuadMesh
static func crossed_quads() -> ArrayMesh
static func flat_quad() -> ArrayMesh

class_name DecalPool extends MultiMeshPool
const CAPACITY: int = 256
const FADE_S: float = 60.0
const LIFT_M: float = 0.2
const SOOT: Color = Color(0.03, 0.03, 0.035, 0.85)
const UPDATE_INTERVAL_S: float = 0.25
func setup_decals(p_capacity: int = CAPACITY) -> void
func live_count() -> int
func add(pos: Vector3, up: Vector3, radius_m: float) -> void
func update(delta: float) -> void

class_name FarPools extends Node3D
var pools: Array[MultiMeshPool] = []
func setup(classes: EntityClassTable, capacity: int) -> void
func begin() -> void
func push(group: int, xf: Transform3D, color: Color) -> bool
func commit() -> void
func draw_calls() -> int
func instance_total() -> int

class_name IconPool extends MultiMeshPool
const MIN_SCREEN_PX: float = 14.0
const GLYPH_BY_KIND: PackedInt32Array = [0, 1, 2]
func setup_icons(capacity: int) -> void
static func icon_size(radius: float, dist: float, px_per_m: float) -> float
func add(pos: Vector3, size: float, color: Color, kind: int) -> bool

class_name MultiMeshPool extends MultiMeshInstance3D
var capacity: int = 0
var count: int = 0
func setup(mesh: Mesh, material: Material, p_capacity: int, use_custom: bool = false) -> void
func begin() -> void
func limit_capacity(n: int) -> void
func push(xf: Transform3D, color: Color, custom: Color = Color.BLACK) -> bool
func set_at(i: int, xf: Transform3D, color: Color) -> void
func commit() -> void
func draw_calls() -> int

class_name PoolMaterials extends RefCounted
const FAR_SHADER: String = "res://src/presentation/shaders/unit_far.gdshader"
const ICON_SHADER: String = "res://src/presentation/shaders/unit_icon.gdshader"
const DECAL_SHADER: String = "res://src/presentation/shaders/unit_decal.gdshader"
const PUFF_SHADER: String = "res://src/presentation/shaders/vfx_puff.gdshader"
const ADDITIVE_SHADER: String = "res://src/presentation/shaders/vfx_additive.gdshader"
static func far_material() -> ShaderMaterial
static func icon_material() -> ShaderMaterial
static func additive_material() -> ShaderMaterial
static func puff_material() -> ShaderMaterial
static func decal_material() -> ShaderMaterial
static func make_additive() -> ShaderMaterial

class_name ProjectilePools extends Node3D
const FACES: int = 6
const TRACER_S: float = 0.02
const MIN_LENGTH_M: float = 0.6
const WIDTH_M: float = 0.3
const REMOTE_RANGE_M: float = 3000.0   # NET-67: batch shots beyond this from the camera are not drawn
const NEUTRAL: Color = Color(1.0, 0.91, 0.66)
var faces: Array[MultiMeshPool] = []
var weapon_driver: WeaponVfxDriver = null   # ART-42: optional; sync() ends with weapon_driver.observe(view, ids)
var dropped: int = 0
var remote_shots: int = 0; var bursts: int = 0   # NET-67: a NetSimView's batch shots (read_shots / read_bursts), drawn by sync
func setup(capacity_per_face: int) -> void
static func face_of(d: Vector3) -> int
func limit_total(total: int) -> void
func sync(view: SimView, ids: PackedInt32Array) -> void
func draw_calls() -> int
func instance_total() -> int

class_name TrailPool extends MultiMeshPool
const LIFE_S: float = 1.6
const WIDTH_M: float = 1.5
const UPDATE_INTERVAL_S: float = 0.0667
func setup_trails(segments: int) -> void
func limit_capacity(n: int) -> void
func enabled() -> bool
func add_segment(from: Vector3, to: Vector3, color: Color) -> bool
func update(delta: float) -> void

class_name UnitMaterialCache extends RefCounted
enum State { HEALTHY = 0, DAMAGED_1 = 1, DAMAGED_2 = 2, DAMAGED_3 = 3, WRECK = 4 }
const TEAM_COUNT: int = 8
const STATE_COUNT: int = 5
const TEAM_HEX: PackedStringArray = ["#E1A633", "#4C64ED", "#3BFAB2", "#17840E", "#B1369D", "#E9A1FD", "#D6F72C", "#F06867"]
const STATE_DAMAGE01: PackedFloat32Array = [0.0, 0.25, 0.5, 0.75, 1.0]
const DAMAGE_STEP_MIN: PackedFloat32Array = [0.25, 0.5, 0.75]
static func team_color(team: int) -> Color
static func state_for(damage01: float, is_wreck: bool) -> int
func get_material(team: int, state: int) -> ShaderMaterial
func build_material(team: int, build_progress: float) -> ShaderMaterial
static func configure_build(m: ShaderMaterial, team: int, build_progress: float) -> void
func size() -> int
func clear() -> void

class_name GateRings extends Node3D       # APP-03: REACH_GATES rings (next: thick + pointers; passed: hidden), edge arrow; no per-frame allocation
const THIN: float; const THICK: float; const RINGS: int; const SIDES: int; const POINTER: float; const MARGIN_PX: float; const ARROW_PX: float; const NEXT_COLOUR: Color; const LATER_COLOUR: Color; var marker: Polygon2D
func set_gates(points: PackedVector3Array, radius_m: float) -> void;  func set_next(i: int) -> void;  func ring(i: int) -> MeshInstance3D;  func update_marker(camera: Camera3D) -> void;  static func edge_point(local: Vector3, size: Vector2) -> Vector2
class_name EarthClock extends RefCounted   # FEAT-32, 08 I-24: Earth phase + earthshine ramp over core_exposure_s
const LIT_PARAM: StringName = &"earth_lit"
const SHINE_PARAM: StringName = &"earth_shine"
const CRESCENT_LIT: float = 0.12
const SHINE_START: float = 0.60
const SHINE_END: float = 1.00
static func ensure_globals() -> void
static func current_progress() -> float
static func progress(elapsed_s: float, exposure_s: float) -> float
static func lit_fraction(p: float) -> float
static func shine(p: float) -> float
static func apply_progress(p: float) -> void
static func apply(elapsed_s: float, exposure_s: float) -> void
static func reset() -> void
```

TA-32 perf overlay (03 s12.1): F3 toggles it; mountable scene `scenes/presentation/perf/perf_overlay.tscn` (mounting is app's).

```gdscript
class_name PerfOverlay extends CanvasLayer
const TOGGLE_KEY: Key = KEY_F3
const SAMPLE_PERIOD_S: float = 1.0
var console_on_web: bool = true
var on_web: bool = OS.has_feature("web")
var web_sink: Callable = Callable()
var clock_usec: Callable = Callable()
var last_line: String = ""
static func web_print_due(on_web_build: bool, shown: bool, opt_in: bool) -> bool
static func is_toggle_event(event: InputEvent) -> bool
func toggle() -> void
func sample_now() -> String
class_name PerfOverlayWindow extends RefCounted
var period_s: float = 1.0
var windows_done: int = 0
var last_avg_ms: float = -1.0
var last_worst_ms: float = -1.0
func _init(p_period_s: float = 1.0) -> void
func reset() -> void
func step(now_usec: int) -> bool
class_name PerfOverlayMetrics extends RefCounted
const LINE_PREFIX: String = "PERF_OVERLAY "
static func read(window: PerfOverlayWindow) -> Dictionary
static func static_mb(raw_bytes: float) -> float
static func ms_text(v: float) -> String
static func mb_text(v: float) -> String
static func format_line(m: Dictionary) -> String
static func console_line(m: Dictionary) -> String
```

## Invariants

- V1: `setup` pre-instantiates exactly `view_cap` `EntityView` nodes and never creates or frees view nodes afterwards; at most `view_cap` are bound (`bound_count()`), nearest first.
- V2: Every visible entity is drawn exactly once: as a view, a far-pool instance, or an icon (`last_views + last_far + last_icons` = visible ids, apart from pool-full drops).
- V3: Far pools hold one MultiMesh per class group (<= 8 for the shipped content); far plus icon draws stay <= 9 calls.
- V4: The possessed unit (`set_local_override`) is always drawn as a view and takes the override pose, not the sim sample (R0 C1-07).
- V5: `SimView` is read once per sim tick; frames between ticks interpolate the last two ticks with `render_time` (alpha = render_time x tick_hz - (tick - 1), clamped).
- V6: A view whose entity left the visible list lingers `linger_s` (2 s) before returning to the pool; lingering views are stolen first when the pool is full.
- V7: Team colour, damage step and wreck state come from the shared `UnitMaterialCache`; no per-view material is created except one `build_material` copy per view that ever shows a structure under construction (flags BUILDING, `build_progress` = hp01, retargeted in place, never released: bounded by `view_cap`, ART-34). Damage, wreck and build state are material swaps on the same view: they add no draw call.
- V8: `VfxRouter.route` is a pure table over `SimEvent.Kind`; kinds without an effect route to the empty id. HIT adds smoke when hp01 is below `smoke_hp01` (0.75 / 0.5 / 0.25).
- V9: Pools never allocate Nodes per frame; `VfxPool` recycles oldest-first when full.
- V10: Decals lie in the surface tangent plane (spec 7.10 says camera-facing; a flat scorch reads better on slopes).
- V11 (TA-32): the perf overlay measures and samples only while visible, also in a paused tree (1 s wall-time windows; `frame` = wall interval between frames, avg and worst; each show resets it: `--` until the first window; static memory `n/a` when 0). Never reads the sim. Web lines only while shown (`web_print_due`), via `print` (D9).

## Data owned

Per-slot view cache (packed arrays) in `EntityViewPool`; the pooled nodes and MultiMeshes. Reads `quality_tiers.json` rows, def `presentation.far_mesh_node`, optional `content/vfx_prewarm.json` (07, hash-excluded; falls back to `VfxCatalog`).

## Events emitted / consumed

Consumes drained `SimEvent`s through `VfxRouter.drain`. Emits nothing.

## Performance budget

Entity sync 2.4 ms at 800 views PC-mid, 0.8 ms on 200 + far pools (03 s10.2); pools 1.0 ms. Measured with `scenes/presentation/entities/entity_demo.tscn` (TA-26, dev laptop with the planet drawn): 800 views sync p50 1.1 ms between ticks, **p95 7.7 ms on tick frames** (the once-per-tick `SimView` read through per-id `pos` / `basis`). TA-52: `sync` now reads poses through `SimView.read_poses` (R0 B.11 A-56, scratch arrays preallocated); same-session re-measure (windowed, 800 views, planet drawn, dev laptop, 3 runs each, machine load varied between runs): before p50 0.97-1.13 ms, p95 3.15-3.38 ms; after p50 1.12-1.62 ms, p95 2.91-3.42 ms, i.e. no measurable change (the per-id calls were not the dominant cost; the 3 ms is the per-view transform writes and slerp on the tick frame). Row still unmet at p95 on this laptop: follow-up to stagger the tick read across two frames. TA-55: the tick read is staggered across two frames (ids and the first half of `read_poses` on the tick frame, the second half next frame; uncommitted entities draw at alpha 1.0 of their old pair, which equals the new pair at alpha 0, so no pop. Known one-frame hold: when `alpha > 0` on the tick frame the tail half is drawn at its old current pose while the head half is already at lerp(old, new, alpha), a one-frame lag of at most one tick of motion that the tail frame removes; a tick arriving before the tail reads everything at once; fewer than `STAGGER_MIN` = 64 entities read in one frame; scratch arrays reused, no per-frame allocation; the split and scratch live in `PoseStager`). Same-session windowed A/B, 800 views, `--all-views --cam=base`, 3 alternating runs, dev laptop: before p95 4.37 / 3.12 / 2.87 ms, after p95 3.00 / 2.75 / 2.55 ms (about -10 to -30 %), p50 unchanged within noise. The 2.4 ms p95 gate is deferred to the pinned runner (TA-42, A-62 measure-first); the remaining cost is the per-view transform writes, which run every frame.
## Open items

- A-56: done in TA-52 (`sync` reads `SimView.read_poses`).
- A-58 / HUM-06: `instance uniform` on Adreno / WebGL2 unmeasured; `UnitMaterialCache` is the chosen fallback (07 s4.3), `unit_lit_instanced.gdshader` kept for a v1.x switch. `ml_encode` cost on Android-mid: `planet/MODULE.md` Open items.
- `content/vfx_prewarm.json` (ART-18, schema `vfx_prewarm.schema.json`) lists every `VfxCatalog` id; `VfxPrewarm.load_list` falls back to `VfxCatalog` only if the file is absent or empty. `test_vfx_prewarm_ids.gd` guards coverage. Real meshes: ART-04 / ART-05; effect looks: ART-13.
## Test entry points

`godot/test/unit/presentation/test_earth_clock.gd` (FEAT-32 ramp; goldens `feat32_earth_clock_*` in `test/golden/world/goldens.json`), `godot/test/unit/presentation/test_entity_view_pool.gd`, `godot/test/unit/presentation/test_pose_stager.gd`, `godot/test/unit/presentation/test_vfx_router.gd`, `godot/test/unit/presentation/test_vfx_set_b.gd` (ART-17), `godot/test/unit/presentation/test_pools.gd`, `godot/test/unit/presentation/test_unit_material_cache.gd`, `godot/test/unit/presentation/test_shader_library.gd`, `godot/test/unit/presentation/test_audio_runtime.gd` (audio, ART-25), `godot/test/unit/presentation/test_perf_overlay.gd` (TA-32 F3 overlay). Perf history reporter: `tools/perf_report.py` (`tools/tests/test_perf_report.py`, real writer rows in `tools/tests/fixtures/perf/`). Demo: `godot/scenes/presentation/entities/entity_demo.tscn` (`-- --tier=low|medium|high --n=400 --cam=chase|base|wide --frames=N --shot=<png>`).
## How to add X

- A new effect: see `vfx/MODULE.md`.
- A new sound or bus: see `audio/MODULE.md`.
- A new view class: give the def `presentation.far_mesh_node`, or extend `EntityClassTable._add` bucketing; keep the group count <= 8.
