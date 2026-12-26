class_name MissionSetup extends RefCounted
## APP-03: the `MatchSetup` of a mission. The team is the index in the mission's `teams`; the player slot is the human;
## every other slot is a bot with its row's doctrine and difficulty. A slot without a `bots` row gets an empty
## difficulty, which no commander is scheduled for.

const MODE: StringName = &"campaign"


static func build(def: MissionDef, caps_profile: StringName = &"") -> MatchSetup:
	var setup: MatchSetup = MatchSetup.new()
	setup.map_id = def.map
	setup.mode = MODE
	setup.caps_profile = caps_profile
	setup.local_slot = def.player_slot
	for i: int in def.teams.size():
		var members: Array = def.teams[i]
		for s: Variant in members:
			var slot: int = roundi(Def.num(s))
			var bot: Dictionary = bot_row(def, slot)
			var kind: int = PlayerTable.KIND_HUMAN if slot == def.player_slot else PlayerTable.KIND_BOT
			var _a: MatchSetup = setup.add(MatchSlot.make(slot, i, StringName(str(bot.get("doctrine", ""))), kind,
					StringName(str(bot.get("difficulty", "")))))
	return setup


## The `bots` entry of `slot`, empty when it has none.
static func bot_row(def: MissionDef, slot: int) -> Dictionary:
	for bot: Variant in def.bots:
		var row: Dictionary = bot
		if roundi(Def.num(row.get("slot", -1))) == slot:
			return row
	return {}
