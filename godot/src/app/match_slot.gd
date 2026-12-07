class_name MatchSlot extends RefCounted
## One player slot of a MatchSetup (UX-39): its team, Doctrine, kind (PlayerTable.KIND_HUMAN / KIND_BOT; an open slot is
## simply absent) and, for a bot, the bot_profiles.json tier id (easy, normal, hard, brutal).

var slot: int = 0
var team: int = 0
var doctrine: StringName = &""
var kind: int = PlayerTable.KIND_BOT
var difficulty: StringName = &"normal"


static func make(p_slot: int, p_team: int, p_doctrine: StringName, p_kind: int, p_difficulty: StringName = &"normal") -> MatchSlot:
	var s: MatchSlot = MatchSlot.new()
	s.slot = p_slot
	s.team = p_team
	s.doctrine = p_doctrine
	s.kind = p_kind
	s.difficulty = p_difficulty
	return s


func to_dict() -> Dictionary:
	return {"slot": slot, "team": team, "doctrine": String(doctrine), "kind": kind, "difficulty": String(difficulty)}


static func from_dict(d: Dictionary) -> MatchSlot:
	var p_slot: int = d.get("slot", 0)
	var p_team: int = d.get("team", 0)
	var p_kind: int = d.get("kind", PlayerTable.KIND_BOT)
	return make(p_slot, p_team, StringName(str(d.get("doctrine", ""))), p_kind, StringName(str(d.get("difficulty", "normal"))))
