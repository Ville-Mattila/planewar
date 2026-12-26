class_name AllSeeingView extends SimView
## UX-42 (ADR-10, R0 A-209): the view of an eliminated player in an offline match: everything of `base`, with no fog.
## Every read is `base`'s; only `visible_to` / `visible_ids` differ (all teams' own lists, so each entity once).
## A method added to `SimView` must be delegated here (test_all_seeing_view.gd).

var base: SimView


func _init(p_base: SimView) -> void:
	base = p_base

func alive(id: int) -> bool: return base.alive(id)

func pos(id: int) -> Vector3: return base.pos(id)

func vel(id: int) -> Vector3: return base.vel(id)

func basis(id: int) -> Basis: return base.basis(id)

func def_id(id: int) -> int: return base.def_id(id)

func owner(id: int) -> int: return base.owner(id)

func team(id: int) -> int: return base.team(id)

func hp01(id: int) -> float: return base.hp01(id)

func fuel01(id: int) -> float: return base.fuel01(id)

func ammo(id: int) -> int: return base.ammo(id)

func bombs(id: int) -> int: return base.bombs(id)

func control_state(id: int) -> int: return base.control_state(id)

func possessor(id: int) -> int: return base.possessor(id)

func ids_in_cell(cell: int) -> PackedInt32Array: return base.ids_in_cell(cell)

func ids_near(p: Vector3, p_radius: float, mask: int) -> PackedInt32Array: return base.ids_near(p, p_radius, mask)

func stockpile(p_team: int) -> Vector3: return base.stockpile(p_team)

func visible_to(t: int, id: int) -> bool:
	return t >= 0 and base.alive(id)

func tick() -> int: return base.tick()

func visible_ids(_t: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for t: int in PlayerTable.TEAMS:
		for id: int in base.visible_ids(t):
			var own: int = base.team(id)
			if own == t or (t == 0 and (own < 0 or own >= PlayerTable.TEAMS)):
				var _a: bool = out.push_back(id)
	return out

func visible_enemy_ships(p_team: int, out: PackedInt32Array) -> int: return base.visible_enemy_ships(p_team, out)

func ships() -> PackedInt32Array: return base.ships()

func structures() -> PackedInt32Array: return base.structures()

func wrecks() -> PackedInt32Array: return base.wrecks()

func flags(id: int) -> int: return base.flags(id)

func radius(id: int) -> float: return base.radius(id)

func def_kind(id: int) -> int: return base.def_kind(id)

func cargo(id: int) -> float: return base.cargo(id)

func cargo_kind(id: int) -> int: return base.cargo_kind(id)

func link(id: int) -> int: return base.link(id)

func boost_state(id: int) -> int: return base.boost_state(id)

func boost_cooldown01(id: int) -> float: return base.boost_cooldown01(id)

func flip_cooldown01(id: int) -> float: return base.flip_cooldown01(id)

func rockets(id: int) -> int: return base.rockets(id)

func dock_state(id: int) -> int: return base.dock_state(id)

func service_progress(id: int) -> Vector3: return base.service_progress(id)

func service_state(id: int) -> int: return base.service_state(id)

func pad_queue(pad: int) -> PackedInt32Array: return base.pad_queue(pad)

func pad_occupant(pad: int) -> int: return base.pad_occupant(pad)

func nearest_friendly_pad(id: int) -> int: return base.nearest_friendly_pad(id)

func order_head(id: int) -> OrderSpec: return base.order_head(id)

func order_issuer(id: int) -> int: return base.order_issuer(id)

func pending_order(id: int) -> OrderSpec: return base.pending_order(id)

func incoming_rockets(id: int) -> int: return base.incoming_rockets(id)

func projectiles_near(p: Vector3, r: float, team_mask: int) -> PackedInt32Array: return base.projectiles_near(p, r, team_mask)

func overlay(id: int) -> int: return base.overlay(id)

func ai_tag(id: int) -> int: return base.ai_tag(id)

func field_remaining(node: int) -> int: return base.field_remaining(node)

func path_grid_version(face: int) -> int: return base.path_grid_version(face)

func stockpile_cap(p_team: int) -> Vector2i: return base.stockpile_cap(p_team)

func power_balance(p_team: int) -> Vector2: return base.power_balance(p_team)

func unit_count(player: int) -> int: return base.unit_count(player)

func supply01(id: int) -> float: return base.supply01(id)

func shield01(id: int) -> float: return base.shield01(id)

func wreck_ore(id: int) -> float: return base.wreck_ore(id)

func wreck_life_s(id: int) -> float: return base.wreck_life_s(id)

func production_queue(factory: int) -> PackedInt32Array: return base.production_queue(factory)

func production_progress01(factory: int) -> float: return base.production_progress01(factory)

func tech_available(p_team: int, p_def_id: int) -> bool: return base.tech_available(p_team, p_def_id)

func auto_replenish_target(player: int, p_def_id: int) -> int: return base.auto_replenish_target(player, p_def_id)

func player_score(slot: int) -> Vector2i: return base.player_score(slot)

func landing_grade_last(id: int) -> int: return base.landing_grade_last(id)

func barrel_elevation(id: int) -> float: return base.barrel_elevation(id)

func team_owed(p_team: int) -> Vector2: return base.team_owed(p_team)

func team_state(p_team: int) -> TeamStateView: return base.team_state(p_team)

func player_state(slot: int) -> PlayerStateView: return base.player_state(slot)

func terrain_height(dir: Vector3) -> float: return base.terrain_height(dir)

func match_arc() -> int: return base.match_arc()

func match_phase() -> int: return base.match_phase()

func match_clock_s() -> float: return base.match_clock_s()

func read_poses(ids: PackedInt32Array, p_pos: PackedVector3Array, rot: PackedVector4Array) -> int: return base.read_poses(ids, p_pos, rot)
