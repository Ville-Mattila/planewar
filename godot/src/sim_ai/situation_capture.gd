class_name SituationCapture extends RefCounted
## AI-21: the recorded-situation capture of 05 s11.1 (the debug command `ai_capture <entity>` calls it). Freezes one
## AI entity's local world as plain data: its SimView record, the AiState scalars of its slot, the order head, the
## entities within `radius_m` that its team sees (SimView vision only: nothing a bot could not read) and the nearest
## friendly pad with its occupant; `expect` is the decision the brain holds (mode, target). Debug tooling: it
## allocates and is never called from a think. The JSON replays through a test-side `FakeSimView` (MODULE.md).
## Layout: { version, tick, id, radius_m, self: entity, state: {...}, order: {...}|null, others: [entity],
## pad: {id, occupant}|null, expect: {mode, target} }; entity = { id, pos, vel, basis(9), def, owner, team, hp01,
## fuel01, ammo, bombs, rockets, control, possessor, flags, radius, kind, dock, overlay, ai_tag, incoming, visible }.

const VERSION: int = 1
const ALL_KINDS: int = Spatial.MASK_SHIP | Spatial.MASK_GROUND | Spatial.MASK_STRUCTURE
## A debug capture window in metres (how far around the entity the dump looks); not a balance value, no sim reads it.
const DEFAULT_RADIUS_M: float = 2000.0


## The situation of `id` as a Dictionary (empty when `id` is not alive); `st` supplies the brain's state and the
## expected decision.
static func capture(view: SimView, st: AiState, id: int, radius_m: float = DEFAULT_RADIUS_M) -> Dictionary:
	if not view.alive(id):
		return {}
	var team: int = view.team(id)
	var out: Dictionary = {"version": VERSION, "tick": view.tick(), "id": id, "radius_m": radius_m}
	out["self"] = entity(view, id, team)
	out["state"] = state_of(st, EntityId.slot(id))
	out["order"] = order_of(view.order_head(id))
	var others: Array = []
	for o: int in view.ids_near(view.pos(id), radius_m, ALL_KINDS):
		if o != id and view.alive(o) and view.visible_to(team, o):
			others.append(entity(view, o, team))
	out["others"] = others
	var pad: int = view.nearest_friendly_pad(id)
	out["pad"] = {"id": pad, "occupant": view.pad_occupant(pad)} if pad != 0 else null
	if pad != 0 and view.alive(pad) and not _listed(others, pad):
		others.append(entity(view, pad, team))   # a pad beyond the window is still needed by the brain (home / RETURN)
	var s: int = EntityId.slot(id)
	out["expect"] = {"mode": st.mode[s], "target": st.target[s]}
	return out


static func _listed(others: Array, id: int) -> bool:
	for o: Variant in others:
		if inum(dict_of(o), "id") == id:
			return true
	return false


static func to_json(situation: Dictionary) -> String:
	return JSON.stringify(situation, "\t")


## Parses captured text; empty on a syntax error, a non-object or another `version`.
static func parse(text: String) -> Dictionary:
	var json: JSON = JSON.new()
	if json.parse(text) != OK:
		return {}
	var v: Variant = json.data
	if not (v is Dictionary):
		return {}
	var d: Dictionary = v
	return d if inum(d, "version") == VERSION else {}


static func entity(view: SimView, id: int, observer_team: int) -> Dictionary:
	var b: Basis = view.basis(id)
	return {"id": id, "pos": vec(view.pos(id)), "vel": vec(view.vel(id)),
		"basis": [b.x.x, b.x.y, b.x.z, b.y.x, b.y.y, b.y.z, b.z.x, b.z.y, b.z.z],
		"def": view.def_id(id), "owner": view.owner(id), "team": view.team(id), "hp01": view.hp01(id),
		"fuel01": view.fuel01(id), "ammo": view.ammo(id), "bombs": view.bombs(id), "rockets": view.rockets(id),
		"control": view.control_state(id), "possessor": view.possessor(id), "flags": view.flags(id),
		"radius": view.radius(id), "kind": view.def_kind(id), "dock": view.dock_state(id),
		"overlay": view.overlay(id), "ai_tag": view.ai_tag(id), "incoming": view.incoming_rockets(id),
		"visible": view.visible_to(observer_team, id)}


static func order_of(o: OrderSpec) -> Variant:
	if o == null:
		return null
	var pts: Array = []
	for p: Vector3 in o.points:
		pts.append(vec(p))
	return {"kind": int(o.kind), "target": o.target, "point": vec(o.point), "points": pts, "flags": o.flags,
		"issuer": o.issuer, "issue_tick": o.issue_tick, "progress": o.progress, "focus": o.focus,
		"escort_slot": o.escort_slot, "escort_mode": int(o.escort_mode), "haul_mode": int(o.haul_mode)}


