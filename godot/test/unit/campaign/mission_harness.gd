class_name MissionHarness extends RefCounted
## Drives a MissionRuntime against a ScriptedSimView (GD-29 tests): `step` advances one tick with the given events.

const DART: int = 0
const HARVESTER: int = 256
const CORE: int = 512
const OUTPOST: int = 520
const RELAY: int = 530
const EXTRACTOR: int = 540

var view: ScriptedSimView = ScriptedSimView.new()
var runtime: MissionRuntime = null
var sink: MissionSinkSpy = MissionSinkSpy.new()
var mission: MissionDef = null


## `objectives` and `fail` are arrays of {kind, params, ...}; ids default to o1.. in order.
static func make(objectives: Array, fail: Array = [], extra: Dictionary = {}) -> MissionHarness:
	var h: MissionHarness = MissionHarness.new()
	var objs: Array = []
	for i: int in objectives.size():
		var o: Dictionary = (objectives[i] as Dictionary).duplicate()
		if not o.has("id"):
			o["id"] = "o%d" % (i + 1)
		objs.append(o)
	var d: Dictionary = {"id": "m_test", "map": "cradle", "player_slot": 0, "teams": [[0], [1]], "rules": {},
			"assist_options": ["economy", "pilot"], "objectives": objs, "fail": fail, "triggers": []}
	d.merge(extra, true)
	h.mission = MissionDef.from_dict(d)
	if ContentDB.scoring == null:
		var _l: Result = ContentDB.load_all()     # the runtime reads the shared-kill window from scoring.json (A-221)
	h.runtime = MissionRuntime.new(h.mission, h.sink)
	h.runtime.set_def_resolver(MissionHarness.resolve)
	h.runtime.set_features({&"gate_a": Vector3(0.0, 0.0, 6100.0), &"gate_b": Vector3(0.0, 0.0, -6100.0), &"relay_site": Vector3(500.0, 0.0, 0.0)})
	return h


static func resolve(name: StringName) -> int:
	var table: Dictionary = {&"dart": DART, &"harvester": HARVESTER, &"core": CORE, &"outpost": OUTPOST, &"relay_station": RELAY, &"ice_extractor": EXTRACTOR}
	return table.get(name, -1)


## `placed`: the events come from before the step (a host's placement), stamped with the tick before (sim S5).
func step(events: Array[SimEvent] = [], ticks: int = 1, placed: bool = false) -> void:
	for _i: int in ticks:
		view.now += 1
		for e: SimEvent in events:
			e.tick = view.now - (1 if placed else 0)
		runtime.on_tick(view, events)
		events = []


## Advances to mission second `s` with no events.
func run_to(s: float) -> void:
	var hz: float = 1.0 / runtime._ctx.dt_s
	var target: int = roundi(s * hz)
	while view.now < target:
		step()


func state(i: int = 0) -> ObjectiveState:
	return runtime.objective_states()[i]


static func ev(kind: SimEvent.Kind, a: int = 0, b: int = 0, team: int = 0, at: Vector3 = Vector3.ZERO, value: float = 0.0,
		extra: PackedByteArray = PackedByteArray()) -> Array[SimEvent]:
	var e: SimEvent = SimEvent.new()
	e.kind = kind
	e.a = a
	e.b = b
	e.team = team
	e.pos = at
	e.value = value
	e.extra = extra
	var out: Array[SimEvent] = [e]
	return out
