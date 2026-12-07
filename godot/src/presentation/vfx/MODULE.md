# presentation/vfx - MODULE.md

Pooled effects of `godot/src/presentation/vfx/` (TA-26 `VfxRouter`/`VfxPool`; ART-16 VFX set A; 07 s6). Sub-module of `presentation/` (same deps: `core`, `content`, named sim types `SimEvent`, `SimView`). A change to "Public API" or "Invariants" is a contract change: contract tests first.

| Field | Value |
|---|---|
| Responsibility | `VfxRouter` maps `SimEvent` kinds to pooled effects; `VfxPool` recycles hidden effect nodes under per-id live caps and a tier particle-quad budget; `DebrisPool` (200 ballistic chunks, 3 MultiMeshes); `WeaponVfx` (muzzle, rocket flame, flak burst, rail beam) driven by `WeaponVfxDriver` (new slug = muzzle, rocket = muzzle + flame every 6 syncs, rail = beam; local FIRE1 press = `local_fire`; flak not driven: `needs sim: SimView flak burst accessor`); `VfxCatalog` placeholder looks; `VfxPrewarm`. Scorch quads (`DecalPool`) and tracers (`ProjectilePools`) live in `presentation/pools/` |
| Lane owner tier | Sonnet |
| Status | implemented (TA-26, ART-16); looks are placeholders until ART-13 |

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
var spawned_total: int = 0
var dropped: int = 0
var quad_cap: int = 2000
var last_id: StringName = &""
var counts: Dictionary = {}
func setup(max_effects: int = DEFAULT_CAPACITY) -> void
func capacity() -> int
func active_count() -> int
func material_for(id: StringName) -> ShaderMaterial
func spawn(id: StringName, pos: Vector3, scale_mult: float = 1.0, up: Vector3 = Vector3.ZERO) -> bool
func spawn_span(id: StringName, from: Vector3, to: Vector3, width_m: float) -> bool
func live_quads() -> int
func live_of(id: StringName) -> int
func clear() -> void
func update(delta: float) -> void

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
var pool: VfxPool = null
var decals: DecalPool = null
var debris: DebrisPool = null
var smoke_hp01: PackedFloat32Array = SMOKE_HP01
var handled: int = 0
static func route(kind: int) -> StringName
static func smoke_step(hp01: float, thresholds: PackedFloat32Array) -> int
func handle(ev: SimEvent, view: SimView) -> int
func drain(events: Array[SimEvent], view: SimView) -> int
```

## Invariants

- V8: `VfxRouter.route` is a pure table over `SimEvent.Kind`; kinds without an effect route to the empty id. HIT adds smoke when hp01 is below `smoke_hp01` (0.75 / 0.5 / 0.25).
- V9: Pools never allocate Nodes per frame; `VfxPool` recycles oldest-first when full.
- V11 (ART-16): `VfxPool` never holds more than `VfxBudget.cap(id)` live effects of one id (the oldest of that id is recycled) and never more than `quad_cap` live particle quads (`VfxBudget.quads` per effect; tier cap 500 / 1,000 / 2,000, 07 s6); a spawn the budget cannot take returns false and counts in `dropped`. `DebrisPool` holds <= 200 chunks (3 MultiMeshes), analytic gravity, no physics engine, fixed RNG seed.

## Test entry points

`godot/test/unit/presentation/test_vfx_router.gd`, `godot/test/unit/presentation/test_vfx_set_a.gd`, `godot/test/unit/presentation/test_weapon_vfx_driver.gd` (ART-42). Demo/screenshot: `godot/scenes/presentation/vfx/weapon_vfx_demo.tscn` (`-- --frames=N --shot=<png>`). Stress: `godot/scenes/presentation/vfx/vfx_stress.tscn` (`-- --frames=N --fx=0|1|2 --tier=low|medium|high --shot=<png>`). Perf (indicative, dev box; pinned-runner row is ART-41): saturated 2,000-quad stress (`peak_quads == quad_cap`, 200 debris chunks, 700 slots) adds p50 3.36 / 3.74 / 3.80 ms over the empty scene in three A/B runs, i.e. over the 2 ms gate on this box (Ryzen AI 9 HX 370, RTX 5070 Laptop); not tuned to pass.

## How to add X

- A new effect: add its row to `VfxCatalog.TABLE` and `VfxBudget.TABLE`, route it in `VfxRouter.route`, list it in `content/vfx_prewarm.json`; extend the tests.
