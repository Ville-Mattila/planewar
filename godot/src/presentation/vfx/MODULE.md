# presentation/vfx - MODULE.md

Pooled effects of `godot/src/presentation/vfx/` (TA-26 `VfxRouter`/`VfxPool`; ART-16 VFX set A; ART-17 VFX set B; 07 s6). Sub-module of `presentation/` (same deps: `core`, `content`, named sim types `SimEvent`, `SimView`). A change to "Public API" or "Invariants" is a contract change: contract tests first.

| Field | Value |
|---|---|
| Responsibility | `VfxRouter` maps `SimEvent` kinds to pooled effects; `VfxPool` recycles effect slots under per-id live caps and a tier particle-quad budget and draws them batched, one `VfxBatch` MultiMesh per `VfxCatalog.Shape` (ART-43; growth and fade in `vfx_batch.gdshader`); `DebrisPool` (200 ballistic chunks, 3 MultiMeshes); `WeaponVfx` (muzzle, rocket flame, flak burst, rail beam) driven by `WeaponVfxDriver` (new slug = muzzle, rocket = muzzle + flame every 6 syncs, rail = beam; local FIRE1 press = `local_fire`; flak not driven: `needs sim: SimView flak burst accessor`); `VfxCatalog` placeholder looks; `VfxPrewarm`. Set B (ART-17): `SmokePuffPool` (puff ring, 300 / tier `puff_cap`), `ShieldDomePool` (8 domes, inside/outside face switch, 4 ripples, Core shield via the same dome), `SpanBeamPool` + `SpanBeamDriver` (dock beam in three tones, tether) + `TetherSway`, `HoverDust` (`vfx_dust_plume` below 15 m), `BuildScaffoldPool`, `WreckEase` (R0 A-179), aggregate `VfxSetB`; reduced-motion variants throughout. Scorch quads (`DecalPool`) and tracers (`ProjectilePools`) live in `presentation/pools/` |
| Lane owner tier | Sonnet |
| Status | implemented (TA-26, ART-16, ART-17, ART-43); looks are placeholders until ART-13 |

## Public API

