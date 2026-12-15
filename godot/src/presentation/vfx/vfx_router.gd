class_name VfxRouter
extends RefCounted
## Maps the drained `SimEvent` list to pooled effects (03 s10.1, 07 s6). `route` is the pure kind -> effect id
## table; `handle` / `drain` spawn through the `VfxPool` (and the bomb scorch through the `DecalPool`). HIT adds
## damage-scaled smoke when the target crossed one of the `smoke_hp01` thresholds (0.75 / 0.5 / 0.25 hp, R0 C2-31).
## Kinds without an effect route to the empty id. Reads the sim only through `SimView` and `SimEvent`.

const SMOKE_HP01: PackedFloat32Array = [0.75, 0.5, 0.25]
const SMOKE_ID: StringName = &"vfx_smoke_trail"
## Smoke size multiplier per damage step (light grey, dark, black + fire in the real effect).
const SMOKE_SCALE: PackedFloat32Array = [0.6, 1.0, 1.6]
const HIT_SCALE_PER_DAMAGE: float = 0.01
const HIT_SCALE_MAX: float = 3.0
## Bomb scorch radius in metres (07 s6 `vfx_bomb_impact_s` scorch quad).
const SCORCH_RADIUS_M: float = 14.0
## Debris chunks thrown per event (ART-16; `DebrisPool`, 200 live).
## Reduced-motion static ring lifetime (06 s10: possess pulse, static ring for 0.3 s).
const STATIC_RING_S: float = 0.3
const DEBRIS_BOMB: int = 12
const DEBRIS_DEATH: int = 8
const DEBRIS_STRUCTURE: int = 20
## Explosion light colour (07 s6, warm orange).
const EXPLOSION_LIGHT_COLOR: Color = Color(1.0, 0.7, 0.4)

var pool: VfxPool = null
var decals: DecalPool = null
var debris: DebrisPool = null
var smoke_hp01: PackedFloat32Array = SMOKE_HP01
var handled: int = 0
## ART-17 set B (all optional): smoke puff ring (HIT smoke goes here instead of the pool), shield domes (ripple on HIT,
## hide on SHIELD_COLLAPSE), wreck release ease (UNTETHERED), the Core's def id (its loss is the reactor explosion) and
## the reduced-motion switch (static possess pulse and alert ring).
var puffs: SmokePuffPool = null
var domes: ShieldDomePool = null
var wreck_ease: WreckEase = null
var reactor_def: int = -1
var reduced_motion: bool = false
## ART-43: the pooled explosion lights (ART-19); a lost structure (the Core's reactor explosion included) flashes one.
var lights: ExplosionLights = null


func _init(p_pool: VfxPool = null, p_decals: DecalPool = null, p_debris: DebrisPool = null) -> void:
	pool = p_pool
	decals = p_decals
	debris = p_debris


## Effect id for an event kind; `&""` when the kind has none.
static func route(kind: int) -> StringName:
	match kind:
		SimEvent.Kind.HIT:
			return &"vfx_hit_spark"
		SimEvent.Kind.BOMB_IMPACT:
			return &"vfx_bomb_impact_s"
		SimEvent.Kind.DEATH:
			return &"vfx_explosion_ship"
		SimEvent.Kind.STRUCTURE_LOST:
			return &"vfx_explosion_structure"
		SimEvent.Kind.LAUNCHED, SimEvent.Kind.LANDING:
			return &"vfx_dust_plume"
		SimEvent.Kind.DOCKED:
			return &"vfx_dock_beam"
		SimEvent.Kind.SERVICED:
			return &"vfx_pad_lights"
		SimEvent.Kind.BUILD_DONE:
			return &"vfx_spawn_in"
		SimEvent.Kind.SHIELD_COLLAPSE:
			return &"vfx_shield_hit"
		SimEvent.Kind.POSSESSED:
			return &"vfx_possess_pulse"
		SimEvent.Kind.ALERT:
			return &"vfx_alert_ring"
	return &""


