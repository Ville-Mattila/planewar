class_name TeamViews extends RefCounted
## The reused `TeamStateView` / `PlayerStateView` of `LocalSimView.team_state` / `player_state` (S3: one view per team and
## per slot, refilled on every call; extracted from `local_sim_view.gd` by GD-57, A-73, no behaviour change).

var _store: EntityStore
var _defs: WorldDefs
var _players: PlayerTable
var _rules: MatchRules
var _state: MatchState
var _teams: Array[TeamStateView] = []
var _player_views: Array[PlayerStateView] = []


func _init(store: EntityStore, defs: WorldDefs, players: PlayerTable, rules: MatchRules, state: MatchState) -> void:
	_store = store
	_defs = defs
	_players = players
	_rules = rules
	_state = state
	for _t: int in PlayerTable.TEAMS:
		_teams.append(TeamStateView.new())
	for _p: int in PlayerTable.SLOTS:
		_player_views.append(PlayerStateView.new())


## `shields` / `build` are the view's optional systems (null: the flag stays clear).
func team_state(team: int, shields: ShieldDomes, build: Build) -> TeamStateView:
	if team < 0 or team >= PlayerTable.TEAMS:
		return null
	TeamStats.fill_team(_teams[team], team, _store, _defs, _players, _rules, _state)
	if shields != null and shields.core_up(team):
		_teams[team].flags |= TeamStateView.CORE_SHIELD_UP
	if build != null:
		var m: PackedInt32Array = _teams[team].members
		if not m.is_empty() and build.lock_applies(m[0]):
			_teams[team].flags |= TeamStateView.SPEND_LOCK_ACTIVE
	return _teams[team]


func player_state(slot: int, build: Build) -> PlayerStateView:
	if slot < 0 or slot >= PlayerTable.SLOTS:
		return null
	var v: PlayerStateView = _player_views[slot]
	TeamStats.fill_player(v, _players, slot)
	v.unit_count = TeamStats.count_owned(_store, slot, _store.ships) + TeamStats.count_owned(_store, slot, _store.ground)
	v.structure_count = TeamStats.count_owned(_store, slot, _store.structures)
	v.early_spend_left_ore = build.early_spend_left(slot) if build != null and v.team >= 0 and _players.is_active(slot) else -1
	return v