```gdscript
class_name VfxCatalog extends RefCounted
enum Shape { SPHERE, RING, CONE, QUAD }
const TABLE: Dictionary
static func ids() -> PackedStringArray
static func has(id: StringName) -> bool
static func shape(id: StringName) -> int
static func life_s(id: StringName) -> float
static func size_m(id: StringName) -> float
static func color(id: StringName) -> Color
static func intensity(id: StringName) -> float

class_name VfxPool extends Node3D
const DEFAULT_CAPACITY: int = 64
const SHRINK_FRACTION: float = 0.33
const RING_TUBE: float = 0.08
const REBASE_S: float = 1000.0; const MODE_SWELL: float = 0.0; const MODE_STATIC: float = 1.0; const MODE_SPAN: float = 2.0
var spawned_total: int = 0; var dropped: int = 0; var quad_cap: int = 2000; var last_id: StringName = &""; var counts: Dictionary = {}
func setup(max_effects: int = DEFAULT_CAPACITY) -> void
func capacity() -> int
func active_count() -> int
func material_for(id: StringName) -> ShaderMaterial   # ART-43: the one batch material every catalog id is drawn with (null for an unknown id); tint / intensity ride per instance
func spawn(id: StringName, pos: Vector3, scale_mult: float = 1.0, up: Vector3 = Vector3.ZERO) -> bool
func spawn_span(id: StringName, from: Vector3, to: Vector3, width_m: float) -> bool
func spawn_static(id: StringName, pos: Vector3, life_s: float, scale_mult: float = 1.0, up: Vector3 = Vector3.ZERO) -> bool
func live_quads() -> int
func live_of(id: StringName) -> int
func clear() -> void
func update(delta: float) -> void

class_name VfxBatch extends MultiMeshPool   # ART-43: one batched draw of VfxPool per Shape; dense CPU buffer, 20 floats per instance
const SHADER: String = "res://src/presentation/shaders/vfx_batch.gdshader"
const STRIDE: int = 20; const COLOR_AT: int = 12; const CUSTOM_AT: int = 16
var buffer: PackedFloat32Array; var slots: PackedInt32Array; var dirty: bool = false
static func make_material() -> ShaderMaterial
func setup_batch(mesh: Mesh, material: Material, p_capacity: int) -> void
func add(slot: int, xf: Transform3D, color: Color, custom: Color) -> int;  func remove(i: int) -> int
func upload() -> void;  func rebase(offset: float) -> void;  func clear() -> void
func custom_of(i: int) -> Color;  func color_of(i: int) -> Color;  func transform_of(i: int) -> Transform3D

class_name VfxBudget extends RefCounted
static func cap(id: StringName) -> int
static func quads(id: StringName) -> int

class_name DebrisPool extends Node3D
const CAPACITY: int = 200
const LIFE_S: float = 1.2
var gravity_mps2: float = 6.0
func setup(p_capacity: int = CAPACITY) -> void
func capacity() -> int
func live_count() -> int
func burst(pos: Vector3, up: Vector3, n: int, power: float = 1.0) -> void
func update(delta: float) -> void
func position_at(i: int, t: float) -> Vector3
func instance_total() -> int

class_name WeaponVfx extends RefCounted
func muzzle(pos: Vector3, dir: Vector3) -> bool
func rocket_flame(pos: Vector3, dir: Vector3) -> bool
func flak_burst(pos: Vector3) -> bool
func rail_beam(from: Vector3, to: Vector3) -> bool

class_name WeaponVfxDriver extends RefCounted   # ART-42: ProjectilePools.weapon_driver feeds observe() the drawn ids
enum Cls { NONE, SLUG, ROCKET, RAIL, FLAK }
const FLAME_EVERY_SYNCS: int = 6
const RAIL_BEAM_S: float = 0.2
var vfx: WeaponVfx = null
var local_owner: int = -1
var spawned: int = 0
static func classify(def_id: StringName) -> int
func setup(defs: Array[ProjectileDef]) -> void
func local_fire(pos: Vector3, dir: Vector3) -> bool
func observe(view: SimView, ids: PackedInt32Array) -> int

class_name VfxPrewarm extends RefCounted
const LIST_PATH: String = "res://content/vfx_prewarm.json"
static func load_list(path: String = LIST_PATH) -> PackedStringArray
static func run(pool: VfxPool, ids: PackedStringArray, at: Vector3) -> int
static func finish(pool: VfxPool) -> void

class_name VfxRouter extends RefCounted
const SMOKE_HP01: PackedFloat32Array = [0.75, 0.5, 0.25]
const SMOKE_ID: StringName = &"vfx_smoke_trail"
const SMOKE_SCALE: PackedFloat32Array = [0.6, 1.0, 1.6]
const HIT_SCALE_PER_DAMAGE: float = 0.01
const HIT_SCALE_MAX: float = 3.0
const SCORCH_RADIUS_M: float = 14.0
const EXPLOSION_LIGHT_COLOR: Color = Color(1.0, 0.7, 0.4)
var pool: VfxPool = null
var decals: DecalPool = null
var debris: DebrisPool = null
var smoke_hp01: PackedFloat32Array = SMOKE_HP01
var handled: int = 0
var puffs: SmokePuffPool = null
var domes: ShieldDomePool = null
var wreck_ease: WreckEase = null
var reactor_def: int = -1
var reduced_motion: bool = false
var lights: ExplosionLights = null   # ART-43: a lost structure (the reactor explosion included) flashes one
static func route(kind: int) -> StringName
static func smoke_step(hp01: float, thresholds: PackedFloat32Array) -> int
func handle(ev: SimEvent, view: SimView) -> int
func drain(events: Array[SimEvent], view: SimView) -> int

class_name SmokePuffPool extends MultiMeshPool
const CAPACITY: int = 300
const LIFE_S: float = 1.6
const EMIT_PERIOD_S: float = 0.08
const FIRE_S: float = 0.3
const RISE_MPS: float = 3.0
const BASE_SIZE_M: float = 4.0
const MAX_ALPHA: float = 0.6
const EMIT_RANGE_M: float = 1500.0
const SIZE_MULT: PackedFloat32Array = [0.6, 1.0, 1.6]
const SMOKE_COLORS: PackedColorArray = [Color(0.72, 0.73, 0.76), Color(0.28, 0.29, 0.32), Color(0.05, 0.05, 0.06)]
const FIRE_COLOR: Color = Color(1.0, 0.55, 0.2)
var emitted: int = 0
func setup_puffs(p_capacity: int = CAPACITY) -> void
func live_count() -> int
func set_live_cap(n: int) -> void
func live_cap() -> int
func emit(pos: Vector3, step: int) -> void
func observe(view: SimView, ids: PackedInt32Array, cam_pos: Vector3, delta: float, thresholds: PackedFloat32Array) -> int
func update(delta: float) -> void

class_name ShieldDomePool extends Node3D
const MAX_DOMES: int = 8
const RIPPLES: int = 4
const RIPPLE_S: float = 0.8
const INSIDE_HYSTERESIS_M: float = 1.0
const MAX_ALPHA_PC: float = 0.25
const MAX_ALPHA_MOBILE: float = 0.25
const STATIC_RIPPLE_AGE: float = 0.4
const HEX_SPEED: float = 0.05
var reduced_motion: bool = false
var mobile: bool = false
var shown: int = 0
func setup() -> void
static func is_inside(cam: Vector3, center: Vector3, radius: float, was_inside: bool = false) -> bool
func capacity() -> int
func visible_count() -> int
func dome_for(key: int) -> MeshInstance3D
func material_for_key(key: int) -> ShaderMaterial
func show_dome(key: int, center: Vector3, radius: float, strength: float) -> bool
func hide_dome(key: int) -> void
func ripple(key: int, hit: Vector3) -> bool
func update(delta: float, cam_pos: Vector3) -> int
func sync(view: SimView, ids: PackedInt32Array, radius_by_def: Dictionary) -> int

class_name ExplosionLights extends Node3D   # ART-19: pooled OmniLight3D, tier explosion_lights 0 / 2 / 4
const MAX_NODES: int = 4
const ENERGY: float = 3.0
const LIFE_S: float = 0.3
const RANGE_M: float = 120.0
var cap: int = 0
func setup(max_nodes: int = MAX_NODES) -> void
func set_cap(n: int) -> void
func capacity() -> int
func active_count() -> int
func flash(pos: Vector3, color: Color = Color.WHITE) -> bool
func update(delta: float) -> void

class_name FrameBudget extends RefCounted   # ART-19: 07 s5.3 triangle sum per tier row; applies the art-side tier knobs
const TERRAIN_CHUNK_TRIS: int = 2048
const LOD0_UNITS: int = 20
const LOD0_TRIS: int = 700
const LOD1_UNITS: int = 60
const LOD1_TRIS: int = 320
const FAR_UNITS: int = 70
const FAR_TRIS: int = 48
const STRUCTURE_TRIS: int = 36000
const PROP_TRIS: int = 40000
const PROJECTILE_DEBRIS_TRIS: int = 5000
const TRIS_PER_QUAD: int = 2
const MOBILE_TRI_LIMIT: int = 305000
static func triangle_sum(raw: Dictionary) -> int
static func puff_cap(raw: Dictionary) -> int
static func apply(raw: Dictionary, pool: VfxPool, puffs: SmokePuffPool, lights: ExplosionLights) -> void

class_name SpanBeamPool extends Node3D
enum Tone { FUEL, AMMO, REPAIR, TETHER }
const MAX_SPANS: int = 8
const SCROLL_UV_S: float = -1.5
const STRIPE_ROWS: int = 16
const TONES: PackedColorArray = [Color("#6FD08C"), Color("#FFC857"), Color("#5CC8FF"), Color("#9AA2B1")]
const INTENSITY: PackedFloat32Array = [0.9, 0.9, 0.9, 0.8]
var reduced_motion: bool = false
var count: int = 0
var dropped: int = 0
func setup() -> void
func capacity() -> int
func material_for(tone: int) -> ShaderMaterial
func begin() -> void
func add(from: Vector3, to: Vector3, width_m: float, tone: int) -> bool
func commit() -> void
func visible_count() -> int

class_name SpanBeamDriver extends RefCounted
const RANGE_M: float = 800.0
const DOCK_WIDTH_M: float = 3.0
const TETHER_WIDTH_M: float = 0.8
const DOCKED: int = 2
const MAX_TRACKED: int = 64
var beams: SpanBeamPool = null
var sway: TetherSway = TetherSway.new()
static func dock_tone(progress: Vector3) -> int
func observe(view: SimView, ship_ids: PackedInt32Array, wreck_ids: PackedInt32Array, cam_pos: Vector3, delta: float) -> int

class_name TetherSway extends RefCounted
const OMEGA: float = 5.0
const GAIN_M_PER_RAD_S: float = 6.0
const MAX_M: float = 4.0
const MAX_DT: float = 0.05
var reduced_motion: bool = false
func step(id: int, yaw_rate: float, delta: float) -> float
func prune(live_ids: PackedInt32Array) -> void
func tracked() -> int

class_name HoverDust extends RefCounted
const PLUME_ID: StringName = &"vfx_dust_plume"
const HOVER_ALT_M: float = 15.0
const MAX_VSPEED_MPS: float = 25.0
const PERIOD_S: float = 0.4
const RANGE_M: float = 800.0
const LANDING_ASSIST: int = 1
const DOCKED: int = 2
const LAUNCHING: int = 3
const MAX_TRACKED: int = 128
var pool: VfxPool = null
var raised: int = 0
static func altitude(view: SimView, p: Vector3) -> float
static func wants_plume(alt_m: float, dock_state: int, vspeed: float) -> bool
func observe(view: SimView, ids: PackedInt32Array, cam_pos: Vector3, delta: float) -> int

class_name BuildScaffoldPool extends MultiMeshPool
const CAPACITY: int = 60
const FLAG_BUILDING: int = 16
const RANGE_M: float = 1500.0
const TINT: Color = Color(0.36, 0.78, 1.0, 0.8)
var drawn: int = 0
func setup_scaffold(p_capacity: int = CAPACITY) -> void
static func cage_transform(pos: Vector3, b: Basis, radius: float, progress: float) -> Transform3D
func observe(view: SimView, ids: PackedInt32Array, cam_pos: Vector3) -> int

class_name WreckEase extends RefCounted
const EASE_S: float = 0.6
const MAX_TRACKED: int = 64
var reduced_motion: bool = false
static func eased(from: Vector3, rest: Vector3, t: float) -> Vector3
func observe(view: SimView, wreck_ids: PackedInt32Array, delta: float) -> void
func released(wreck: int) -> bool
func easing(wreck: int) -> bool
func position_for(wreck: int, rest: Vector3) -> Vector3

class_name VfxSetB extends Node3D
var puffs: SmokePuffPool = SmokePuffPool.new()
var domes: ShieldDomePool = ShieldDomePool.new()
var spans: SpanBeamPool = SpanBeamPool.new()
var scaffold: BuildScaffoldPool = BuildScaffoldPool.new()
var ease: WreckEase = WreckEase.new()
var dust: HoverDust = null
var span_driver: SpanBeamDriver = null
var smoke_hp01: PackedFloat32Array = VfxRouter.SMOKE_HP01
var dome_radius_by_def: Dictionary = {}
func setup(pool: VfxPool, router: VfxRouter, puff_cap: int = SmokePuffPool.CAPACITY) -> void
func set_reduced_motion(on: bool, router: VfxRouter = null) -> void
func update(view: SimView, ships: PackedInt32Array, structures: PackedInt32Array, wrecks: PackedInt32Array, cam_pos: Vector3, delta: float) -> void
```

