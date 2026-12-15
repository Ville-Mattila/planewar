class_name MatchView extends Node3D
## UX-65: the 03 s10.2 client frame loop of a running offline match, mounted under `scenes/app/match.tscn` (a plain Node3D: a script on it makes the export load the sim graph and fail CI). `bind` takes the match
## controller (its `SimView`, `Terrain`, local slot, drained events, possessed render pose), the `ContentSet` and the
## active `Camera3D`; it builds the sky and light, the planet renderer, `EntityViewPool`, the projectile / trail /
## decal pools, `VfxPool` / `DebrisPool`, `WeaponVfxDriver` and the audio runtime. `_process` runs, in order: local
## override pose -> planet for the camera's `PlanetView` -> `EntityViewPool.sync` -> `ProjectilePools.sync` (weapon
## driver set, FIRE1 press = `local_fire`) -> trail / decal / vfx / debris `update` -> `AudioEmitter.update`. The events
## of every sim tick go once each to `VfxRouter.drain` and `SfxRouter.drain` (on the controller's `ticked`, so a
## catch-up frame loses none). A save / load swaps the controller's world: the next frame rebuilds the pools.
## UX-69: `VfxSetB` (ART-17: smoke puffs, shield domes, dock beams / tethers, scaffold cages, hover dust, wreck ease) is built
## with the effects, hooked into the router and updated once per frame with the viewer's visible ships / structures / wrecks;
## `reduced_motion` reaches every part; the moving sun (`MatchSun`) drives the sky and tells the bots' economy.
## No camera, HUD or input logic here; the quality tier is the `QualityManager`'s current one (TA-31), `quality_tiers.json` MEDIUM without a manager.

const TIER_ID: String = "medium"
const VFX_SLOTS: int = 256
const PROJECTILE_RANGE_M: float = 3000.0   ## projectiles drawn around the camera
const ALL_TEAMS_MASK: int = 0xFF
const DEFAULT_FOV_DEG: float = 75.0
const EXPLOSION_COLOR: Color = Color(1.0, 0.7, 0.4)

var controller: MatchController = null
var content: ContentSet = null
var camera: Camera3D = null
var sun_dir: Vector3 = MoonLight.DEFAULT_SUN_DIR   ## fixed +Z unless the setup has a moving sun (`MatchSetup.sun_period_s`, `_follow_sun`)
var tier: QualityTierDef = null
var quality: QualityManager = null          ## TA-31: set before `bind`; its tier is built and every change applied live
var planet_config: PlanetTierConfig = null
var view_config: EntityViewConfig = null
var renderer: PlanetRenderer = null
var entity_pool: EntityViewPool = null
var projectiles: ProjectilePools = null
var trails: TrailPool = null
var decals: DecalPool = null
var vfx_pool: VfxPool = null
var debris: DebrisPool = null
var weapon_driver: WeaponVfxDriver = null
var vfx_router: VfxRouter = null
var explosion_lights: ExplosionLights = null   ## ART-19: OmniLight3D flashes of large explosions (tier `explosion_lights`)
var vfx_b: VfxSetB = null                   ## UX-69: ART-17 set B, rebuilt with the effects on a world swap
var reduced_motion: bool = false:           ## 06 s10: static pulses / rings, no hex scroll, sway or wreck ease
	set(on):
		reduced_motion = on
		if vfx_b != null:
			vfx_b.set_reduced_motion(on, vfx_router)
var sfx_router: SfxRouter = null
var emitter: AudioEmitter = null
var camera_hook: Callable = Callable()      ## UX-66 hook: Callable(delta: float) -> void, run each frame after the local override and before the planet plan (a camera driver places `camera` here)
var trace: PackedStringArray = PackedStringArray()   ## test seam: step names of the last frame when `trace_on`
var trace_on: bool = false
var rebuilds: int = 0                       ## world swaps seen (save / load)

