class_name MatchSetup extends RefCounted
## The offline match record the setup screens fill (UX-39): map id, seed, mode id (modes.json: skirmish, coop, ...), the
## caps profile override (empty = the mode's own) and one MatchSlot per occupied slot. `local_slot` is the human this
## client plays. JSON round trip (`to_dict` / `from_dict`) is what a save file stores next to the world bytes.

var map_id: StringName = &"cradle"
var seed_value: int = 1
var mode: StringName = &"skirmish"
var caps_profile: StringName = &""
var sun_period_s: float = 0.0     ## UX-69: 0 = the fixed +Z sun; > 0 = a moving sun (custom / campaign), MatchRules.sun_period_s
var sun_phase_deg: float = 0.0
var local_slot: int = 0
var slots: Array[MatchSlot] = []


func add(s: MatchSlot) -> MatchSetup:
	slots.append(s)
	return self


func slot_of(slot: int) -> MatchSlot:
	for s: MatchSlot in slots:
		if s.slot == slot:
			return s
	return null


## Teams in use, ascending (the AiDriver keeps intel for these).
func teams() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for s: MatchSlot in slots:
		if not out.has(s.team):
			var _a: bool = out.push_back(s.team)
	out.sort()
	return out


func to_dict() -> Dictionary:
	var list: Array = []
	for s: MatchSlot in slots:
		list.append(s.to_dict())
	return {"map_id": String(map_id), "seed": seed_value, "mode": String(mode), "caps_profile": String(caps_profile),
			"local_slot": local_slot, "sun_period_s": sun_period_s, "sun_phase_deg": sun_phase_deg, "slots": list}


static func from_dict(d: Dictionary) -> MatchSetup:
	var m: MatchSetup = MatchSetup.new()
	m.map_id = StringName(str(d.get("map_id", "cradle")))
	m.seed_value = d.get("seed", 1)
	m.mode = StringName(str(d.get("mode", "skirmish")))
	m.caps_profile = StringName(str(d.get("caps_profile", "")))
	m.local_slot = d.get("local_slot", 0)
	m.sun_period_s = d.get("sun_period_s", 0.0)
	m.sun_phase_deg = d.get("sun_phase_deg", 0.0)
	var raw: Variant = d.get("slots", [])
	if raw is Array:
		var list: Array = raw
		for e: Variant in list:
			if e is Dictionary:
				var sd: Dictionary = e
				m.slots.append(MatchSlot.from_dict(sd))
	return m
