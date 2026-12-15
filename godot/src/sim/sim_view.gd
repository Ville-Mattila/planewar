class_name SimView extends RefCounted
## Read-only view of the simulation (01 s9.4 + 03 s15.4 + R0 C2-05). `LocalSimView` reads the arrays of a local
## `SimWorld`; net's `NetSimView` reads replicated state. Reads stay valid until the next `step()` and never
## allocate except the list getters (S3). This base is abstract: every accessor returns the neutral default
## (false, 0, -1 for "none" slots and ids, zero vectors, empty lists).


func alive(_id: int) -> bool:
	return false


func pos(_id: int) -> Vector3:
	return Vector3.ZERO


func vel(_id: int) -> Vector3:
	return Vector3.ZERO


func basis(_id: int) -> Basis:
	return Basis.IDENTITY


func def_id(_id: int) -> int:
	return -1


func owner(_id: int) -> int:
	return -1


func team(_id: int) -> int:
	return -1


func hp01(_id: int) -> float:
	return 0.0


func fuel01(_id: int) -> float:
	return 0.0


func ammo(_id: int) -> int:
	return 0


func bombs(_id: int) -> int:
	return 0


func control_state(_id: int) -> int:
	return 0


func possessor(_id: int) -> int:
	return -1


func ids_in_cell(_cell: int) -> PackedInt32Array:
	return PackedInt32Array()


func ids_near(_p: Vector3, _radius: float, _mask: int) -> PackedInt32Array:
	return PackedInt32Array()


func stockpile(_team: int) -> Vector3:
	return Vector3.ZERO


func visible_to(_team: int, _id: int) -> bool:
	return false


func tick() -> int:
	return 0


func visible_ids(_team: int) -> PackedInt32Array:
	return PackedInt32Array()


## Live ships of another team (neutral included) that `team` saw at its last Vision pass, into the caller-owned `out`
## (grown once, never shrunk); returns the count: the ids are `out[0..n)` in ascending EntityId order, a function of
## state alone (TA-63, R0 B.17 A-95; sim/vision/MODULE.md V10).
func visible_enemy_ships(_team: int, _out: PackedInt32Array) -> int:
	return 0


func ships() -> PackedInt32Array:
	return PackedInt32Array()


func structures() -> PackedInt32Array:
	return PackedInt32Array()


func wrecks() -> PackedInt32Array:
	return PackedInt32Array()


func flags(_id: int) -> int:
	return 0


func radius(_id: int) -> float:
	return 0.0


func def_kind(_id: int) -> int:
	return -1


func cargo(_id: int) -> float:
	return 0.0


func cargo_kind(_id: int) -> int:
	return 0


func link(_id: int) -> int:
	return 0


func boost_state(_id: int) -> int:
	return 0


func boost_cooldown01(_id: int) -> float:
	return 0.0


func flip_cooldown01(_id: int) -> float:
	return 0.0


func rockets(_id: int) -> int:
	return 0


func dock_state(_id: int) -> int:
	return 0


func service_progress(_id: int) -> Vector3:
	return Vector3.ZERO


func service_state(_id: int) -> int:
	return 0


func pad_queue(_pad: int) -> PackedInt32Array:
	return PackedInt32Array()


func pad_occupant(_pad: int) -> int:
	return 0


func nearest_friendly_pad(_id: int) -> int:
	return 0


func order_head(_id: int) -> OrderSpec:
	return null


func order_issuer(_id: int) -> int:
	return -1


func pending_order(_id: int) -> OrderSpec:
	return null


func incoming_rockets(_id: int) -> int:
	return 0


func projectiles_near(_p: Vector3, _r: float, _team_mask: int) -> PackedInt32Array:
	return PackedInt32Array()


## The replicated overlay byte (`ControlMachine.Overlay`): NONE, SAFETY, RECOVER_CEILING or LINK_BRIDGE; 0 for a dead id.
func overlay(_id: int) -> int:
	return 0


func ai_tag(_id: int) -> int:
	return 0


func field_remaining(_node: int) -> int:
	return 0


func path_grid_version(_face: int) -> int:
	return 0


func stockpile_cap(_team: int) -> Vector2i:
	return Vector2i.ZERO


func power_balance(_team: int) -> Vector2:
	return Vector2.ZERO


func unit_count(_player: int) -> int:
	return 0


func supply01(_id: int) -> float:
	return 0.0


## Dome charge / effective cap (0..1) of a Shield Projector or a Core with its shield up; 0.0 for a collapsed or removed
## dome or an entity without one; -1.0 when the view has no data (NetSimView until a codec carries dome charge; GD-38).
func shield01(_id: int) -> float:
	return -1.0


## Remaining Ore of a live wreck (its `hp`, GD-19); 0.0 for any other entity or a dead id; -1.0 when the view has no data
## (NetSimView until a codec task carries it; R0 B.20 A-108, GD-41).
func wreck_ore(_id: int) -> float:
	return -1.0


## Seconds a live wreck has left before W4 frees it (`spawn_tick + wreck_lifetime_s x tick_hz - tick`, never below 0.0); 0.0
## for any other entity or a dead id; -1.0 when the view has no data (NetSimView until a codec carries it; R0 A-186.2).
func wreck_life_s(_id: int) -> float:
	return -1.0


func production_queue(_factory: int) -> PackedInt32Array:
	return PackedInt32Array()


func production_progress01(_factory: int) -> float:
	return 0.0


func tech_available(_team: int, _def_id: int) -> bool:
	return false


func auto_replenish_target(_player: int, _def_id: int) -> int:
	return 0


func player_score(_slot: int) -> Vector2i:
	return Vector2i.ZERO


func landing_grade_last(_id: int) -> int:
	return -1


## GD-50: barrel elevation of a ground unit's weapon in radians above the local horizontal (BarrelSlew); 0.0 for an entity
## without a barrel or a dead id; 0.0 on a view that has not received it (NetSimView until NET-61, with field_unknown
## true; R0 B.31 A-152).
func barrel_elevation(_id: int) -> float:
	return 0.0


## GD-57 (R0 B.34 A-169): the Ore (x) and Ice (y) the sim will still charge for `team`'s QUEUED construction sites (sim/build B7)
## and unstarted factory queue items (sim/production P2), each priced as charged, with the Doctrine of the slot it charges.
## `stockpile(team)` minus this is what the team can still commit. ZERO for an invalid team and on a view that has no sim
## (NetSimView: not replicated, field_unknown true).
func team_owed(_team: int) -> Vector2:
	return Vector2.ZERO


func team_state(_team: int) -> TeamStateView:
	return null


func player_state(_slot: int) -> PlayerStateView:
	return null


func terrain_height(_dir: Vector3) -> float:
	return 0.0


func match_arc() -> int:
	return MatchArc.Arc.OPEN


func match_phase() -> int:
	return MatchRules.Phase.PLAYING


func match_clock_s() -> float:
	return 0.0


## Bulk pose read (R0 B.11 A-56): `pos[i]`, `rot[i]` = quaternion (x, y, z, w) of `basis(ids[i])`; dead or unknown ids write
## ZERO and the identity quaternion. The caller pre-sizes both arrays to `ids.size()` (S3). Returns the alive count.
## Base default: nothing is alive.
func read_poses(ids: PackedInt32Array, _pos: PackedVector3Array, _rot: PackedVector4Array) -> int:
	for i: int in ids.size():
		_pos[i] = Vector3.ZERO
		_rot[i] = Vector4(0.0, 0.0, 0.0, 1.0)
	return 0