var _sun: DirectionalLight3D = null
var _env: WorldEnvironment = null
var _world: SimWorld = null
var _map_id: StringName = &""
var _fire_pressed: bool = false
var _fire_was_down: bool = false
var _scratch: PackedInt32Array = PackedInt32Array()
var _rules: MatchRules = null
var _ships: PackedInt32Array = PackedInt32Array()
var _structs: PackedInt32Array = PackedInt32Array()
var _wrecks: PackedInt32Array = PackedInt32Array()


## Builds every presentation part for the running `p_controller`; call once, inside the tree.
func bind(p_controller: MatchController, p_content: ContentSet, p_camera: Camera3D) -> Error:
	if p_controller == null or not p_controller.is_running() or p_content == null or p_camera == null:
		return ERR_UNCONFIGURED
	controller = p_controller
	content = p_content
	camera = p_camera
	tier = quality.current if quality != null else _find_tier(TIER_ID)
	if tier == null:
		return ERR_FILE_NOT_FOUND
	_build_sky()
	_build_planet()
	_build_pools()
	_build_audio()
	_adopt_world()
	_publish_quality()
	if quality != null:
		var _t: int = quality.tier_changed.connect(_on_tier_changed)
	var _a: int = controller.ticked.connect(_on_ticked)
	var _b: int = controller.router.pilot_input.connect(_on_pilot_input)
	return OK


func _find_tier(id: String) -> QualityTierDef:
	for t: QualityTierDef in content.quality_tiers:
		if String(t.id) == id:
			return t
	return null


func _build_sky() -> void:
	MoonLight.ensure_globals()
	_sun = MoonLight.make_sun()
	add_child(_sun)
	MoonLight.set_sun_dir(sun_dir, _sun)
	_env = WorldEnvironment.new()
	_env.environment = MoonLight.make_environment()
	SkyMoon.apply(_env.environment)
	add_child(_env)


func _build_planet() -> void:
	_map_id = controller.setup.map_id
	renderer = PlanetRenderer.new()
	add_child(renderer)
	planet_config = PlanetTierConfig.from_def(tier)
	renderer.setup(controller.terrain(), planet_config)   # driven by _process, no `camera` set


func _build_pools() -> void:
	var cfg: EntityViewConfig = EntityViewConfig.from_def(tier)
	entity_pool = EntityViewPool.new()
	add_child(entity_pool)
	view_config = cfg
	entity_pool.setup(cfg, EntityClassTable.from_content(content), UnitMaterialCache.new())
	entity_pool.viewer_team = controller.setup.slot_of(controller.local_slot()).team
	entity_pool.tick_hz = float(content.rules.tick_hz)
	projectiles = ProjectilePools.new()
	add_child(projectiles)
	projectiles.setup(maxi(1, ceili(float(cfg.projectile_pool) / float(ProjectilePools.FACES))))
	_build_effects()


## Trail, decal, vfx and debris pools, the weapon driver and the event router: the parts a world swap throws away.
func _build_effects() -> void:
	var cfg: EntityViewConfig = EntityViewConfig.from_def(tier)
	trails = TrailPool.new()
	add_child(trails)
	trails.setup_trails(cfg.trail_segments)
	decals = DecalPool.new()
	add_child(decals)
	decals.setup_decals()
	vfx_pool = VfxPool.new()
	add_child(vfx_pool)
	vfx_pool.setup(VFX_SLOTS)
	debris = DebrisPool.new()
	add_child(debris)
	debris.setup()
	weapon_driver = WeaponVfxDriver.new(WeaponVfx.new(vfx_pool))
	weapon_driver.setup(content.projectiles)
	weapon_driver.local_owner = controller.local_slot()
	projectiles.weapon_driver = weapon_driver
	vfx_router = VfxRouter.new(vfx_pool, decals, debris)
	_build_set_b()


