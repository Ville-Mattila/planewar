class_name CameraRig extends Node
## UX-67, 06 s5.1 / s5.4 / s5.5: the match's camera rig. Hosts the UX-14 `TransitionPlayer`, `NearFarPolicy` and `DeathCam`
## over the UX-60 `ChaseCameraDriver` (Chase tier) and the UX-44 `CameraIntentDriver` (Tactical / Commander orbit tiers), and
## owns the Camera3D (`MatchView.camera_hook` = `step`). Every Chase / Tactical / Commander change the app makes plays a move:
## possess (on the request, 06 s5.4: hides the round trip), release, the Tactical <-> Commander snap, the death cam's
## hand-back to the orbit view. A rejected possess plays the active POSSESS back (`TransitionPlayer.reverse`) and raises
## `reason_toast` once ("Piloted by <name>"). Both endpoints are passed live every frame. Input is never gated on a move
## (01 s4.4). Reduced motion: the 0.2 s fade-and-cut, no orbit in the death cam. Port of the UX-02 spike `Sux2Rig`.

signal tier_changed(tier: int)
signal transition_finished(kind: int)
signal reason_toast(text: String)
signal death_cam_done(wreck: Vector3)    ## the hold is over: the UI may show the chooser (06 s7.6)

enum Tier { CHASE, TACTICAL, COMMANDER }
enum Src { CHASE, ORBIT, FROZEN }

const TOAST_PILOTED: StringName = &"hud.toast.piloted_by"
const TOAST_DENIED: StringName = &"hud.toast.cannot_possess"

var tier: Tier = Tier.TACTICAL
var driver: ChaseCameraDriver = null
var orbit: CameraIntentDriver = null
var camera: Camera3D = null
var match_ctl: MatchController = null
var player: TransitionPlayer = TransitionPlayer.new()
var death: DeathCam = DeathCam.new()
var near_far: NearFarPolicy = NearFarPolicy.new()
var xform: Transform3D = Transform3D.IDENTITY
var fov: float = 70.0
var near: float = 0.3
var far: float = CamMath.FAR_PLANE
var fade: float = 0.0                         ## black overlay alpha (reduced motion), drawn by `CameraOverlay`
var names: Dictionary = {}                    ## slot -> roster name for the reason toast; empty = "Player N"
var toasts: int = 0                           ## reason toasts raised
var reduced_motion: bool = false:
	set(on):
		reduced_motion = on
		_apply_reduced()

var _tuning: CameraTuning = null
var _src_from: Src = Src.ORBIT
var _src_to: Src = Src.ORBIT
var _frozen: Transform3D = Transform3D.IDENTITY
var _frozen_fov: float = 70.0
var _orbit_fov: float = 70.0
var _own: int = 0                             ## the entity the local slot pilots (accepted), 0 = none
var _pending: int = 0                         ## the entity a POSSESS move is heading for before the sim confirmed it
var _death_on: bool = false
var _wreck: Vector3 = Vector3.ZERO
var _last_pose: Transform3D = Transform3D.IDENTITY
var _primed: bool = false
var _world: SimWorld = null


## Wires the match, the orbit driver (its camera supplies screen rays; the rig writes the transform last) and the content.
func bind(mc: MatchController, orbit_driver: CameraIntentDriver, cam: Camera3D, content: ContentSet,
		tuning: CameraTuning = null) -> void:
	match_ctl = mc
	orbit = orbit_driver
	camera = cam
	_tuning = tuning if tuning != null else CameraTuning.load_file()
	_make_player()
	death = DeathCam.new(_tuning)
	death.ground_radius = _ground_radius
	var fov_spec: float = ChaseController.SPEC_DEFAULTS["fov_deg"]
	_orbit_fov = _tuning.num("chase", "fov_deg", fov_spec)
	fov = _orbit_fov
	driver = ChaseCameraDriver.new()
	driver.chase = ChaseController.new(_tuning)
	driver.hold_released = true
	driver.write_camera = false
	add_child(driver)
	driver.bind(mc, orbit, cam, content)
	driver.set_process(false)
	_apply_reduced()
	orbit.tier_hook = _on_tier_toggle
	var _a: int = mc.possess_requested.connect(on_possess_requested)
	var _b: int = mc.possess_rejected.connect(on_possess_rejected)
	var _c: int = mc.possession_changed.connect(_on_possession_changed)
	_on_possession_changed(mc.possessed_id)


func _make_player() -> void:
	player = TransitionPlayer.new(_tuning)
	near_far = player.near_far
	player.ground_radius = _ground_radius
	player.reduced = reduced_motion


func _apply_reduced() -> void:
	player.reduced = reduced_motion
	death.reduced_motion = reduced_motion
	if driver != null:
		driver.chase.reduced_motion = reduced_motion


func is_moving() -> bool:
	return player.is_active()


func in_death_cam() -> bool:
	return _death_on


