class_name CommandContext extends RefCounted
## APP-05: fills the production drawer's `DrawerContext` from the SimView's player and team state (`ui` may not name
## them), at the drawer's 4 Hz.

const PLAYER_SLOTS: int = 8


static func from_view(v: SimView, player: int) -> DrawerContext:
	var c: DrawerContext = DrawerContext.new()
	c.player = player
	var ps: PlayerStateView = v.player_state(player)
	if ps == null:
		c.eliminated = true
		c.commander_rights = false
		return c
	c.team = ps.team
	c.doctrine = ps.doctrine
	c.commander_rights = ps.commander_rights
	c.eliminated = ps.eliminated
	c.unit_count = ps.unit_count if ps.unit_count > 0 else v.unit_count(player)
	c.lock_left_ore = ps.early_spend_left_ore
	var ts: TeamStateView = v.team_state(c.team)
	if ts != null:
		c.ore = ts.ore
		c.ice = ts.ice
		c.unit_cap = ts.unit_cap
		c.structure_cap = ts.structure_cap
	for slot: int in PLAYER_SLOTS:
		var o: PlayerStateView = v.player_state(slot)
		if o != null:
			c.set_player(slot, o.team, o.kind, o.connected, o.eliminated)
	return c


## `key` in the words of the player's device: `<key>_pad` for a gamepad, `<key>_touch` for touch where one exists.
static func words(c: MatchController, key: String) -> String:
	var kind: int = c.router.input_class()
	var suffix: String = "_pad" if kind == InputClass.Kind.GAMEPAD else ("_touch" if kind == InputClass.Kind.TOUCH else "")
	var own: StringName = StringName(key + suffix)
	var text: String = TranslationServer.translate(own)
	return text if text != String(own) else String(TranslationServer.translate(StringName(key)))


## UX-42 `MatchController.spectating` (knocked out, spectator, replay), read by name: false where there is none.
static func spectating(c: Object) -> bool:
	return c.get(&"spectating") == true


## The mission session of a mission controller, null otherwise. Read by name: that controller is APP-03's.
static func mission_of(c: Object) -> Object:
	var mission: Variant = c.get(&"mission")
	if not (mission is Object):
		return null
	var session: Object = mission
	return session


## A mission's `rules.allowed_defs` (empty = everything).
static func allowed_defs_of(c: Object) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var session: Object = mission_of(c)
	var def: Variant = session.get(&"def") if session != null else null
	if not (def is MissionDef):
		return out
	var mission_def: MissionDef = def
	var listed: Variant = mission_def.rules.get("allowed_defs")
	if listed is Array:
		var ids: Array = listed
		for id: Variant in ids:
			var _a: bool = out.append(str(id))
	return out


## True while a mission offers a button (the onboarding card's Skip, "Fly the new ship"): the pointer must be free.
static func skip_offered(c: Object) -> bool:
	var session: Object = mission_of(c)
	var offer: Variant = session.get(&"offer_id") if session != null else null
	if offer is int and offer != 0:
		return true
	var prompter: Variant = session.get(&"prompter") if session != null else null
	if not (prompter is OnboardingPrompter):
		return false
	var p: OnboardingPrompter = prompter
	return p.level() == OnboardingPrompter.Level.SKIP


## du kept free at the right edge: the mission's objective panel lives there and grows downwards.
static func side_reserve_du(c: Object) -> float:
	return ScreenParams.param("mission_panel_w_du") if mission_of(c) != null else 0.0
