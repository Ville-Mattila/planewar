class_name OnlineSetup extends RefCounted
## APP-02: what the client tells and hears at the join: its HELLO platform, and the MatchSetup of a WELCOME.


static func platform() -> int:
	match OS.get_name():
		"Windows":
			return Protocol.Platform.WIN
		"Android":
			return Protocol.Platform.ANDROID
		"Web":
			return Protocol.Platform.WEB
	return Protocol.Platform.LINUX


static func from_welcome(w: WelcomeInfo, content: ContentSet) -> MatchSetup:
	var s: MatchSetup = MatchSetup.new()
	s.map_id = StringName(w.map_id)
	s.local_slot = w.slot
	for k: int in w.player_slot.size():
		var d: int = w.player_doctrine[k]
		var doctrine: StringName = content.doctrines[d].id if d >= 0 and d < content.doctrines.size() \
				else OnlineMatchController.FALLBACK_DOCTRINE
		var _a: MatchSetup = s.add(MatchSlot.make(w.player_slot[k], w.player_team[k], doctrine, w.player_kind[k]))
	if w.slot == Protocol.SLOT_SPECTATOR:   # UX-42: the HUD asks for the local slot's team
		var _b: MatchSetup = s.add(MatchSlot.make(w.slot, 0, &"", PlayerTable.KIND_OPEN))
	return s