## The local player asked for `id`: the POSSESS move starts now, before the sim answers (06 s5.4).
func on_possess_requested(id: int) -> void:
	if match_ctl == null or not match_ctl.is_running() or not match_ctl.view().alive(id) or not driver.prepare(id):
		return
	_end_death()
	_pending = id
	var _f: bool = driver.follow_now(0.0)
	_begin(TransitionPlayer.Kind.POSSESS, Src.ORBIT, Src.CHASE)
	_set_tier(Tier.CHASE)


## The sim refused `id`: a POSSESS still playing is reversed (kind checked first), the reason toast shows once.
func on_possess_rejected(id: int, result: CommandResult) -> void:
	if _pending == id and player.is_active() and player.kind == TransitionPlayer.Kind.POSSESS:
		_freeze()
		_src_from = Src.FROZEN
		_src_to = Src.ORBIT
		player.reverse(_frozen, orbit.controller.pose())
		_set_tier(_orbit_tier())
	elif _pending == id and _own != id:
		_freeze()
		_begin(TransitionPlayer.Kind.RELEASE, Src.CHASE, Src.ORBIT)   # the move ended before the answer: play back as a release
		_set_tier(_orbit_tier())
	if _pending == id:
		_pending = 0
	toasts += 1
	reason_toast.emit(_reason(id, result))


## One frame (the `MatchView.camera_hook`): both controllers always run, then the move, the death cam or the tier pose.
func step(dt: float) -> void:
	_check_death()
	orbit.controller.ground_h = _gh(orbit.controller.d_f)
	driver.step(dt)
	if driver.is_chase():
		_last_pose = Transform3D(driver.chase.xform.basis, match_ctl.view().pos(driver.followed_id()))
	if _death_on:
		_step_death(dt)
	elif player.is_active():
		_step_move(dt)
	else:
		_idle()
	_primed = true
	_apply()


func _step_move(dt: float) -> void:
	player.step(dt, _pose_of(_src_from), _pose_of(_src_to), _fov_of(_src_from), _fov_of(_src_to))
	xform = player.xform
	fov = player.fov
	near = player.near
	far = near_far.far_m
	fade = player.fade
	if not player.is_active():
		_move_done()


func _move_done() -> void:
	if tier != Tier.CHASE and _own == 0:
		driver.drop()
	transition_finished.emit(player.kind)


func _idle() -> void:
	fade = 0.0
	var chase_on: bool = tier == Tier.CHASE and driver.is_chase()
	xform = driver.chase.xform if chase_on else orbit.controller.pose()
	fov = driver.chase.fov if chase_on else _orbit_fov
	var p: Vector2 = near_far.planes(tier, xform.origin.length() - _ground_radius(xform.origin.normalized()))
	near = p.x
	far = p.y


func _apply() -> void:
	if camera == null:
		return
	camera.global_transform = xform
	camera.fov = fov
	camera.near = near
	camera.far = far


# --- possession ------------------------------------------------------------------------------------------------------

func _on_possession_changed(id: int) -> void:
	if _sync_world():
		if id != 0:
			_own = id
			var _f: bool = driver.prepare(id) and driver.follow_now(0.0)   # the swap dropped the follow (APP-03)
			_set_tier(Tier.CHASE)
		return
	if id != 0:
		_own = id
		if _pending == id:
			_pending = 0               # the sim confirmed it: the move is already under way
			return
		if not _primed:
			_set_tier(Tier.CHASE)      # a load: the camera starts in the Chase tier, no move
			return
		on_possess_requested(id)
		_pending = 0
		return
	var prev: int = _own
	_own = 0
	_pending = 0
	if prev == 0:
		return
	if not match_ctl.view().alive(prev) or match_ctl.removed_is_death(prev):   # online a death arrives before the view drops it
		_enter_death()
	else:
		_release(prev)


func _release(id: int) -> void:
	var v: SimView = match_ctl.view()
	var dir: Vector3 = v.pos(id).normalized()
	orbit.controller.ground_h = _gh(dir)
	var agl: float = _tuning.num("orbit", "release_agl_m", OrbitController.HOME_ALTITUDE)
	orbit.controller.set_focus(dir, _heading_of(dir, -v.basis(id).z, v.basis(id).y), orbit.controller.ground_h + agl)
	orbit.controller.follow(dir, false)
	_begin(TransitionPlayer.Kind.RELEASE, Src.CHASE, Src.ORBIT)
	_set_tier(_orbit_tier())


## A save / load swaps the world: every move, pending request and death cam of the old one ends, the camera cuts.
func _sync_world() -> bool:
	if match_ctl.world() == _world:
		return false
	_world = match_ctl.world()
	_own = 0
	_pending = 0
	_death_on = false
	death.end()
	driver.drop()
	_make_player()
	_set_tier(_orbit_tier())
	_primed = false
	return true


