class_name VfxSetB
extends Node3D
## Aggregate of the ART-17 effects the app builds once per match: smoke puff ring, shield domes, dock beam / tether
## spans, build scaffold cages, hover dust and the wreck release ease. `setup` creates the pools as children and
## hooks them into a `VfxRouter` (HIT smoke to the puffs, dome ripple / collapse, UNTETHERED ease, reduced motion);
## `update` is called once per rendered frame with the id lists of the sync. Reads the sim only through `SimView`.

var puffs: SmokePuffPool = SmokePuffPool.new()
var domes: ShieldDomePool = ShieldDomePool.new()
var spans: SpanBeamPool = SpanBeamPool.new()
var scaffold: BuildScaffoldPool = BuildScaffoldPool.new()
var ease: WreckEase = WreckEase.new()
var dust: HoverDust = null
var span_driver: SpanBeamDriver = null
var smoke_hp01: PackedFloat32Array = VfxRouter.SMOKE_HP01
var dome_radius_by_def: Dictionary = {}   ## def id -> dome radius (Core integrated shield, Shield Projector)


## `puff_cap` = the tier's `puff_cap`; `pool` = the match's `VfxPool` (hover dust plumes spawn there).
func setup(pool: VfxPool, router: VfxRouter, puff_cap: int = SmokePuffPool.CAPACITY) -> void:
	for n: Node in [puffs, domes, spans, scaffold]:
		add_child(n)
	puffs.setup_puffs(puff_cap)
	domes.setup()
	spans.setup()
	scaffold.setup_scaffold()
	dust = HoverDust.new(pool)
	span_driver = SpanBeamDriver.new(spans)
	router.puffs = puffs
	router.domes = domes
	router.wreck_ease = ease


## Applies the reduced-motion switch (06 s10) to every part.
func set_reduced_motion(on: bool, router: VfxRouter = null) -> void:
	domes.reduced_motion = on
	spans.reduced_motion = on
	span_driver.sway.reduced_motion = on
	ease.reduced_motion = on
	if router != null:
		router.reduced_motion = on


## One frame: puffs, domes, dock beams and tethers, scaffold cages, hover dust and the wreck ease clock.
func update(view: SimView, ships: PackedInt32Array, structures: PackedInt32Array, wrecks: PackedInt32Array,
		cam_pos: Vector3, delta: float) -> void:
	var _e: int = puffs.observe(view, ships, cam_pos, delta, smoke_hp01)
	puffs.update(delta)
	var _d: int = domes.sync(view, structures, dome_radius_by_def)
	var _u: int = domes.update(delta, cam_pos)
	var _s: int = span_driver.observe(view, ships, wrecks, cam_pos, delta)
	var _c: int = scaffold.observe(view, structures, cam_pos)
	var _h: int = dust.observe(view, ships, cam_pos, delta)
	ease.observe(view, wrecks, delta)
