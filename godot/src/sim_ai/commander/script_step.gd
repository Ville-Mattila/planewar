class_name ScriptStep extends RefCounted
## The compiled form of a script-only step (05 s7.10): a `wave`, a `ping`, or an `order` that names a mission tag, a
## count, a kind other than `move` or SL-2 ESCORT fields. `OpeningBook` keeps one per such step and hands it to
## `BookHost.script_step`; the `when` / `skip_if_have` conditions stay in the book.

var kind: int = 0                                          ## OpeningBook.Do.WAVE / TASK / PING
var defs: PackedInt32Array = PackedInt32Array()            ## unit def ids: the wave's classes, the order's classes
var counts: PackedInt32Array = PackedInt32Array()          ## wave: count per entry of `defs`; order: [n]
var target: ScriptPlace = null                             ## wave target, order `to`, ping position
var route: Array[ScriptPlace] = []                         ## wave: MOVE legs flown before the ATTACK
var order_kind: int = OrderSpec.Kind.ATTACK
var escort_mode: int = OrderSpec.EscortMode.FORM
var escort_slot: int = -1
var focus: ScriptPlace = null                              ## SL-2 FOCUS target (a tag)
var ping: StringName = &""                                 ## `pings.json` name (QuickPing.Kind)

const _ORDER_KINDS: PackedInt32Array = [OrderSpec.Kind.MOVE, OrderSpec.Kind.ATTACK, OrderSpec.Kind.HOLD, OrderSpec.Kind.GUARD,
		OrderSpec.Kind.ESCORT, OrderSpec.Kind.RETURN]
const _ESCORT_MODES: PackedStringArray = ["form", "focus", "break"]


## Whether an `order` step of a script needs this form (else it is the plain s7.3 `order move` of one unit).
static func needed_for_order(s: Dictionary) -> bool:
	if str(s.get("kind", "")) != "move" or str(s.get("to", "")).begins_with(ScriptPlace.TAG_PREFIX):
		return true
	return str(s.get("to", "")) == ScriptPlace.ENEMY_START or s.has("n") or s.has("escort_mode") or s.has("escort_slot") or s.has("focus")


## The step in `s` as `do_kind` (OpeningBook.Do.WAVE / TASK / PING); `units` = def name -> entity kind. Null with `errors`
## filled (prefix `where`).
static func read(s: Dictionary, do_kind: int, c: ContentSet, units: Dictionary, where: String, errors: Array[String]) -> ScriptStep:
	var st: ScriptStep = ScriptStep.new()
	st.kind = do_kind
	var n0: int = errors.size()
	if do_kind == OpeningBook.Do.WAVE:
		st._read_wave(s, c, units, where, errors)
	elif do_kind == OpeningBook.Do.TASK:
		st._read_order(s, c, units, where, errors)
	else:
		st.ping = StringName(str(s.get("ping", "")))
		st.target = _place(s.get("to", ""), where, errors)
		if st.ping == &"":
			errors.append("%s: ping without a kind" % where)
	return st if errors.size() == n0 else null


func _read_wave(s: Dictionary, c: ContentSet, units: Dictionary, where: String, errors: Array[String]) -> void:
	var d: Variant = s.get("defs", null)
	var total: int = 0
	if d is Dictionary:
		var dd: Dictionary = d
		for name: Variant in dd:
			var n: int = roundi(Def.num(dd[name]))
			total += n
			_add_class(StringName(str(name)), c, units, where, errors)
			var _a: bool = counts.push_back(n)
			if n < 1:
				errors.append("%s: bad wave count %d" % [where, n])
	if total < 1 or total > OrderSpec.WIRE_MAX_IDS:
		errors.append("%s: a wave takes 1-%d units" % [where, OrderSpec.WIRE_MAX_IDS])
	target = _place(s.get("target", ""), where, errors)
	var legs: Variant = s.get("route", [])
	if legs is Array:
		var list: Array = legs
		for leg: Variant in list:
			route.append(_place(leg, where, errors))


func _read_order(s: Dictionary, c: ContentSet, units: Dictionary, where: String, errors: Array[String]) -> void:
	order_kind = OrderSpec.kind_from_name(str(s.get("kind", "")))
	if not _ORDER_KINDS.has(order_kind):
		errors.append("%s: a script cannot issue order kind '%s'" % [where, str(s.get("kind", ""))])
	for u: String in str(s.get("unit", "")).split("|", false):
		_add_class(StringName(u), c, units, where, errors)
	var n: int = roundi(Def.num(s.get("n", 1)))
	var _a: bool = counts.push_back(n)
	if defs.is_empty() or n < 1 or n > OrderSpec.WIRE_MAX_IDS:
		errors.append("%s: order needs units and n in 1-%d" % [where, OrderSpec.WIRE_MAX_IDS])
	if order_kind != OrderSpec.Kind.RETURN:
		target = _place(s.get("to", ""), where, errors)
	var mode: int = _ESCORT_MODES.find(str(s.get("escort_mode", "form")))
	escort_mode = maxi(mode, 0)
	escort_slot = roundi(Def.num(s.get("escort_slot", -1)))
	if s.has("focus"):
		focus = _place(s.get("focus", ""), where, errors)
	var esc: bool = s.has("escort_mode") or s.has("escort_slot") or s.has("focus")
	if mode < 0 or (esc and order_kind != OrderSpec.Kind.ESCORT):
		errors.append("%s: escort fields need kind escort and a known escort_mode" % where)
	if order_kind == OrderSpec.Kind.ESCORT and (target == null or target.tag == &"" or (focus != null and focus.tag == &"")):
		errors.append("%s: escort targets are mission tags" % where)


func _add_class(name: StringName, c: ContentSet, units: Dictionary, where: String, errors: Array[String]) -> void:
	var d: int = BookParams.def_of(c.entity_index, name)
	if d < 0 or units.get(name, -1) == EntityStore.K_STRUCTURE:
		errors.append("%s: unknown unit class '%s'" % [where, name])
		return
	var _a: bool = defs.push_back(d)


static func _place(v: Variant, where: String, errors: Array[String]) -> ScriptPlace:
	var p: ScriptPlace = ScriptPlace.parse(str(v))
	if p == null:
		errors.append("%s: bad location '%s'" % [where, str(v)])
	return p