func _check_death() -> void:
	if _sync_world():
		return
	if _own != 0 and match_ctl.is_running() and (not match_ctl.view().alive(_own) or match_ctl.removed_is_death(_own)):
		_own = 0
		_pending = 0
		_enter_death()


func _enter_death() -> void:
	_death_on = true
	_wreck = _last_pose.origin
	var cam: Transform3D = xform if _primed else driver.chase.xform
	driver.drop()
	death.begin(_wreck, cam)
	_set_tier(Tier.CHASE)


func _step_death(dt: float) -> void:
	death.update(dt)
	xform = death.xform
	near = near_far.planes(Tier.CHASE, xform.origin.length() - _ground_radius(xform.origin.normalized())).x
	far = near_far.far_m
	fade = 0.0
	if death.is_done():
		death_cam_done.emit(_wreck)
		_hand_back()


## The hold is over: the orbit view takes the camera back from the death pose (a RELEASE move).
func _hand_back() -> void:
	_freeze()
	death.end()
	_death_on = false
	var dir: Vector3 = _wreck.normalized()
	orbit.controller.ground_h = _gh(dir)
	var agl: float = _tuning.num("orbit", "release_agl_m", OrbitController.HOME_ALTITUDE)
	orbit.controller.set_focus(dir, OrbitMath.north_heading(dir), orbit.controller.ground_h + agl)
	_begin(TransitionPlayer.Kind.RELEASE, Src.FROZEN, Src.ORBIT)
	_set_tier(_orbit_tier())


func _end_death() -> void:
	if _death_on:
		_freeze()
		death.end()
		_death_on = false


# --- tier switch -----------------------------------------------------------------------------------------------------

## Tactical <-> Commander (CAM_TIER_TOGGLE): the 0.35 s snap to `altitude` at the current focus.
func _on_tier_toggle(altitude: float) -> void:
	if tier == Tier.CHASE or _death_on:
		return
	_freeze()
	orbit.controller.set_focus(orbit.controller.d_f, orbit.controller.h, altitude)
	_set_tier(_orbit_tier())
	_begin(TransitionPlayer.Kind.SNAP, Src.FROZEN, Src.ORBIT)


## UX-69 (06 s7.4): an alert-row or chooser jump: the orbit focus goes to `dir` (altitude kept when `altitude_m` <= 0) over a
## JUMP move. Ignored in the Chase tier and during the death cam.
func jump_to(dir: Vector3, altitude_m: float = -1.0) -> void:
	if tier == Tier.CHASE or _death_on:
		return
	_freeze()
	var c: OrbitController = orbit.controller
	c.set_focus(dir, c.h, altitude_m if altitude_m > 0.0 else c.altitude())
	_set_tier(_orbit_tier())
	_begin(TransitionPlayer.Kind.JUMP, Src.FROZEN, Src.ORBIT)


# --- moves -----------------------------------------------------------------------------------------------------------

func _begin(k: TransitionPlayer.Kind, from: Src, to: Src) -> void:
	var src: Src = from
	if src == Src.FROZEN or player.is_active() or _death_on:
		if src != Src.FROZEN:
			_freeze()
		src = Src.FROZEN
	_src_from = src
	_src_to = to
	player.start(k, _pose_of(src), _pose_of(to))
	xform = player.xform


func _freeze() -> void:
	_frozen = xform
	_frozen_fov = fov


func _pose_of(src: Src) -> Transform3D:
	match src:
		Src.CHASE:
			return driver.chase.xform
		Src.ORBIT:
			return orbit.controller.pose()
	return _frozen


func _fov_of(src: Src) -> float:
	match src:
		Src.CHASE:
			return driver.chase.fov
		Src.ORBIT:
			return _orbit_fov
	return _frozen_fov


func _set_tier(t: Tier) -> void:
	if t != tier:
		tier = t
		tier_changed.emit(int(t))


func _orbit_tier() -> Tier:
	return Tier.TACTICAL if orbit.controller.is_tactical() else Tier.COMMANDER


func _heading_of(dir: Vector3, fwd: Vector3, up: Vector3) -> Vector3:
	var hd: Vector3 = CamMath.perp(fwd, dir)
	if hd.length_squared() < 1e-6:
		hd = CamMath.perp(-up, dir)
	if hd.length_squared() < 1e-6:
		return OrbitMath.north_heading(dir)
	return hd.normalized()


func _reason(id: int, result: CommandResult) -> String:
	if result.code == CommandResult.Code.REJECTED_ALREADY_POSSESSED:
		var slot: int = match_ctl.view().possessor(id)
		return tr(TOAST_PILOTED).format({"name": PilotedBadges.name_of(slot, names)})
	return tr(TOAST_DENIED)


func _gh(dir: Vector3) -> float:
	return match_ctl.terrain().height_at(dir)


func _ground_radius(dir: Vector3) -> float:
	return Sphere.PLANET_RADIUS + _gh(dir)
