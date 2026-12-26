class_name SpectatorModel extends RefCounted
## UX-42 (06 s7.7): what the spectator overlay can follow and how replay time reads. Pure; numbers from
## content/ui/screens.json. Kinds mirror `SimView.def_kind` (test-pinned to EntityStore).

const K_SHIP: int = 1
const K_GROUND: int = 2


## Every ship and ground unit the viewer sees, by team and then id, so next / previous keep a stable order.
static func targets(v: SimView, viewer_team: int) -> PackedInt32Array:
	var found: Array[Vector2i] = []
	for id: int in v.visible_ids(viewer_team):
		var kind: int = v.def_kind(id)
		if (kind == K_SHIP or kind == K_GROUND) and v.alive(id):
			found.append(Vector2i(v.team(id), id))
	found.sort()
	var out: PackedInt32Array = PackedInt32Array()
	for e: Vector2i in found:
		var _a: bool = out.push_back(e.y)
	return out


## The target `step` places after `current` (wrapping); from no or a gone target: the first (step > 0) or the last. 0 = none.
static func stepped(list: PackedInt32Array, current: int, step: int) -> int:
	if list.is_empty():
		return 0
	var at: int = list.find(current)
	if at < 0:
		return list[0] if step >= 0 else list[list.size() - 1]
	return list[posmod(at + step, list.size())]


## What a tap on the player row of `slot` follows: the unit it flies, else its first unit, else 0.
static func target_of(v: SimView, list: PackedInt32Array, slot: int) -> int:
	var ps: PlayerStateView = v.player_state(slot)
	if ps != null and ps.possessed != 0 and list.has(ps.possessed):
		return ps.possessed
	for id: int in list:
		if v.owner(id) == slot:
			return id
	return 0


## The playback speeds, cycled by the speed button.
static func next_speed(speed: float) -> float:
	var all: PackedStringArray = StaticParams.id_list("spectate_speeds")
	for i: int in all.size():
		if is_equal_approx(all[i].to_float(), speed):
			return all[(i + 1) % all.size()].to_float()
	return 1.0


static func speed_text(speed: float) -> String:
	return "%sx" % String.num(speed, 2).trim_suffix(".0")
