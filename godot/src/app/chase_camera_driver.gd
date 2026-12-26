class_name ChaseCameraDriver extends Node
## Camera tier switch of the match (UX-60; 06 s5.2, R0 C1-01): while the local slot possesses an entity the Chase tier
## (`ChaseController`) is fed that entity's render pose every frame and writes the Camera3D; on release (or when the
## possessed entity is gone) the OrbitController of the `CameraIntentDriver` takes the camera back. A hard cut both ways
## on its own; UX-67's `CameraRig` hosts it and plays the UX-14 transitions on top (`prepare`, `hold_released`, `drop`,
## `follow_now`). Ground units are framed from their def size (`GROUND_FRAME_K`). UX-59: the visible
## structures go to the chase controller as plain data (mesh origin and size), so the camera stays outside them. The pose is `MatchController.render_pose(alpha())` (two-tick interpolation until
## `Prediction.render_state` exists, NET-18); velocity and boost come from the SimView. Tuning: camera.json through
## `CameraTuning`. Not an autoload; `app` owns one per match. It turns the orbit driver's own `_process` off and steps it.

## UX-67: 06:456's rule for a def with no `presentation.camera.chase_distance_m` of its own, as D0 = K x bounding_radius
## (35 x bounding / 6 for ships, the Dart's 35 m at 6 m): a Siege Crawler (bounding 7) is framed from 41 m, outside the hull.
const GROUND_FRAME_K: float = 35.0 / 6.0
## UX-59: a structure farther than this from the followed unit cannot reach the camera and is not passed on.
const STRUCTURE_SKIP_M: float = 500.0

var chase: ChaseController = ChaseController.new(CameraTuning.load_file())
var hold_released: bool = false       ## UX-67: keep following a released entity until `drop()` (the RELEASE transition's endpoint)
var write_camera: bool = true          ## UX-67: false when a CameraRig places the camera from `chase.xform`
var camera: Camera3D
var orbit: CameraIntentDriver
var match_ctl: MatchController

var _content: ContentSet
var _id: int = 0                      ## the entity the Chase tier follows, 0 = Tactical / Commander (orbit)
var _unit_mesh: Vector2 = Vector2.ZERO   ## (circumradius, roof height) of the drawn structure mesh at radius 1
var _seen_view: SimView = null        ## K24: the structure list is re-read once per sim tick and world
var _seen_tick: int = -1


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
	var box: AABB = PlaceholderMeshes.mesh_for(DefRanges.K_STRUCTURE).get_aabb()
	_unit_mesh = Vector2(maxf(absf(box.position.x), absf(box.end.x)), box.end.y)
	_seen_view = null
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
	if follow_now(dt) and write_camera and camera != null:
		camera.global_transform = chase.xform
		camera.fov = chase.fov


## Feeds `ChaseController` the followed entity (`dt` 0 = place it without time passing); false while none is followed.
## The possessed entity comes as `render_pose(alpha)`, an entity only requested (UX-67) or just released from the view.
func follow_now(dt: float) -> bool:
	if _id == 0 or match_ctl == null or not match_ctl.is_running():
		return false
	var v: SimView = match_ctl.view()
	if not v.alive(_id):
		_id = 0
		return false
	var pose: Transform3D = Transform3D(v.basis(_id), v.pos(_id))
	if _id == match_ctl.possessed_id:
		pose = match_ctl.render_pose(match_ctl.alpha())
	_feed_structures(v, pose.origin)
	chase.follow(pose.origin, -pose.basis.z, pose.basis.y, v.vel(_id), v.boost_state(_id) == 1)
	chase.update(dt)
	return true


## UX-59: what the camera must stay out of near the followed unit, as plain data: the whole drawn mesh of a structure
## (and structure wreck) the local team sees, or only the tower block of a pad structure (its deck is the floor).
func _feed_structures(v: SimView, at: Vector3) -> void:
	if v == _seen_view and v.tick() == _seen_tick:
		return
	_seen_view = v
	_seen_tick = v.tick()
	var team: int = match_ctl.setup.slot_of(match_ctl.local_slot()).team
	var base: PackedVector3Array = PackedVector3Array()
	var size: PackedVector2Array = PackedVector2Array()
	for ids: PackedInt32Array in [v.structures(), v.wrecks()]:
		for id: int in ids:
			var p: Vector3 = v.pos(id)
			var did: int = v.def_id(id)
			if p.distance_squared_to(at) > STRUCTURE_SKIP_M * STRUCTURE_SKIP_M or DefRanges.kind_of(did) != DefRanges.K_STRUCTURE \
					or not v.visible_to(team, id):
				continue
			var r: float = maxf(v.radius(id), 1.0)
			if _content.structures[did - DefRanges.STRUCTURE_BASE].pad_radius_m > 0.0:
				var _b: bool = base.push_back(p + v.basis(id) * Vector3(0.0, 0.0, PlaceholderMeshes.PAD_BLOCK_Z * r))
				var _s: bool = size.push_back(Vector2(PlaceholderMeshes.PAD_BLOCK_HALF.length(),
						PlaceholderMeshes.PAD_DECK_TOP + PlaceholderMeshes.PAD_BLOCK_HEIGHT) * r)
			else:
				var _b: bool = base.push_back(p)
				var _s: bool = size.push_back(_unit_mesh * r)
	chase.set_structures(base, size)


## The entity the Chase tier follows (possessed, requested or held after a release), 0 = none.
func followed_id() -> int:
	return _id


## UX-67: sets the Chase tier up for `id` before the sim confirms the possession (06 s5.4: possess starts on the intent).
func prepare(id: int) -> bool:
	_setup_chase(id)
	return _id == id


## Ends the Chase tier (a rejected possess, the end of a RELEASE transition).
func drop() -> void:
	_id = 0


func _on_possession_changed(id: int) -> void:
	if id != 0 and id == _id:
		return   # prepared on the request (UX-67): the chase spring keeps running
	if id == 0 and hold_released and _id != 0:
		return   # the rig drops it when the RELEASE transition ends
	_id = 0
	if id == 0 or match_ctl == null or not match_ctl.is_running():
		return
	_setup_chase(id)


func _setup_chase(id: int) -> void:
	if match_ctl == null or not match_ctl.is_running():
		return
	var v: SimView = match_ctl.view()
	if not v.alive(id):
		return
	var did: int = v.def_id(id)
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
			pres = _framed(gd.presentation.raw if gd.presentation != null else {}, gd.bounding_radius)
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


## A ground unit's presentation with D0 from its size when the def names none (UX-66 finding: the Crawler's chase
## camera sat inside the hull at the 18 m GROUND default).
static func _framed(raw: Dictionary, bounding_radius: float) -> Dictionary:
	if CameraTuning.chase_distance(raw, 0.0) > 0.0:
		return raw
	var out: Dictionary = raw.duplicate(true)
	var cam: Dictionary = {}
	cam["chase_distance_m"] = roundf(GROUND_FRAME_K * bounding_radius)
	out["camera"] = cam
	return out


func _ground_radius(dir: Vector3) -> float:
	return Sphere.PLANET_RADIUS + match_ctl.terrain().height_at(dir)
