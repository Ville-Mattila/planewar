class_name ChaseCameraDriver extends Node
## Camera tier switch of the match (UX-60; 06 s5.2, R0 C1-01): while the local slot possesses an entity the Chase tier
## (`ChaseController`) is fed that entity's render pose every frame and writes the Camera3D; on release (or when the
## possessed entity is gone) the OrbitController of the `CameraIntentDriver` takes the camera back. A hard cut both ways
## until UX-14's TransitionPlayer. The pose is `MatchController.render_pose(alpha())` (two-tick interpolation until
## `Prediction.render_state` exists, NET-18); velocity and boost come from the SimView. Tuning: camera.json through
## `CameraTuning`. Not an autoload; `app` owns one per match. It turns the orbit driver's own `_process` off and steps it.

var chase: ChaseController = ChaseController.new(CameraTuning.load_file())
var camera: Camera3D
var orbit: CameraIntentDriver
var match_ctl: MatchController

var _content: ContentSet
var _id: int = 0                      ## the entity the Chase tier follows, 0 = Tactical / Commander (orbit)


## Wires the match, the orbit driver (its camera stays the output) and the content that holds the unit defs.
func bind(mc: MatchController, orbit_driver: CameraIntentDriver, cam: Camera3D, content: ContentSet) -> void:
	if match_ctl != null and match_ctl.possession_changed.is_connected(_on_possession_changed):
		match_ctl.possession_changed.disconnect(_on_possession_changed)   # a rebind never double-connects
	match_ctl = mc
	orbit = orbit_driver
	camera = cam
	_content = content
	orbit.set_process(false)
	chase.ground_radius = _ground_radius
	var _e: int = mc.possession_changed.connect(_on_possession_changed)
	_on_possession_changed(mc.possessed_id)


func _process(delta: float) -> void:
	step(delta)


func is_chase() -> bool:
	return _id != 0


## One frame: the orbit controller always advances (held pan, smoothing); the Chase tier overrides the camera while it owns it.
func step(dt: float) -> void:
	if orbit != null:
		orbit.step(dt)
	if _id == 0 or match_ctl == null or not match_ctl.is_running():
		return
	var v: SimView = match_ctl.view()
	if not v.alive(_id):
		_id = 0
		return
	var pose: Transform3D = match_ctl.render_pose(match_ctl.alpha())
	chase.follow(pose.origin, -pose.basis.z, pose.basis.y, v.vel(_id), v.boost_state(_id) == 1)
	chase.update(dt)
	if camera != null:
		camera.global_transform = chase.xform
		camera.fov = chase.fov


func _on_possession_changed(id: int) -> void:
	_id = 0
	if id == 0 or match_ctl == null or not match_ctl.is_running():
		return
	var did: int = match_ctl.view().def_id(id)
	var kind: int = DefRanges.kind_of(did)
	var pres: Dictionary = {}
	var v_cruise: float = INF
	var v_dive: float = INF
	var mode: ChaseController.Mode = ChaseController.Mode.FLIGHT
	match kind:
		DefRanges.K_SHIP:
			var sd: ShipDef = _content.ships[did - DefRanges.SHIP_BASE]
			pres = sd.presentation.raw if sd.presentation != null else {}
			v_cruise = sd.v_cruise
			v_dive = sd.v_dive_max
		DefRanges.K_GROUND:
			var gd: GroundUnitDef = _content.ground_units[did - DefRanges.GROUND_BASE]
			pres = gd.presentation.raw if gd.presentation != null else {}
			mode = ChaseController.Mode.GROUND
		DefRanges.K_STRUCTURE:
			var st: StructureDef = _content.structures[did - DefRanges.STRUCTURE_BASE]
			pres = st.presentation.raw if st.presentation != null else {}
			mode = ChaseController.Mode.TURRET
		_:
			return
	chase.set_mode(mode)
	chase.set_ship(v_cruise, v_dive, pres)   # also resets: the first frame snaps (hard cut)
	_id = id


func _ground_radius(dir: Vector3) -> float:
	return Sphere.PLANET_RADIUS + match_ctl.terrain().height_at(dir)
