class_name ShotHarvest extends RefCounted
## The tick's straight-line shots (gun slugs, flak shells, rail slugs; 04 s3.6, R0 C2-35) as a ShotBuffer for
## EventRouter.route_shots (PROJECTILE_BATCH) and ReplayWriter.record_tick (FrameType.PROJECTILES, NET-51). The sim keeps
## no shot list, so a shot is a ProjectileStore slot of one of those kinds whose generation was not seen on the previous
## harvest. Shooter = the projectile's shooter EntityId (a dead shooter's shot is skipped: the client spawns from the
## shooter's interpolated state); direction = the projectile's velocity relative to the shooter, quantised around the
## shooter's boresight (x right, y up, z forward = -basis.z, ProjectileBatch); weapon slot = the projectile's local
## weapon def index (& 0x7F) until combat records the mount slot; seed = the projectile slot's low byte (unique per
## shooter and tick, the client's dedupe key); flak fuse = burst tick - tick. A shot spawned and freed inside one tick is
## not seen (it hit at once; its HIT event carries the damage).
## Allocation-free per projectile: the generation table is sized once.

const KIND_BITS: int = ProjectileStore.CANISTER + 1   ## ProjectileStore.kind ordinals 0-6 (the mask's width)
const STRAIGHT_KINDS: int = (1 << ProjectileStore.SLUG) | (1 << ProjectileStore.FLAK) | (1 << ProjectileStore.RAIL)

var buffer: ShotBuffer = ShotBuffer.new()
var _seen: PackedInt32Array = PackedInt32Array()     ## per projectile local index: generation last harvested, -1 none


func _init() -> void:
	var _r: int = _seen.resize(ProjectileStore.SLOT_COUNT)
	_seen.fill(-1)


## Collects the new straight-line shots of `world` for `tick` into `buffer` (cleared first).
func harvest(world: SimWorld, tick: int) -> void:
	buffer.clear(tick)
	var ps: ProjectileStore = world.projectiles()
	var view: SimView = world.view()
	for i: int in ps.live:
		var g: int = ps.generation[i]
		if _seen[i] == g:
			continue
		_seen[i] = g
		var k: int = ps.kind[i]
		if k < 0 or k >= KIND_BITS or ((STRAIGHT_KINDS >> k) & 1) == 0:
			continue
		var who: int = ps.shooter[i]
		if not view.alive(who) or EntityId.is_projectile(who):
			continue
		var rel: Vector3 = ps.vel[i] - view.vel(who)
		if rel.length_squared() <= 0.0:
			continue
		var fuse: int = ps.target[i] - tick if k == ProjectileStore.FLAK and ps.target[i] > tick else -1
		var b: Basis = view.basis(who)
		buffer.add(who, ps.weapon_def[i] & 0x7F, i & 0xFF, Basis(b.x, b.y, -b.z), rel.normalized(), fuse)