## Damage step (0 = none, 1..3) of an hp fraction against `smoke_hp01`.
static func smoke_step(hp01: float, thresholds: PackedFloat32Array) -> int:
	var step: int = 0
	for i: int in thresholds.size():
		if hp01 < thresholds[i]:
			step = i + 1
	return step


## Spawns the effects of one event; returns how many effects it spawned.
func handle(ev: SimEvent, view: SimView) -> int:
	if ev.kind == SimEvent.Kind.UNTETHERED and wreck_ease != null:
		var _r: bool = wreck_ease.released(ev.a)
	var id: StringName = route(ev.kind)
	if id == &"" or pool == null:
		return 0
	var at: Vector3 = ev.pos if ev.pos != Vector3.ZERO else view.pos(ev.a)
	if ev.kind == SimEvent.Kind.ALERT and ev.pos == Vector3.ZERO:
		return 0   # an alert without a location has no world ring
	var up: Vector3 = at.normalized()
	var scale_mult: float = 1.0
	if ev.kind == SimEvent.Kind.HIT:
		scale_mult = clampf(ev.value * HIT_SCALE_PER_DAMAGE, HIT_SCALE_PER_DAMAGE, HIT_SCALE_MAX)
	elif ev.kind == SimEvent.Kind.STRUCTURE_LOST and reactor_def >= 0 and view.def_id(ev.a) == reactor_def:
		id = &"vfx_explosion_reactor"
	var n: int = 1 if _spawn(id, ev.kind, at, scale_mult, up) else 0
	handled += 1
	if ev.kind == SimEvent.Kind.HIT:
		n += _hit_extras(ev, view, at, up)
	elif ev.kind == SimEvent.Kind.SHIELD_COLLAPSE and domes != null:
		domes.hide_dome(ev.a)
	elif ev.kind == SimEvent.Kind.BOMB_IMPACT and decals != null:
		decals.add(at, up, SCORCH_RADIUS_M)
	if debris != null:
		debris.burst(at, up, _debris_count(ev.kind))
	if ev.kind == SimEvent.Kind.STRUCTURE_LOST and lights != null:
		var _l: bool = lights.flash(at, EXPLOSION_LIGHT_COLOR)
	return n


## Reduced motion swaps the possess pulse and alert ring for static rings (no swell), 0.3 s for the pulse.
func _spawn(id: StringName, kind: int, at: Vector3, scale_mult: float, up: Vector3) -> bool:
	if reduced_motion and (kind == SimEvent.Kind.POSSESSED or kind == SimEvent.Kind.ALERT):
		return pool.spawn_static(id, at, STATIC_RING_S, scale_mult, up)
	return pool.spawn(id, at, scale_mult, up)


## Smoke at a threshold crossing (puff ring when attached, else the pooled effect) and the shield ripple.
func _hit_extras(ev: SimEvent, view: SimView, at: Vector3, up: Vector3) -> int:
	var n: int = 0
	if domes != null:
		var _rp: bool = domes.ripple(ev.a, at)
	var step: int = smoke_step(view.hp01(ev.a), smoke_hp01)
	if step == 0:
		return 0
	if puffs != null:
		puffs.emit(at, step)
		return 1
	if pool.spawn(SMOKE_ID, at, SMOKE_SCALE[mini(step, SMOKE_SCALE.size()) - 1], up):
		n += 1
	return n


static func _debris_count(kind: int) -> int:
	match kind:
		SimEvent.Kind.BOMB_IMPACT:
			return DEBRIS_BOMB
		SimEvent.Kind.DEATH:
			return DEBRIS_DEATH
		SimEvent.Kind.STRUCTURE_LOST:
			return DEBRIS_STRUCTURE
	return 0


## Handles every event of one tick's drain; returns the number of effects spawned.
func drain(events: Array[SimEvent], view: SimView) -> int:
	var n: int = 0
	for ev: SimEvent in events:
		n += handle(ev, view)
	return n
