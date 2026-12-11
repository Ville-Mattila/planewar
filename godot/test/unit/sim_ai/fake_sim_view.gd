class_name FakeSimView extends SimView
## AI-21 (05 s11.1): `SimView` over hand-filled records, so a brain is testable without a `SimWorld`. Not a contract
## (test only): each entity is one `Rec`, filled by `add` or `load_situation` (a `SituationCapture` dictionary).
## Vision is the per-entity `visible` flag of the observer's team (the capture's own rule), so `visible_to`,
## `visible_ids` and `visible_enemy_ships` answer for that one team and a friendly ship is always visible to it.

class Rec extends RefCounted:
	var id: int = 0
	var pos: Vector3 = Vector3.ZERO
	var vel: Vector3 = Vector3.ZERO
	var basis: Basis = Basis.IDENTITY
	var def: int = -1
	var owner: int = -1
	var team: int = -1
	var hp01: float = 1.0
	var fuel01: float = 1.0
	var ammo: int = 0
	var bombs: int = 0
	var rockets: int = 0
	var control: int = 0
	var possessor: int = -1
	var flags: int = 0
	var radius: float = 0.0
	var kind: int = -1
	var dock: int = 0
	var overlay: int = 0
	var ai_tag: int = 0
	var incoming: int = 0
	var visible: bool = true
	var order: OrderSpec = null

var now: int = 0
var observer_team: int = -1
var pad_id: int = 0
var pad_occupant_id: int = 0
var terrain: Terrain = null
var _recs: Dictionary[int, Rec] = {}
var _ids: PackedInt32Array = PackedInt32Array()


func add(r: Rec) -> Rec:
	_recs[r.id] = r
	var _a: bool = _ids.push_back(r.id)
	return r


## Fills the view from a `SituationCapture.capture` dictionary; returns the captured entity's id.
func load_situation(d: Dictionary) -> int:
	now = SituationCapture.inum(d, "tick")
	var me: Dictionary = SituationCapture.dict(d, "self")
	observer_team = SituationCapture.inum(me, "team")
	var _s: Rec = add(_rec(me, d.get("order")))
	for o: Variant in SituationCapture.arr(d, "others"):
		var _r: Rec = add(_rec(SituationCapture.dict_of(o), null))
	var pad: Dictionary = SituationCapture.dict(d, "pad")
	pad_id = SituationCapture.inum(pad, "id") if not pad.is_empty() else 0
	pad_occupant_id = SituationCapture.inum(pad, "occupant") if not pad.is_empty() else 0
	return SituationCapture.inum(d, "id")


static func _rec(e: Dictionary, order: Variant) -> Rec:
	var r: Rec = Rec.new()
	r.id = SituationCapture.inum(e, "id")
	r.pos = SituationCapture.vec3(SituationCapture.arr(e, "pos"))
	r.vel = SituationCapture.vec3(SituationCapture.arr(e, "vel"))
	var m: Array = SituationCapture.arr(e, "basis")
	r.basis = Basis(Vector3(SituationCapture.num_of(m[0]), SituationCapture.num_of(m[1]), SituationCapture.num_of(m[2])), Vector3(SituationCapture.num_of(m[3]), SituationCapture.num_of(m[4]), SituationCapture.num_of(m[5])),
		Vector3(SituationCapture.num_of(m[6]), SituationCapture.num_of(m[7]), SituationCapture.num_of(m[8])))
	r.def = SituationCapture.inum(e, "def")
	r.owner = SituationCapture.inum(e, "owner")
	r.team = SituationCapture.inum(e, "team")
	r.hp01 = SituationCapture.num(e, "hp01")
	r.fuel01 = SituationCapture.num(e, "fuel01")
	r.ammo = SituationCapture.inum(e, "ammo")
	r.bombs = SituationCapture.inum(e, "bombs")
	r.rockets = SituationCapture.inum(e, "rockets")
	r.control = SituationCapture.inum(e, "control")
	r.possessor = SituationCapture.inum(e, "possessor")
	r.flags = SituationCapture.inum(e, "flags")
	r.radius = SituationCapture.num(e, "radius")
	r.kind = SituationCapture.inum(e, "kind")
	r.dock = SituationCapture.inum(e, "dock")
	r.overlay = SituationCapture.inum(e, "overlay")
	r.ai_tag = SituationCapture.inum(e, "ai_tag")
	r.incoming = SituationCapture.inum(e, "incoming")
	r.visible = SituationCapture.flag(e, "visible")
	if order != null:
		r.order = SituationCapture.order_from(SituationCapture.dict_of(order))
	return r


