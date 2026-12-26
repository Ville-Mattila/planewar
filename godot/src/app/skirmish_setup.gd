class_name SkirmishSetup extends RefCounted
## APP-04: the Skirmish setup screen's choice (map, player count, bot difficulty) as a `MatchSetup`. The local human
## sits on the first slot of `modes.json` `slots_by_player_count`, the first half of the slots is team 0 and the second
## team 1 (02 s9.0); every other slot is a bot. Which maps the setup offers is `static_screens.json` `skirmish_maps`
## narrowed to the ones this build ships (the web export carries only Cradle).

const MODE: StringName = &"skirmish"
const DOCTRINE: StringName = &"vanguard"   ## no doctrine pick offline yet
const HEIGHT_FILE: String = "/face0.height.u16"
const ASSIST_PREFIX: String = "adjutant"


## Map ids offered, in list order; only maps whose baked faces exist.
static func maps() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for id: String in StaticParams.id_list("skirmish_maps"):
		if FileAccess.file_exists(MatchWorldBuilder.MAPS_ROOT + id + HEIGHT_FILE):
			var _a: bool = out.push_back(id)
	return out


## Bot tiers of `bot_profiles.json` (the Adjutant rows are not opponents).
static func difficulties(content: ContentSet) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for p: BotProfileDef in content.bot_profiles:
		if not String(p.id).begins_with(ASSIST_PREFIX):
			var _a: bool = out.push_back(String(p.id))
	return out


## `players` is even (the setup steps by two); a count `modes.json` has no layout for gives a setup with no slots.
static func build(content: ContentSet, players: int, map_id: StringName, difficulty: StringName, seed_value: int,
		caps_profile: StringName = &"") -> MatchSetup:
	var s: MatchSetup = MatchSetup.new()
	s.map_id = map_id
	s.seed_value = seed_value
	s.mode = MODE
	s.caps_profile = caps_profile
	var raw: Variant = content.slots_by_player_count.get(str(players), [])
	var layout: Array = raw if raw is Array else []
	for i: int in layout.size():
		var slot: int = floori(Def.num(layout[i]))
		var kind: int = PlayerTable.KIND_HUMAN if i == 0 else PlayerTable.KIND_BOT
		var _a: MatchSetup = s.add(MatchSlot.make(slot, 0 if i * 2 < layout.size() else 1, DOCTRINE, kind, difficulty))
		if i == 0:
			s.local_slot = slot
	return s
