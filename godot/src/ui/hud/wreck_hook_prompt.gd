class_name WreckHookPrompt extends RefCounted
## Pure rule and text of the Chase HUD "hook the wreck" prompt (UX-52, 02 s13, 06 s3.2; sim/salvage W6, W12). Shown while the
## possessed ship has a free tow slot and a free wreck is within economy.salvage_hook_m; hidden otherwise and whenever the view
## has not received the wreck fields (wreck_ore < 0). Reads only SimView. Numbers from content/ui/wreck_prompt.json.

const PATH: String = "res://content/ui/wreck_prompt.json"
const KIND_SHIP: int = 1          ## EntityStore.K_SHIP (SimView.def_kind); test-pinned
const FLAG_TETHERED: int = 128    ## EntityStore.F_TETHERED (SimView.flags); test-pinned
const FLAG_DOCKED: int = 2        ## EntityStore.F_DOCKED: Salvage.try_attach refuses a docked ship (NOT_HAULER); test-pinned

static var _data: Dictionary = {}
static var _resolved: Dictionary[StringName, ResolvedDefs] = {}   ## doctrine -> resolved defs, valid for _hash
static var _hash: String = ""


static func param(key: String) -> float:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		var d: Dictionary = {}
		if parsed is Dictionary:
			d = parsed
		_data = d
	var v: Variant = _data.get(key, 0.0)
	return v if v is float or v is int else 0.0


## The visibility rule on plain numbers: `received` = the view carries the wreck fields; `free_dist_m` = distance to the nearest
## free wreck (INF none); `towed` = wrecks this ship already tows.
static func visible(received: bool, tow_slots: int, towed: int, free_dist_m: float, reach_m: float) -> bool:
	return received and tow_slots > towed and free_dist_m <= reach_m


## Prompt rect in canvas du: centred, directly above the Landing guide row (06 s4.3 y 210-284 in COMPACT), `chase_gap_du` clear.
static func rect(canvas_du: Vector2) -> Rect2:
	var s: Vector2 = Vector2(param("prompt_w_du"), param("prompt_h_du"))
	var g: Rect2 = ChaseLayout.guide_rect(canvas_du)
	return Rect2(Vector2((canvas_du.x - s.x) * 0.5, g.position.y - HudMath.param("chase_gap_du") - s.y), s)


## The ship's tow slots as the sim resolves them (salvage.gd tow_slots_of): the owner's doctrine-resolved ShipDef.tow_slots, cached per
## doctrine and content hash. Falls back to the base def when the player state is null, unknown or has no doctrine, or the
## doctrine does not resolve (the prompt then under-reports, never over-reports). 0 for a non-ship.
static func tow_slots_of(v: SimView, ship: int) -> int:
	if v.def_kind(ship) != KIND_SHIP:
		return 0
	var def_id: int = v.def_id(ship)
	var ps: PlayerStateView = v.player_state(v.owner(ship))
	var sd: ShipDef = null
	if ps != null and not ps.unknown and ps.doctrine != &"":
		var h: String = ContentDB.content_hash_hex()
		if h != _hash:
			_resolved.clear()
			_hash = h
		if not _resolved.has(ps.doctrine):
			_resolved[ps.doctrine] = ContentDB.resolve_for_doctrine(ps.doctrine)
		var rd: ResolvedDefs = _resolved[ps.doctrine]
		sd = rd.ship(def_id) if rd != null else null
	if sd == null:
		sd = ContentDB.ship(def_id)
	return sd.tow_slots if sd != null else 0


## Whether `ship` (EntityId) should show the prompt in `v`. `tow_slots` = ShipDef.tow_slots looked up by the host (0 = none).
static func from_view(v: SimView, ship: int, tow_slots: int, reach_m: float) -> bool:
	if tow_slots <= 0 or v.def_kind(ship) != KIND_SHIP or (v.flags(ship) & FLAG_DOCKED) != 0:
		return false      # mirrors try_attach: slots, ship kind, not docked; the wreck tests below mirror BAD_WRECK / TOO_FAR
	var received: bool = false
	var towed: int = 0
	var best: float = INF
	var p: Vector3 = v.pos(ship)
	for w: int in v.wrecks():
		if v.wreck_ore(w) < 0.0:
			continue                      # the view does not carry wreck data
		received = true
		if (v.flags(w) & FLAG_TETHERED) != 0:
			if v.link(w) == ship:
				towed += 1
			continue
		best = minf(best, p.distance_to(v.pos(w)))
	return visible(received, tow_slots, towed, best, reach_m)


## Binding label of DOCK in the active input class: touch names the on-screen button, gamepad the glyph-set label, pointer the
## first bound key. `kind` = InputClass.Kind, `glyph_set` = DeviceMonitor glyph set, `store` null = defaults.
static func binding_label(kind: int, glyph_set: StringName, store: BindingStore) -> String:
	if kind == InputClass.Kind.TOUCH:
		return TranslationServer.translate(&"ui.remap.action.dock")
	var bs: BindingStore = store if store != null else BindingStore.new()
	var device: StringName = BindingStore.PAD if kind == InputClass.Kind.GAMEPAD else BindingStore.KBM
	var code: int = BindingStore.UNBOUND
	for c: int in bs.codes_of(device, &"dock"):
		if c > 0 or (device == BindingStore.PAD and c == JOY_BUTTON_A):
			code = c
			break
	return Glyphs.binding_label(Glyphs.set_for_class(kind, glyph_set), device, code)


static func text(label: String) -> String:
	return TranslationServer.translate(&"hud.wreck_hook").format({"key": label})
