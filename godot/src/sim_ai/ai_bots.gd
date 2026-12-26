class_name AiBots extends RefCounted
## The driver's bot table (05 s4.3, s7; R0 A-181; split out of `AiDriver`, AI-28): which slots run the Commander bot, at which
## tier (0..3 = easy, normal, hard, brutal; `ProductionParams.TIERS` order), their think periods and stagger, and the
## `bot_profiles.json` ids that resolve to a tier. S4: the slots and tiers (`write` / `read`); the ids are session configuration.

const STAGGER: int = 4                  ## bot k thinks when (tick + 4k) % P == 0
const ROW_BYTES: int = 5                ## slot i32, tier u8

var slot: PackedInt32Array = PackedInt32Array()
var tier: PackedInt32Array = PackedInt32Array()

var _periods: PackedInt32Array
var _ids: PackedStringArray = PackedStringArray()   ## the tier rows of the session's `bot_profiles` (tier index = TIERS order)


func _init(periods: PackedInt32Array) -> void:
	_periods = periods


## The tier rows `c` ships: only the four tier ids that have a row resolve (an `adjutant_*` row has no tier: AI-29).
func bind_profiles(c: ContentSet) -> void:
	_ids.clear()
	for id: String in ProductionParams.TIERS:
		for b: BotProfileDef in c.bot_profiles:
			if String(b.id) == id:
				var _a: bool = _ids.push_back(id)


## The tier of profile `id`; -1 for an unknown or an Adjutant id.
func tier_of(id: StringName) -> int:
	var i: int = ProductionParams.TIERS.find(String(id))
	return i if i >= 0 and _ids.has(String(id)) else -1


func schedule(s: int, t: int) -> void:
	var i: int = slot.find(s)
	if i >= 0:
		tier[i] = t
		return
	var _a: bool = slot.append(s)
	var _b: bool = tier.append(t)


func unschedule(s: int) -> void:
	var i: int = slot.find(s)
	if i >= 0:
		slot.remove_at(i)
		tier.remove_at(i)


## Whether bot `s` of tier `t` thinks on `tick`: (tick + 4 * slot) % P == 0, P = 90 / 30 / 30 / 30.
func due(s: int, t: int, tick: int) -> bool:
	return (tick + STAGGER * s) % _periods[t] == 0


func write(b: StreamPeerBuffer) -> void:
	b.put_u32(slot.size())
	for i: int in slot.size():
		b.put_32(slot[i])
		b.put_u8(tier[i])


## False on a table cut short or a tier without a period.
func read(b: StreamPeerBuffer) -> bool:
	var n: int = b.get_u32() if b.get_available_bytes() >= 4 else -1
	if n < 0 or n * ROW_BYTES > b.get_available_bytes():
		return false
	for _i: int in n:
		var _a: bool = slot.append(b.get_32())
		var t: int = b.get_u8()
		var _b: bool = tier.append(t)
		if t >= _periods.size():
			return false
	return true
