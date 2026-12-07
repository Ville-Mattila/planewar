class_name Sux2Flight extends RefCounted
## UX-02 (S-UX-2) harness ship: the real `Kinematics.step_ship` with the content Dart (ships.json), stepped at
## rules.tick_hz and interpolated for render (06 s5.2: the camera follows the interpolated pose, never raw ticks).
## Test code may reach the sim; the camera lane code (src/camera) never does. Not shipped.

const DEFS: String = "res://content/defs/"

var def: ShipDef
var common: FlightCommonDef
var rules: RulesDef
var terrain: Terrain
var state: ShipState = ShipState.new()
var input: PilotInput = PilotInput.new()
var tick_dt: float = 1.0 / 30.0
var ticks: int = 0
var p: Vector3 = Vector3.ZERO          ## render-interpolated
var fwd: Vector3 = Vector3.FORWARD
var up: Vector3 = Vector3.UP
var v: Vector3 = Vector3.ZERO

var _acc: float = 0.0
var _prev_p: Vector3 = Vector3.ZERO
var _prev_q: Quaternion = Quaternion.IDENTITY
var _prev_v: Vector3 = Vector3.ZERO


func setup(t: Terrain, ship_index: int = 0) -> void:
	terrain = t
	var ships: Dictionary = _json("ships.json")
	var list: Array = ships.get("ships", [])
	def = ShipDef.from_dict(list[ship_index] as Dictionary)
	common = FlightCommonDef.from_dict(ships.get("flight_common", {}) as Dictionary)
	rules = RulesDef.from_dict(_json("rules.json"))
	tick_dt = 1.0 / float(rules.tick_hz)


## Place the ship `agl` m above ground at `dir`, flying along the tangent `heading` at `speed`.
func spawn(dir: Vector3, agl: float, heading: Vector3, speed: float) -> void:
	var n: Vector3 = dir.normalized()
	state = ShipState.new()
	state.p = n * (Sphere.PLANET_RADIUS + terrain.height_at(n) + agl)
	state.fwd = CamMath.perp(heading, n).normalized()
	state.up = n
	state.v = state.fwd * speed
	state.fuel = def.fuel_s
	state.flip_time = -def.flip_cooldown_s
	state.boost_time = -def.boost_cooldown_s
	_acc = 0.0
	_snapshot()
	_render(1.0)


func boosting() -> bool:
	return state.boost_time > 0.0


func ground_radius(dir: Vector3) -> float:
	return Sphere.PLANET_RADIUS + terrain.height_at(dir)


## Advance real time dt: whole sim ticks with `input`, then the render pose at the leftover fraction.
func advance(dt: float) -> void:
	_acc += dt
	while _acc >= tick_dt:
		_acc -= tick_dt
		_snapshot()
		var _r: ShipState = Kinematics.step_ship(state, input, def, common, rules, terrain, tick_dt)
		ticks += 1
		input.buttons &= ~(PilotInput.BOOST | PilotInput.FLIP | PilotInput.RELEASE)
	_render(_acc / tick_dt)


func _snapshot() -> void:
	_prev_p = state.p
	_prev_q = _quat(state.fwd, state.up)
	_prev_v = state.v


func _render(alpha: float) -> void:
	p = _prev_p.lerp(state.p, alpha)
	var q: Quaternion = _prev_q.slerp(_quat(state.fwd, state.up), alpha).normalized()
	var b: Basis = Basis(q)
	fwd = -b.z
	up = b.y
	v = _prev_v.lerp(state.v, alpha)


static func _quat(f: Vector3, u: Vector3) -> Quaternion:
	var z: Vector3 = -f.normalized()
	var y: Vector3 = CamMath.perp(u, -z).normalized()
	return Basis(y.cross(z), y, z).get_rotation_quaternion()


static func _json(file: String) -> Dictionary:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(DEFS + file))
	if raw is Dictionary:
		return raw
	push_error("Sux2Flight: %s did not parse" % file)
	return {}
