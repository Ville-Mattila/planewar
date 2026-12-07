extends GdUnitTestSuite
## ART-42: WeaponVfxDriver spawns muzzle, rocket flame and rail beam from the ids ProjectilePools.sync draws and from
## the local FIRE1 press, inside the VfxBudget caps. Flak is not driven (no burst accessor on SimView).

const SURFACE: Vector3 = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS)
const BASE: int = DefRanges.PROJECTILE_BASE

var _pool: VfxPool
var _driver: WeaponVfxDriver
var _view: StubSimView


func before_test() -> void:
	_pool = auto_free(VfxPool.new())
	add_child(_pool)
	_pool.setup(256)
	_driver = WeaponVfxDriver.new(WeaponVfx.new(_pool))
	var defs: Array[ProjectileDef] = []
	for n: String in ["slug_light", "bomb", "rocket", "flak_shell", "rail_slug"]:
		var d: ProjectileDef = ProjectileDef.new()
		d.id = StringName(n)
		defs.append(d)
	_driver.setup(defs)
	_view = StubSimView.new()


func _proj(slot: int, def_index: int, vel: Vector3) -> int:
	var id: int = EntityId.make(4096 + slot, 1)
	_view.positions[id] = SURFACE + Vector3(float(slot), 0.0, 0.0)
	_view.defs[id] = BASE + def_index
	_view.velocities[id] = vel
	return id


func _ids(a: Array[int]) -> PackedInt32Array:
	return PackedInt32Array(a)


func test_classify_maps_projectile_ids() -> void:
	assert_int(WeaponVfxDriver.classify(&"slug_heavy")).is_equal(WeaponVfxDriver.Cls.SLUG)
	assert_int(WeaponVfxDriver.classify(&"rocket")).is_equal(WeaponVfxDriver.Cls.ROCKET)
	assert_int(WeaponVfxDriver.classify(&"rail_slug")).is_equal(WeaponVfxDriver.Cls.RAIL)
	assert_int(WeaponVfxDriver.classify(&"bomb")).is_equal(WeaponVfxDriver.Cls.NONE)


func test_local_fire_press_spawns_muzzle_flash() -> void:
	assert_bool(_driver.local_fire(SURFACE, Vector3.UP)).is_true()
	assert_int(_pool.live_of(&"vfx_muzzle_flash")).is_equal(1)


func test_new_slug_spawns_muzzle_once() -> void:
	var s: int = _proj(0, 0, Vector3(0.0, 400.0, 0.0))
	assert_int(_driver.observe(_view, _ids([s]))).is_equal(1)
	assert_int(_driver.observe(_view, _ids([s]))).is_equal(0)
	assert_int(_pool.live_of(&"vfx_muzzle_flash")).is_equal(1)


func test_own_slug_skips_muzzle_after_local_press() -> void:
	_driver.local_owner = 2
	var s: int = _proj(0, 0, Vector3(0.0, 400.0, 0.0))
	_view.owners[s] = 2
	assert_int(_driver.observe(_view, _ids([s]))).is_equal(0)
	var r: int = _proj(1, 0, Vector3(0.0, 400.0, 0.0))
	_view.owners[r] = 3
	assert_int(_driver.observe(_view, _ids([s, r]))).is_equal(1)


func test_rocket_gets_muzzle_then_flame_refresh() -> void:
	var r: int = _proj(0, 2, Vector3(0.0, 250.0, 0.0))
	assert_int(_driver.observe(_view, _ids([r]))).is_equal(2)
	assert_int(_pool.live_of(&"vfx_rocket_flame")).is_equal(1)
	var flames: int = 0
	for i: int in WeaponVfxDriver.FLAME_EVERY_SYNCS + 1:
		flames += _driver.observe(_view, _ids([r]))
	assert_int(flames).is_equal(1)


class RecVfx extends WeaponVfx:
	var spans: Array[Vector3] = []

	func rail_beam(from: Vector3, to: Vector3) -> bool:
		spans.append(from)
		spans.append(to)
		return super.rail_beam(from, to)


func test_rail_slug_draws_beam_span_once() -> void:
	var rec: RecVfx = RecVfx.new(_pool)
	_driver.vfx = rec
	var vel: Vector3 = Vector3(0.0, 1500.0, 0.0)
	var r: int = _proj(0, 4, vel)
	assert_int(_driver.observe(_view, _ids([r]))).is_equal(1)
	assert_int(_driver.observe(_view, _ids([r]))).is_equal(0)
	assert_int(_pool.live_of(&"vfx_rail_beam")).is_equal(1)
	assert_int(rec.spans.size()).is_equal(2)
	var p: Vector3 = _view.positions[r]
	assert_vector(rec.spans[0]).is_equal(p)
	assert_vector(rec.spans[1]).is_equal_approx(p + vel.normalized() * 1500.0 * WeaponVfxDriver.RAIL_BEAM_S, Vector3(0.01, 0.01, 0.01))


func test_flak_and_bomb_spawn_nothing() -> void:
	var f: int = _proj(0, 3, Vector3(0.0, 300.0, 0.0))
	var b: int = _proj(1, 1, Vector3(0.0, 0.0, -50.0))
	assert_int(_driver.observe(_view, _ids([f, b]))).is_equal(0)
	assert_int(_pool.active_count()).is_equal(0)


func test_scripted_volley_stays_inside_budget_caps() -> void:
	for round_i: int in 20:
		var ids: Array[int] = []
		for k: int in 12:
			ids.append(_proj(round_i * 12 + k, k % 5, Vector3(0.0, 400.0, 0.0)))
		var _n: int = _driver.observe(_view, _ids(ids))
	for id: String in VfxCatalog.ids():
		assert_int(_pool.live_of(StringName(id))).is_less_equal(VfxBudget.cap(StringName(id)))
	assert_int(_pool.live_quads()).is_less_equal(_pool.quad_cap)
	assert_int(_pool.live_of(&"vfx_flak_burst")).is_equal(0)


func test_projectile_pools_sync_feeds_the_driver() -> void:
	var pp: ProjectilePools = auto_free(ProjectilePools.new())
	add_child(pp)
	pp.setup(16)
	pp.weapon_driver = _driver
	var s: int = _proj(0, 0, Vector3(0.0, 400.0, 0.0))
	pp.sync(_view, _ids([s]))
	assert_int(_pool.live_of(&"vfx_muzzle_flash")).is_equal(1)