## ART-17 set B on the match's pool and router: puff cap from the tier, dome radii from the defs, the Core's reactor
## explosion, the wreck ease the entity pool draws towed wrecks with.
func _build_set_b() -> void:
	vfx_b = VfxSetB.new()
	add_child(vfx_b)
	vfx_b.setup(vfx_pool, vfx_router, FrameBudget.puff_cap(tier.raw))
	vfx_b.dome_radius_by_def = dome_radii(content)
	vfx_router.reactor_def = content.entity_index.get(&"core", -1)
	entity_pool.wreck_ease = vfx_b.ease
	vfx_b.set_reduced_motion(reduced_motion, vfx_router)
	explosion_lights = ExplosionLights.new()
	add_child(explosion_lights)
	explosion_lights.setup()
	apply_budget(tier)


## ART-19: the art-side tier knobs (quad cap, puff ring, explosion lights) of `t` onto the live nodes; at start and on every tier change.
func apply_budget(t: QualityTierDef) -> void:
	FrameBudget.apply(t.raw, vfx_pool, vfx_b.puffs if vfx_b != null else null, explosion_lights)


func _on_tier_changed(t: QualityTierDef, _reason: StringName) -> void:
	tier = t
	if vfx_pool != null:
		apply_budget(t)


## Def id -> dome radius of every structure with a shield (the Core's integrated one, the Shield Projector).
static func dome_radii(c: ContentSet) -> Dictionary:
	var out: Dictionary = {}
	for sd: StructureDef in c.structures:
		var b: Dictionary = sd.shield if not sd.shield.is_empty() else sd.integrated_shield
		if not b.is_empty() and c.entity_index.has(sd.id):
			out[c.entity_index[sd.id]] = Def.num(b.get("dome_radius", 0.0))
	return out


func _build_audio() -> void:
	if not _has_limiter():
		AudioBuses.apply_native_limiter()   # once per audio server (a second match scene would stack a second one)
	emitter = AudioEmitter.new()
	add_child(emitter)
	emitter.setup(SfxCatalog.load_file())
	sfx_router = SfxRouter.new(emitter)


static func _has_limiter() -> bool:
	for i: int in AudioServer.get_bus_effect_count(0):
		if AudioServer.get_bus_effect(0, i) is AudioEffectHardLimiter:
			return true
	return false


func _on_ticked(_tick: int) -> void:
	var evs: Array[SimEvent] = controller.events()
	var v: SimView = controller.view()
	var _a: int = vfx_router.drain(evs, v)
	var _b: int = sfx_router.drain(evs)
	for e: SimEvent in evs:
		if e.kind == SimEvent.Kind.STRUCTURE_LOST:   # a large explosion: the pooled light (the router has no light hook)
			var _l: bool = explosion_lights.flash(e.pos if e.pos != Vector3.ZERO else v.pos(e.a), EXPLOSION_COLOR)


func _on_pilot_input(input: PilotInput) -> void:
	var down: bool = (input.buttons & PilotInput.FIRE1) != 0
	if down and not _fire_was_down:
		_fire_pressed = true
	_fire_was_down = down


func _process(delta: float) -> void:
	if controller == null or not controller.is_running():
		return
	if controller.world() != _world:
		_rebuild()
	var a: float = controller.alpha()
	var view: SimView = controller.view()
	_mark("start", true)
	_follow_sun(view)
	_local_pose(a)
	_mark("override")
	if camera_hook.is_valid():
		var _r: Variant = camera_hook.call(delta)
	_mark("camera_hook")
	var cam_pos: Vector3 = camera.global_position
	_plan_planet(cam_pos)
	_mark("planet")
	entity_pool.cam_pos = cam_pos
	entity_pool.px_per_m = _px_per_m()
	entity_pool.sync(view, (float(view.tick() - 1) + a) / entity_pool.tick_hz)
	_mark("entity_sync")
	_scratch = view.projectiles_near(cam_pos, PROJECTILE_RANGE_M, ALL_TEAMS_MASK)
	_fire_local(a)
	projectiles.sync(view, _scratch)
	_mark("projectile_sync")
	trails.update(delta)
	decals.update(delta)
	vfx_pool.update(delta)
	_update_set_b(view, cam_pos, delta)
	debris.update(delta)
	_mark("pool_updates")
	emitter.listener_pos = cam_pos
	emitter.update(delta)
	_mark("audio")