## Invariants

- V8: `VfxRouter.route` is a pure table over `SimEvent.Kind`; kinds without an effect route to the empty id. HIT adds smoke when hp01 is below `smoke_hp01` (0.75 / 0.5 / 0.25).
- V9: Pools never allocate Nodes per frame; `VfxPool` recycles oldest-first when full.
- V14 (ART-43): `VfxPool` owns one `VfxBatch` child per `VfxCatalog.Shape` (4 draw items, <= 8 at any live count; 07 s5.3), one shared material, no per-effect Node. Instances are written at spawn; `update` retires the expired (swap-remove), uploads changed batches and sets the shader `clock` (restarts while nothing is live, rebased past `REBASE_S`). Swell, shrink over `SHRINK_FRACTION`, span / static modes run in the shader; `custom_aabb` hand-set. `VfxRouter.lights` flashes once per STRUCTURE_LOST.
- V11 (ART-16): `VfxPool` never holds more than `VfxBudget.cap(id)` live effects of one id (the oldest of that id is recycled) and never more than `quad_cap` live particle quads (`VfxBudget.quads` per effect; tier cap 500 / 1,000 / 2,000, 07 s6); a spawn the budget cannot take returns false and counts in `dropped`. `DebrisPool` holds <= 200 chunks (3 MultiMeshes), analytic gravity, no physics engine, fixed RNG seed.
- V12 (ART-17): the shield dome shows front faces from outside and back faces only while the camera is inside it (`ShieldDomePool.is_inside`, 1 m hysteresis); alpha <= 0.25; <= 8 domes, 4 ripples each. The puff ring holds <= `puff_cap` puffs; spans <= 8; scaffold cages <= 60. Reduced motion (`reduced_motion` on router, domes, spans, sway, ease): static possess pulse / alert ring (0.3 s), no hex scroll, frozen ripples and beam scroll, no tether sway, no wreck ease. A wreck released from a tow is drawn from its last towed pose and eased to the sim rest pose over `WreckEase.EASE_S` (R0 A-179). Hover dust below `HoverDust.HOVER_ALT_M` (15 m).
- V13 (ART-19): `FrameBudget.apply(tier.raw, pool, puffs, lights)` is the one place the art-side tier rows land: `quad_cap` 500 / 1,000 / 2,000, puff ring 100 (LOW) / 300 (every row carries `puff_cap`; a row without it is an error and leaves the ring size alone), `ExplosionLights.cap` 0 / 2 / 4 (never above the nodes allocated at match start; shadows off). The 07 s5.3 LOW scene sums <= 305 k triangles (`FrameBudget.triangle_sum`).

