class_name ProjectilePools
extends Node3D
## Projectile tracers (03 s7.10): six MultiMeshes, one per cube face, so a face entirely behind the horizon is culled
## whole (MultiMesh has no per-instance culling in Compatibility, R2 s2.2). Each draws crossed quads stretched along
## the velocity, team-tinted. Capacity per face = the tier's `projectile_pool` (worst case: every projectile in one
## face); `vfx_tracer` length = speed x 0.02 s (07 s6).

const FACES: int = 6
const TRACER_S: float = 0.02
const MIN_LENGTH_M: float = 0.6        ## 03 s7.10 "0.6 m elongated quad"
const WIDTH_M: float = 0.3
## Batch shots farther than this from the camera are not drawn (the range `MatchView` queries `projectiles_near` with).
const REMOTE_RANGE_M: float = 3000.0
## Used when the view has no team for a projectile id (SimView.team covers entities only).
const NEUTRAL: Color = Color(1.0, 0.91, 0.66)

var faces: Array[MultiMeshPool] = []
var weapon_driver: WeaponVfxDriver = null   ## optional (ART-42): fed the drawn ids so shots get muzzle / flame / beam
var dropped: int = 0   ## projectiles skipped in the last sync because a face pool was full
var remote_shots: int = 0   ## NET-67: batch shots of a NetSimView drawn in the last sync
var bursts: int = 0         ## flak bursts of batch shots handed to the vfx since setup
var _shot_pos: PackedVector3Array = PackedVector3Array()
var _shot_vel: PackedVector3Array = PackedVector3Array()
var _shot_info: PackedInt32Array = PackedInt32Array()
var _burst_pos: PackedVector3Array = PackedVector3Array()

var _team_color: PackedColorArray = PackedColorArray()


func setup(capacity_per_face: int) -> void:
	var mat: ShaderMaterial = PoolMaterials.additive_material()
	for f: int in FACES:
		var p: MultiMeshPool = MultiMeshPool.new()
		p.name = "Face%d" % f
		p.setup(PlaceholderMeshes.crossed_quads(), mat, capacity_per_face)
		add_child(p)
		faces.append(p)
	for t: int in UnitMaterialCache.TEAM_COUNT:
		var _a: bool = _team_color.push_back(UnitMaterialCache.team_color(t))


## TA-31: bounds the pool to `total` projectiles (tier `projectile_pool`, per face as in setup); a downshift lowers it.
func limit_total(total: int) -> void:
	var per_face: int = maxi(1, ceili(float(total) / float(FACES)))
	for f: MultiMeshPool in faces:
		f.limit_capacity(per_face)


## Cube face of a direction (dominant axis, ties to the lower face; same rule as `Sphere`).
static func face_of(d: Vector3) -> int:
	var ax: float = absf(d.x)
	var ay: float = absf(d.y)
	var az: float = absf(d.z)
	if ax >= ay and ax >= az:
		return 0 if d.x > 0.0 else 1
	if ay >= az:
		return 2 if d.y > 0.0 else 3
	return 4 if d.z > 0.0 else 5


## Redraws all pools from `ids` (e.g. `view.projectiles_near(...)`); one transform per projectile. A `NetSimView` also
## has the shots of PROJECTILE_BATCH (slugs, flak, rail; no EntityId, never in `ids`): drawn the same way, their flak
## bursts through the weapon driver's `WeaponVfx`. Muzzle flashes stay `local_fire`'s, so an own shot is not drawn twice.
func sync(view: SimView, ids: PackedInt32Array) -> void:
	for f: MultiMeshPool in faces:
		f.begin()
	dropped = 0
	for id: int in ids:
		_push(view.pos(id), view.vel(id), view.team(id))
	var net: NetSimView = view as NetSimView
	remote_shots = 0
	if net != null:
		_push_remote(net)
	for f: MultiMeshPool in faces:
		f.commit()
	if weapon_driver != null:
		var _n: int = weapon_driver.observe(view, ids)


func _push_remote(net: NetSimView) -> void:
	var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	var range2: float = REMOTE_RANGE_M * REMOTE_RANGE_M
	for k: int in net.read_shots(_shot_pos, _shot_vel, _shot_info):
		if cam != null and cam.global_position.distance_squared_to(_shot_pos[k]) > range2:
			continue
		remote_shots += 1
		_push(_shot_pos[k], _shot_vel[k], _shot_info[k * NetSimView.SHOT_STRIDE + NetSimView.SHOT_TEAM])
	var n: int = net.read_bursts(_burst_pos)
	if weapon_driver == null or weapon_driver.vfx == null:
		return
	for k: int in n:
		if cam != null and cam.global_position.distance_squared_to(_burst_pos[k]) > range2:
			continue
		bursts += 1 if weapon_driver.vfx.flak_burst(_burst_pos[k]) else 0


func _push(p: Vector3, v: Vector3, team: int) -> void:
	var speed: float = v.length()
	var fwd: Vector3 = v / speed if speed > 0.0 else p.normalized()
	var side: Vector3 = fwd.cross(p.normalized())
	side = side.normalized() if side.length_squared() > 0.0 else fwd.cross(Vector3.UP).normalized()
	var col: Color = _team_color[team] if team >= 0 and team < _team_color.size() else NEUTRAL
	var b: Basis = Basis(side * WIDTH_M, fwd.cross(side) * WIDTH_M, fwd * maxf(MIN_LENGTH_M, speed * TRACER_S))
	if not faces[face_of(p)].push(Transform3D(b, p), col):
		dropped += 1


func draw_calls() -> int:
	var n: int = 0
	for f: MultiMeshPool in faces:
		n += f.draw_calls()
	return n


func instance_total() -> int:
	var n: int = 0
	for f: MultiMeshPool in faces:
		n += f.count
	return n