func _r(id: int) -> Rec:
	return _recs.get(id, null)


func alive(id: int) -> bool:
	return _recs.has(id)


func pos(id: int) -> Vector3:
	var r: Rec = _r(id)
	return r.pos if r != null else Vector3.ZERO


func vel(id: int) -> Vector3:
	var r: Rec = _r(id)
	return r.vel if r != null else Vector3.ZERO


func basis(id: int) -> Basis:
	var r: Rec = _r(id)
	return r.basis if r != null else Basis.IDENTITY


func def_id(id: int) -> int:
	var r: Rec = _r(id)
	return r.def if r != null else -1


func owner(id: int) -> int:
	var r: Rec = _r(id)
	return r.owner if r != null else -1


func team(id: int) -> int:
	var r: Rec = _r(id)
	return r.team if r != null else -1


func hp01(id: int) -> float:
	var r: Rec = _r(id)
	return r.hp01 if r != null else 0.0


func fuel01(id: int) -> float:
	var r: Rec = _r(id)
	return r.fuel01 if r != null else 0.0


func ammo(id: int) -> int:
	var r: Rec = _r(id)
	return r.ammo if r != null else 0


func bombs(id: int) -> int:
	var r: Rec = _r(id)
	return r.bombs if r != null else 0


func rockets(id: int) -> int:
	var r: Rec = _r(id)
	return r.rockets if r != null else 0


func control_state(id: int) -> int:
	var r: Rec = _r(id)
	return r.control if r != null else 0


func possessor(id: int) -> int:
	var r: Rec = _r(id)
	return r.possessor if r != null else -1


func flags(id: int) -> int:
	var r: Rec = _r(id)
	return r.flags if r != null else 0


func radius(id: int) -> float:
	var r: Rec = _r(id)
	return r.radius if r != null else 0.0


func def_kind(id: int) -> int:
	var r: Rec = _r(id)
	return r.kind if r != null else -1


func dock_state(id: int) -> int:
	var r: Rec = _r(id)
	return r.dock if r != null else 0


func overlay(id: int) -> int:
	var r: Rec = _r(id)
	return r.overlay if r != null else 0


func ai_tag(id: int) -> int:
	var r: Rec = _r(id)
	return r.ai_tag if r != null else 0


func incoming_rockets(id: int) -> int:
	var r: Rec = _r(id)
	return r.incoming if r != null else 0


func order_head(id: int) -> OrderSpec:
	var r: Rec = _r(id)
	return r.order if r != null else null


func tick() -> int:
	return now


func terrain_height(dir: Vector3) -> float:
	return terrain.height_at(dir) if terrain != null else 0.0


func nearest_friendly_pad(_id: int) -> int:
	return pad_id


func pad_occupant(pad: int) -> int:
	return pad_occupant_id if pad == pad_id else 0


## Brute force over the records, by the Spatial kind bits (EntityStore.K_* ordinals: structure 0, ship 1, ground 2).
func ids_near(p: Vector3, radius_m: float, mask: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	var r2: float = radius_m * radius_m
	for id: int in _ids:
		var r: Rec = _recs[id]
		if r.kind >= 0 and (mask & (1 << r.kind)) != 0 and r.pos.distance_squared_to(p) <= r2:
			var _a: bool = out.push_back(id)
	return out


func visible_to(t: int, id: int) -> bool:
	var r: Rec = _r(id)
	return r != null and (r.team == t or (t == observer_team and r.visible))


func visible_ids(t: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for id: int in _ids:
		if visible_to(t, id):
			var _a: bool = out.push_back(id)
	return out


func visible_enemy_ships(t: int, out: PackedInt32Array) -> int:
	var n: int = 0
	var all: PackedInt32Array = ships()
	for id: int in all:
		if _recs[id].team != t and visible_to(t, id):
			if n >= out.size():
				var _g: int = out.resize(n + 1)
			out[n] = id
			n += 1
	return n


func ships() -> PackedInt32Array:
	return _of_kind(EntityStore.K_SHIP)


func structures() -> PackedInt32Array:
	return _of_kind(EntityStore.K_STRUCTURE)


func _of_kind(k: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for id: int in _ids:
		if _recs[id].kind == k:
			var _a: bool = out.push_back(id)
	out.sort()
	return out
