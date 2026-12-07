class_name WeaponVfxDriver
extends RefCounted
## Drives `WeaponVfx` from the projectile ids `ProjectilePools.sync` draws (04 s5.2, 07 s6), without any new SimEvent:
## a slug seen for the first time is a shot start (muzzle flash at its first position), a rocket gets a muzzle flash
## on first sight and a flame refreshed every `FLAME_EVERY_SYNCS` syncs, a rail slug first seen draws the beam span.
## The local FIRE1 press calls `local_fire` at once (01 ADR-07); projectiles of `local_owner` then skip their muzzle
## flash so the shot does not flash twice. Flak bursts are NOT driven: `SimView` exposes no burst tick for a flak shell
## (`needs sim: SimView flak burst accessor`), so `WeaponVfx.flak_burst` stays unused until the Architect sizes it.
## Everything goes through `VfxPool`, so `VfxBudget` caps and the quad budget bound the output.

enum Cls { NONE, SLUG, ROCKET, RAIL, FLAK }

const FLAME_EVERY_SYNCS: int = 6
const RAIL_BEAM_S: float = 0.2     ## beam span = speed x this (the `vfx_rail_beam` life, 07 s6)
const SLUG_IDS: PackedStringArray = ["slug_light", "slug_heavy"]
const ROCKET_ID: StringName = &"rocket"
const RAIL_ID: StringName = &"rail_slug"
const FLAK_ID: StringName = &"flak_shell"

var vfx: WeaponVfx = null
var local_owner: int = -1      ## owner slot of the local player; -1 = none
var spawned: int = 0           ## effects the pool accepted since construction

var _cls: PackedByteArray = PackedByteArray()
var _seen: Dictionary = {}     ## projectile id -> syncs since its last flame
var _next: Dictionary = {}


func _init(p_vfx: WeaponVfx = null) -> void:
	vfx = p_vfx


## Effect class of a projectile def id (`projectiles.json` id).
static func classify(def_id: StringName) -> int:
	if SLUG_IDS.has(String(def_id)):
		return Cls.SLUG
	if def_id == ROCKET_ID:
		return Cls.ROCKET
	if def_id == RAIL_ID:
		return Cls.RAIL
	if def_id == FLAK_ID:
		return Cls.FLAK
	return Cls.NONE


## `defs` = the content's projectile defs in index order (`ContentDB.projectiles`).
func setup(defs: Array[ProjectileDef]) -> void:
	var _r: int = _cls.resize(defs.size())
	for i: int in defs.size():
		_cls[i] = classify(defs[i].id)


## Own shot: muzzle flash on the FIRE1 press at the hardpoint `pos`, facing `dir`.
func local_fire(pos: Vector3, dir: Vector3) -> bool:
	var ok: bool = vfx != null and vfx.muzzle(pos, dir)
	spawned += 1 if ok else 0
	return ok


## One pass over the ids just drawn; returns the effects spawned.
func observe(view: SimView, ids: PackedInt32Array) -> int:
	var n: int = 0
	for id: int in ids:
		var i: int = view.def_id(id) - DefRanges.PROJECTILE_BASE
		var c: int = _cls[i] if i >= 0 and i < _cls.size() else Cls.NONE
		if c == Cls.NONE or c == Cls.FLAK:
			continue
		var age: int = _seen.get(id, -1)
		_next[id] = 0 if age < 0 or age >= FLAME_EVERY_SYNCS else age + 1
		n += _emit(view, id, c, age)
	var t: Dictionary = _seen
	_seen = _next
	_next = t
	_next.clear()
	spawned += n
	return n


func _emit(view: SimView, id: int, c: int, age: int) -> int:
	if vfx == null:
		return 0
	var p: Vector3 = view.pos(id)
	var v: Vector3 = view.vel(id)
	var speed: float = v.length()
	var fwd: Vector3 = v / speed if speed > 0.0 else p.normalized()
	var n: int = 0
	var fresh: bool = age < 0
	if c == Cls.RAIL:
		return 1 if fresh and vfx.rail_beam(p, p + fwd * speed * RAIL_BEAM_S) else 0
	if fresh and (local_owner < 0 or view.owner(id) != local_owner) and vfx.muzzle(p, fwd):
		n += 1
	if c == Cls.ROCKET and (fresh or age >= FLAME_EVERY_SYNCS) and vfx.rocket_flame(p, -fwd):
		n += 1
	return n
