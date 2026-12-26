class_name Ai29Kit extends RefCounted
## AI-29 fixtures: the AI-23 cradle world with two human players (slot 0 team 0, slot 2 team 1; no bots), the shipped
## `AiSession` driver behind a recording hook, so every command the AI submits and every alert it raises is seen.

const HZ: int = 30
const MAP: String = "res://content/maps/cradle"
const MIN: int = 60 * HZ


## Forwards to the sim's sink and records `submit` and `adjutant_alert`.
class Recorder extends CommandSinkBase:
	var inner: CommandSinkBase
	var tick: int = 0
	var cmds: Array[Command] = []
	var ticks: PackedInt32Array = PackedInt32Array()
	var codes: PackedInt32Array = PackedInt32Array()
	var alerts: int = 0

	func submit(cmd: Command) -> CommandResult:
		var r: CommandResult = inner.submit(cmd)
		cmds.append(cmd)
		var _a: bool = ticks.push_back(tick)
		var _b: bool = codes.push_back(r.code)
		return r

	func adjutant_alert(team: int, player: int, def_id: int, pos: Vector3) -> void:
		alerts += 1
		inner.adjutant_alert(team, player, def_id, pos)

	func drive(id: int, input: PilotInput) -> bool:
		return inner.drive(id, input)

	func set_ai_tag(id: int, tag: int) -> void:
		inner.set_ai_tag(id, tag)

	func end_overlay(id: int) -> void:
		inner.end_overlay(id)

	func pathing() -> Pathing:
		return inner.pathing()

	func complete_head(id: int) -> bool:
		return inner.complete_head(id)

	func fail_head(id: int, reason: int) -> bool:
		return inner.fail_head(id, reason)

	func set_head_progress(id: int, value: int) -> bool:
		return inner.set_head_progress(id, value)


class Hook extends SimAiHook:
	var driver: AiDriver
	var rec: Recorder = Recorder.new()

	func on_tick(tick: int, view: SimView, sink: CommandSinkBase) -> void:
		rec.inner = sink
		rec.tick = tick
		driver.on_tick(tick, view, rec)

	func on_event(ev: SimEvent) -> void:
		driver.on_event(ev)

	func serialize() -> PackedByteArray:
		return driver.serialize()

	func deserialize(bytes: PackedByteArray) -> bool:
		return driver.deserialize(bytes)


static func content() -> ContentSet:
	return Ai16Kit.content()


static func driver(w: SimWorld, seed_value: int = 5) -> AiDriver:
	return AiSession.make(content(), w.terrain(), MAP, Rng.new(seed_value), PackedInt32Array([0, 1]))


## A started world with the hook set and the start kits' ground units registered.
static func world(hook: Hook, seed_value: int = 5) -> SimWorld:
	var w: SimWorld = Ai23Kit.world(seed_value, &"cradle", true, &"vanguard", &"vanguard", true, content())
	w.add_player(0, 0, &"vanguard", PlayerTable.KIND_HUMAN)
	w.add_player(2, 1, &"vanguard", PlayerTable.KIND_HUMAN)
	hook.driver = driver(w, seed_value)
	w.set_ai_hook(hook)
	var table: PackedByteArray = AiClassTable.from_content(content())
	for s: int in w.store().ground:
		var cls: int = AiClassTable.class_of(table, w.store().def_id[s])
		if cls != AiClassTable.NONE:
			var _r: bool = hook.driver.register(w.store().id_of(s), cls)
	return w


static func def(id: StringName) -> int:
	return int(content().entity_index.get(id, -1))


## The def a BUILD / PRODUCE command names.
static func def_of(cmd: Command) -> int:
	return cmd.payload.decode_u16(0)


static func first_of(w: SimWorld, team: int, def_id: int) -> int:
	for live: PackedInt32Array in [w.store().structures, w.store().ships, w.store().ground]:
		for s: int in live:
			if w.store().team[s] == team and w.store().def_id[s] == def_id:
				return w.store().id_of(s)
	return 0


## Steps `n` ticks; returns how many ADJUTANT alerts the sim emitted.
static func run(w: SimWorld, n: int) -> int:
	var alerts: int = 0
	for _i: int in n:
		w.step()
		for e: SimEvent in w.drain_events():
			alerts += 1 if e.kind == SimEvent.Kind.ALERT and e.a == AlertKind.Kind.ADJUTANT else 0
	return alerts
