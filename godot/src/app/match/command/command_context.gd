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


## A mission's `rules.allowed_defs` (empty = everything). Read by name: the mission controller is APP-03's.
static func allowed_defs_of(c: Object) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var mission: Variant = c.get(&"mission")
	if not (mission is Object):
		return out
	var session: Object = mission
	var def: Variant = session.get(&"def")
	if not (def is MissionDef):
		return out
	var mission_def: MissionDef = def
	var listed: Variant = mission_def.rules.get("allowed_defs")
	if listed is Array:
		var ids: Array = listed
		for id: Variant in ids:
			var _a: bool = out.append(str(id))
	return out

