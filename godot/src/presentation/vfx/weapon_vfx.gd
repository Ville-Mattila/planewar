class_name WeaponVfx
extends RefCounted
## Weapon-fire effects of the 07 s6 table that no `SimEvent` carries (muzzle flash, rocket flame, flak burst, rail
## beam): the projectile layer calls these when it sees a shot start, a rocket fly or a flak shell burst. Everything
## goes through the pooled `VfxPool`, so the per-id caps and the particle-quad budget apply. The tracer itself is
## drawn by `ProjectilePools` (stretched quad per projectile). Reads nothing from the sim.

const RAIL_WIDTH_M: float = 2.0

var pool: VfxPool = null


func _init(p_pool: VfxPool = null) -> void:
	pool = p_pool


## Muzzle flash at a gun hardpoint, facing along `dir`.
func muzzle(pos: Vector3, dir: Vector3) -> bool:
	return pool != null and pool.spawn(&"vfx_muzzle_flash", pos, 1.0, dir)


## Rocket flame cone at the rocket tail, pointing along `dir`.
func rocket_flame(pos: Vector3, dir: Vector3) -> bool:
	return pool != null and pool.spawn(&"vfx_rocket_flame", pos, 1.0, dir)


## Flak burst: dark puff (25 m) plus a flash at the centre; true when the puff spawned.
func flak_burst(pos: Vector3) -> bool:
	if pool == null:
		return false
	var _f: bool = pool.spawn(&"vfx_muzzle_flash", pos, 1.0, pos.normalized())
	return pool.spawn(&"vfx_flak_burst", pos)


## Rail beam between two world points (stretched additive quad, 0.2 s).
func rail_beam(from: Vector3, to: Vector3) -> bool:
	return pool != null and pool.spawn_span(&"vfx_rail_beam", from, to, RAIL_WIDTH_M)
