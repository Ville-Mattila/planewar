class_name AssistContextFiller extends RefCounted
## Fills the `AssistContext` of the possessed ship from the SimView each tick (UX-39; 06 s2.3, R0 C1-01). `valid` is true
## exactly while a live ship of the local slot is possessed. Its pose is the view's (offline there is no lag to predict
## over) unless the caller passes the predicted `ShipState` (online, 06 s2.3); anything else leaves `valid` false so the stack passes the
## raw input through. `secondary_is_bomb` comes from the ship def's secondary weapon on every possess (`on_possess`);
## `bomb_hit_predicted` is the 06 s6.3 predictor at 15 Hz, held between runs, and only computed while the secondary is a bomb.

const TARGET_RANGE_M: float = 1000.0   ## AssistContext.targets_*: hostiles in team vision <= 1,000 m (06 s2.3)

var ctx: AssistContext = AssistContext.new()
var predictor: BombPredictor

var _content: ContentSet
var _ship: ShipDef = null
var _enemies: PackedInt32Array = PackedInt32Array()
var _tick_hz: int = 1
var _next_predict: int = 0


func _init(content: ContentSet) -> void:
	_content = content
	_tick_hz = maxi(content.rules.tick_hz, 1)
	predictor = BombPredictor.new(content)


## A new possession of `id` (or none, 0): reads the ship def, sets `secondary_is_bomb`, restarts the predictor clock.
func on_possess(id: int, view: SimView) -> void:
	_ship = null
	ctx.secondary_is_bomb = false
	ctx.bomb_hit_predicted = false
	ctx.hook_available = false
	_next_predict = 0
	if id == 0 or not view.alive(id):
		ctx.valid = false
		return
	var di: int = view.def_id(id) - DefRanges.SHIP_BASE
	if DefRanges.kind_of(view.def_id(id)) != DefRanges.K_SHIP or di >= _content.ships.size():
		ctx.valid = false
		return
	_ship = _content.ships[di]
	ctx.secondary_is_bomb = _secondary_is_bomb(_ship)


## The def id of the possessed ship (`&""` while none): the key of `theta_trim_overrides_deg` (UX-62).
func ship_id() -> StringName:
	return _ship.id if _ship != null else &""


func _secondary_is_bomb(sd: ShipDef) -> bool:
	var wi: int = _content.weapon_index.get(sd.secondary_weapon, -1)
	return wi >= 0 and _content.weapons[wi - DefRanges.WEAPON_BASE].kind == &"bomb"


## Refreshes `ctx` for `id` at the view's tick. Call once per sim tick after the step.
func fill(id: int, slot: int, view: SimView, terrain: Terrain, own: ShipState = null) -> void:
	if _ship == null or id == 0 or not view.alive(id) or view.possessor(id) != slot:
		ctx.valid = false
		ctx.hook_available = false
		return
	var p: Vector3 = view.pos(id) if own == null else own.p
	ctx.valid = true
	ctx.pos = p
	ctx.vel = view.vel(id) if own == null else own.v
	ctx.basis = view.basis(id) if own == null else Basis(own.fwd.cross(own.up), own.up, -own.fwd)
	ctx.up = p.normalized()
	ctx.agl = p.length() - Sphere.PLANET_RADIUS - terrain.height_at(ctx.up)
	ctx.max_rates = Vector3(_ship.pitch_rate_dps, _ship.yaw_rate_dps, _ship.roll_rate_dps) * (PI / 180.0)
	ctx.cruise_speed = _ship.v_cruise
	ctx.muzzle_speed = _muzzle_speed(_ship)
	_fill_targets(view.team(id), p, view)
	_fill_pad(id, view)
	ctx.hook_available = WreckHookPrompt.from_view(view, id, WreckHookPrompt.tow_slots_of(view, id), _content.economy.salvage_hook_m)
	_fill_bomb(id, view, terrain)


func _muzzle_speed(sd: ShipDef) -> float:
	var wi: int = _content.weapon_index.get(sd.primary_weapon, -1)
	if wi < 0:
		return 0.0
	var proj: int = _content.projectile_index.get(_content.weapons[wi - DefRanges.WEAPON_BASE].projectile, -1)
	return _content.projectiles[proj - DefRanges.PROJECTILE_BASE].speed_mps if proj >= 0 else 0.0


func _fill_targets(team: int, p: Vector3, view: SimView) -> void:
	var n: int = view.visible_enemy_ships(team, _enemies)
	var _a: int = ctx.targets_pos.resize(0)
	var _b: int = ctx.targets_vel.resize(0)
	var r2: float = TARGET_RANGE_M * TARGET_RANGE_M
	for i: int in n:
		var t: int = _enemies[i]
		if view.alive(t) and view.pos(t).distance_squared_to(p) <= r2:
			var _c: bool = ctx.targets_pos.push_back(view.pos(t))
			var _d: bool = ctx.targets_vel.push_back(view.vel(t))


func _fill_pad(id: int, view: SimView) -> void:
	var pad: int = view.nearest_friendly_pad(id)
	if pad == 0:
		ctx.pad_pos = Vector3.ZERO
		ctx.pad_dist = 0.0
		ctx.pad_free = false
		return
	ctx.pad_pos = view.pos(pad)
	ctx.pad_dist = ctx.pad_pos.distance_to(ctx.pos)
	ctx.pad_free = view.pad_occupant(pad) == 0 and view.pad_queue(pad).is_empty()


## 15 Hz: the predictor runs every `tick_hz / 15` ticks and its answer holds in between.
func _fill_bomb(id: int, view: SimView, terrain: Terrain) -> void:
	if not ctx.secondary_is_bomb:
		ctx.bomb_hit_predicted = false
		return
	var t: int = view.tick()
	if t >= _next_predict:
		ctx.bomb_hit_predicted = predictor.hit_predicted(id, view, terrain)
		_next_predict = t + maxi(int(float(_tick_hz) / float(BombPredictor.HZ)), 1)