## Test entry points

`godot/test/unit/presentation/test_vfx_router.gd`, `godot/test/unit/presentation/test_vfx_set_a.gd`, `godot/test/unit/presentation/test_vfx_set_b.gd` (ART-17), `godot/test/unit/presentation/test_weapon_vfx_driver.gd` (ART-42), `godot/test/unit/presentation/test_frame_budget.gd` (ART-19), `godot/test/unit/presentation/test_vfx_batching.gd` (ART-43). Demo/screenshot: `godot/scenes/presentation/vfx/weapon_vfx_demo.tscn` (`-- --frames=N --shot=<png>`). Stress: `godot/scenes/presentation/vfx/vfx_stress.tscn` (`-- --frames=N --fx=0|1|2 --tier=low|medium|high --shot=<png>`). Perf (indicative, dev box Ryzen AI 9 HX 370 / RTX 5070 Laptop; pinned-runner row is ART-41): saturated stress (`peak_quads == quad_cap`, 200 debris chunks, 700 slots), p50 delta over the empty scene, ART-43 batched vs ART-16 per-node: LOW 0.48 vs 0.77 ms, MEDIUM 0.67 vs 1.4 ms, HIGH 1.45 vs 3.5 ms; draws 153 / 250 / 530 -> 9 (empty scene 1).

## How to add X

- A new effect: add its row to `VfxCatalog.TABLE` and `VfxBudget.TABLE`, route it in `VfxRouter.route`, list it in `content/vfx_prewarm.json`; extend the tests.