static func order_from(d: Dictionary) -> OrderSpec:
	var o: OrderSpec = OrderSpec.new()
	o.kind = inum(d, "kind") as OrderSpec.Kind
	o.target = inum(d, "target")
	o.point = vec3(arr(d, "point"))
	for p: Variant in arr(d, "points"):
		var _a: bool = o.points.push_back(vec3(arr_of(p)))
	o.flags = inum(d, "flags")
	o.issuer = inum(d, "issuer")
	o.issue_tick = inum(d, "issue_tick")
	o.progress = inum(d, "progress")
	o.focus = inum(d, "focus")
	o.escort_slot = inum(d, "escort_slot")
	o.escort_mode = inum(d, "escort_mode") as OrderSpec.EscortMode
	o.haul_mode = inum(d, "haul_mode") as OrderSpec.HaulMode
	return o


static func vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func vec3(a: Array) -> Vector3:
	return Vector3(num_of(a[0]), num_of(a[1]), num_of(a[2]))


## Typed readers over parsed JSON (numbers parse as float; a missing or mistyped key reads as 0 / false / empty).
static func num_of(x: Variant) -> float:
	if x is float:
		var f: float = x
		return f
	if x is int:
		var i: int = x
		return float(i)
	return 0.0


static func arr_of(x: Variant) -> Array:
	if x is Array:
		var a: Array = x
		return a
	return []


static func dict_of(x: Variant) -> Dictionary:
	if x is Dictionary:
		var d: Dictionary = x
		return d
	return {}


static func num(d: Dictionary, k: String) -> float:
	return num_of(d.get(k))


static func inum(d: Dictionary, k: String) -> int:
	return roundi(num_of(d.get(k, -1)))


static func flag(d: Dictionary, k: String) -> bool:
	var x: Variant = d.get(k)
	if x is bool:
		var b: bool = x
		return b
	return false


static func arr(d: Dictionary, k: String) -> Array:
	return arr_of(d.get(k))


static func dict(d: Dictionary, k: String) -> Dictionary:
	return dict_of(d.get(k))


## The AiState scalars of slot `s` a brain's decision depends on (the S4 record minus the landing / ground blocks).
static func state_of(st: AiState, s: int) -> Dictionary:
	return {"mode": st.mode[s], "mode_since": st.mode_since[s], "target": st.target[s], "aux_id": st.aux_id[s],
		"prev_mode": st.prev_mode[s], "sub": st.sub[s], "passes": st.passes[s], "wp": st.wp[s], "bflags": st.bflags[s],
		"fire_mask": st.fire_mask[s], "overlay": st.overlay[s], "ov_flags": st.ov_flags[s],
		"form_slot": st.form_slot[s], "form_state": st.form_state[s], "seen_tick": st.seen_tick[s],
		"mark_tick": st.mark_tick[s], "burst_tick": st.burst_tick[s], "order_tick": st.order_tick[s],
		"lock_tick": st.lock_tick[s], "form_order": st.form_order[s], "hp_mark": st.hp_mark[s], "tti": st.tti[s],
		"lift": st.lift[s], "clear_m": st.clear_m[s], "rtb_floor": st.rtb_floor[s], "timer": st.timer[s],
		"orbit_i": st.orbit_i[s], "home": vec(st.home[s]), "goal": vec(st.goal[s]),
		"guidance_vel": vec(st.guidance_vel[s]), "guidance_point": vec(st.guidance_point[s])}


## Writes a `state_of` dictionary into slot `s` (target through `set_target`, which keeps the derived counts).
static func apply_state(st: AiState, s: int, d: Dictionary) -> void:
	st.mode[s] = inum(d, "mode")
	st.mode_since[s] = inum(d, "mode_since")
	st.set_target(s, inum(d, "target"))
	st.aux_id[s] = inum(d, "aux_id")
	st.prev_mode[s] = inum(d, "prev_mode")
	st.sub[s] = inum(d, "sub")
	st.passes[s] = inum(d, "passes")
	st.wp[s] = inum(d, "wp")
	st.bflags[s] = inum(d, "bflags")
	st.fire_mask[s] = inum(d, "fire_mask")
	st.overlay[s] = inum(d, "overlay")
	st.ov_flags[s] = inum(d, "ov_flags")
	st.form_slot[s] = inum(d, "form_slot")
	st.form_state[s] = inum(d, "form_state")
	st.seen_tick[s] = inum(d, "seen_tick")
	st.mark_tick[s] = inum(d, "mark_tick")
	st.burst_tick[s] = inum(d, "burst_tick")
	st.order_tick[s] = inum(d, "order_tick")
	st.lock_tick[s] = inum(d, "lock_tick")
	st.form_order[s] = inum(d, "form_order")
	st.hp_mark[s] = num(d, "hp_mark")
	st.tti[s] = num(d, "tti")
	st.lift[s] = num(d, "lift")
	st.clear_m[s] = num(d, "clear_m")
	st.rtb_floor[s] = num(d, "rtb_floor")
	st.timer[s] = num(d, "timer")
	st.orbit_i[s] = num(d, "orbit_i")
	st.home[s] = vec3(arr(d, "home"))
	st.goal[s] = vec3(arr(d, "goal"))
	st.guidance_vel[s] = vec3(arr(d, "guidance_vel"))
	st.guidance_point[s] = vec3(arr(d, "guidance_point"))