## One frame of set B over what the viewer's team sees.
func _update_set_b(view: SimView, cam_pos: Vector3, delta: float) -> void:
	var team: int = entity_pool.viewer_team
	_visible(view, view.ships(), team, _ships)
	_visible(view, view.structures(), team, _structs)
	_visible(view, view.wrecks(), team, _wrecks)
	vfx_b.update(view, _ships, _structs, _wrecks, cam_pos, delta)


static func _visible(view: SimView, ids: PackedInt32Array, team: int, out: PackedInt32Array) -> void:
	var _r: int = out.resize(0)
	for id: int in ids:
		if view.visible_to(team, id):
			var _p: bool = out.push_back(id)


## A moving sun (`MatchRules.sun_period_s` > 0) turns the sky and the light with the sim's tick.
func _follow_sun(view: SimView) -> void:
	if _rules != null and _rules.sun_period_s > 0.0:
		sun_dir = MatchSun.dir_at(_rules, view.tick())
		MoonLight.set_sun_dir(sun_dir, _sun)


## R0 C1-07: the possessed unit draws at the controller's render pose, not the 30 Hz sample.
func _local_pose(a: float) -> void:
	if controller.possessed_id != 0 and controller.render.has_pose:
		var xf: Transform3D = controller.render_pose(a)
		entity_pool.set_local_override(controller.possessed_id, xf.origin, xf.basis)
	else:
		entity_pool.clear_local_override()


func _plan_planet(cam_pos: Vector3) -> void:
	camera.near = CamMath.near_plane(renderer.camera_height_agl(cam_pos))
	renderer.update_view(PlanetView.from_camera(camera), Time.get_ticks_msec())


func _px_per_m() -> float:
	var h: float = get_viewport().get_visible_rect().size.y
	var fov: float = camera.fov if camera.fov > 0.0 else DEFAULT_FOV_DEG
	return h / (2.0 * tan(deg_to_rad(fov) * 0.5))


func _mark(step: String, first: bool = false) -> void:
	if trace_on:
		if first:
			trace.clear()
		var _a: bool = trace.append(step)


## The FIRE1 press of the local pilot: muzzle flash at the possessed pose before the sim shows the slug.
func _fire_local(a: float) -> void:
	if not _fire_pressed:
		return
	_fire_pressed = false
	if controller.possessed_id != 0 and controller.render.has_pose:
		var xf: Transform3D = controller.render_pose(a)
		var _ok: bool = weapon_driver.local_fire(xf.origin, -xf.basis.z)


## A new world under the controller (load): stale views, effects and decals go; the map's renderer stays when the map is the same.
func _rebuild() -> void:
	rebuilds += 1
	if controller.setup.map_id != _map_id:
		renderer.queue_free()
		_build_planet()
	entity_pool.invalidate()
	entity_pool.clear_local_override()
	for n: Node in [trails, decals, vfx_pool, debris, vfx_b, explosion_lights]:
		n.queue_free()
	_build_effects()
	_adopt_world()
	_publish_quality()


## TA-31: hands the live objects to the quality manager (it applies the current tier to them at once).
func _publish_quality() -> void:
	if quality == null:
		return
	var t: QualityTargets = QualityTargets.new()
	t.planet_cfg = planet_config
	t.view_cfg = view_config
	t.renderer = renderer
	t.projectiles = projectiles
	t.trails = trails
	t.vfx_pool = vfx_pool
	t.sun = _sun
	quality.bind_live(t)


func _exit_tree() -> void:
	if quality != null:
		if quality.tier_changed.is_connected(_on_tier_changed):
			quality.tier_changed.disconnect(_on_tier_changed)
		quality.unbind_live()


func _adopt_world() -> void:
	_world = controller.world()
	_rules = MatchWorldBuilder.rules_for(controller.setup, content)
	var _told: bool = MatchSun.tell_bots(controller.session().ai(), _rules)
	_fire_pressed = false
	_fire_was_down = false
