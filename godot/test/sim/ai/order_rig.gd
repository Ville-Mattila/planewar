class_name OrderRig extends RefCounted
## AI-59 fixture: a flat-datum world on the shipped defs with the shipped driver (`AiSession.make`: every class brain and
## overlay), units placed by metres of arc along +Y from +X (`Ai16Kit.dir_at`), orders of player 0 and counters of the
## ORDER_DONE / ORDER_FAILED events per unit.

const HZ: int = 30
const MAP_DIR: String = "res://content/maps/cradle"

var w: SimWorld
var d: AiDriver
var done: Dictionary = {}     ## unit id -> Array[int] of completed order kinds, in order
var failed: Dictionary = {}   ## unit id -> Array[int] of OrderFail reasons, in order


static func content() -> ContentSet:
	return Ai16Kit.content()


static func rule(key: String) -> float:
	return float(content().order_rules.raw[key])


static func new_driver(t: Terrain) -> AiDriver:
	var dr: AiDriver = AiSession.make(content(), t, MAP_DIR, Rng.new(5), PackedInt32Array([0, 1]))
	assert(dr != null, AiSession.last_error)
	return dr


static func make(seed_value: int = 59) -> OrderRig:
	var r: OrderRig = OrderRig.new()
	r.w = Ai16Kit.world(seed_value)
	r.d = new_driver(r.w.terrain())
	r.w.set_ai_hook(r.d)
	return r


## The world of `r` saved and loaded into a fresh driver.
static func load_copy(r: OrderRig) -> OrderRig:
	var o: OrderRig = OrderRig.new()
	o.d = new_driver(r.w.terrain())
	o.w = SimWorld.deserialize(r.w.serialize(), content(), o.d)
	assert(o.w != null)
	return o


func is_ship(def: StringName) -> bool:
	return Ai14Kit.ship(def) != null


func at(east: float, north: float = 0.0, agl: float = 0.0) -> Vector3:
	return DartKit.above(w, Ai16Kit.dir_at(east, north), agl)


## A unit of `team`: a ship flies east at `agl` and `speed`, anything else stands on the ground.
func unit(def: StringName, team: int, east: float, north: float = 0.0, agl: float = 300.0, speed: float = 90.0) -> int:
	if not is_ship(def):
		return Ai16Kit.put(w, def, team, east, north)
	var p: Vector3 = at(east, north, agl)
	var fwd: Vector3 = DartKit.heading(p, at(east + 100.0, north))
	return DartKit.spawn(w, def, team, p, fwd * speed, fwd)


func order(id: int, kind: OrderSpec.Kind, target: int = 0, point: Vector3 = Vector3.ZERO, queue: bool = false) -> void:
	DartKit.order(w, id, OrderSpec.make(kind, target, point, OrderSpec.FLAG_QUEUE if queue else 0))


func step(n: int = 1) -> void:
	for _i: int in n:
		w.step()
		for e: SimEvent in w.drain_events():
			if e.kind == SimEvent.Kind.ORDER_DONE:
				_note(done, e.a, int(e.value))
			elif e.kind == SimEvent.Kind.ORDER_FAILED:
				_note(failed, e.a, e.extra[0])


## Steps until `cond` (no arguments) holds; the ticks taken, or -1.
func until(cond: Callable, max_ticks: int) -> int:
	for k: int in max_ticks:
		if cond.call():
			return k
		step()
	return -1


func fly(id: int) -> void:
	var _r: CommandResult = w.apply_command(Command.possess(0, id))


func let_go() -> void:
	var _r: CommandResult = w.apply_command(Command.release(0))


## No route leads to (or from) the ground at `p`: every path cell round it is blocked.
func wall_in(p: Vector3) -> void:
	for c: int in Sphere.neighbours8(PathGrid.cell_of(p.normalized()), PathGrid.N):
		w._pathing.set_weight(c, PathGrid.W_BLOCKED)


func kill(id: int) -> void:
	w._applier.kill(EntityId.slot(id))


## The standing head's kind, -1 for none (AUTO).
func head(id: int) -> int:
	var h: OrderSpec = w.view().order_head(id)
	return h.kind if h != null else -1


func done_of(id: int) -> Array:
	return done.get(id, [])


func failed_of(id: int) -> Array:
	return failed.get(id, [])


func flat(id: int, p: Vector3) -> float:
	return GroundFollower.flat(w.view().pos(id), p)


static func _note(m: Dictionary, id: int, v: int) -> void:
	var a: Array = m.get(id, [])
	a.append(v)
	m[id] = a
