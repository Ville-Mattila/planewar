extends GdUnitTestSuite
## NET-67: a real SimWorld, ServerSession and ClientSession; the possessed Dart's gun fires, the sim hits, and nothing
## here writes a shot, a seed or a HIT. No tracer is drawn past the target it hit.

const RANGE_M: float = 260.0
const FIRE_TICKS: int = 200
const DRAIN_TICKS: int = 60
const ALT_M: float = 500.0
const SLACK_M: float = 30.0            ## one tick of a 700 m/s slug plus 830 m/s closing rounding


func test_every_shot_that_hits_ends_at_its_target_on_a_clean_link() -> void:
	_run(null)


func test_every_shot_that_hits_ends_at_its_target_at_target() -> void:
	_run(FaultModel.preset(FaultModel.Preset.TARGET, 67))


## Holds both ships still, 260 m apart along the Dart's nose, the Hauler never dying.
func _pin(w: SimWorld, shooter: int, target: int, hull: float) -> void:
	var st: EntityStore = w.store()
	var a: int = EntityId.slot(shooter)
	var b: int = EntityId.slot(target)
	st.pos[a] = WorldTestKit.at(ALT_M, 0.0)
	st.pos[b] = WorldTestKit.at(ALT_M, RANGE_M)
	st.vel[a] = Vector3.ZERO
	st.vel[b] = Vector3.ZERO
	st.fwd[a] = Vector3(0.0, 1.0, 0.0)
	st.up[a] = Vector3(1.0, 0.0, 0.0)
	st.hp[b] = hull


func _run(model: FaultModel) -> void:
	var w: SimWorld = WorldTestKit.world()
	var shooter: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(ALT_M, 0.0))
	var target: int = WorldTestKit.spawn(w, &"hauler", 1, 1, WorldTestKit.at(ALT_M, RANGE_M))
	var hull: float = w.store().hp[EntityId.slot(target)]
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content(), null, model)
	var cs: ClientSession = rig.add_client(0, 0)
	_pin(w, shooter, target, hull)
	assert_int(rig.join_all(60)).is_less(60)
	var _seq: int = cs.send_command(Command.possess(0, shooter))
	for _i: int in 30:
		_pin(w, shooter, target, hull)
		rig.step()
	assert_int(rig.session.possessed_of(0)).is_equal(shooter)
	var drawn: Dictionary[int, int] = {}
	var pos: PackedVector3Array = PackedVector3Array()
	var vel: PackedVector3Array = PackedVector3Array()
	var info: PackedInt32Array = PackedInt32Array()
	var hits: int = 0
	var worst: float = 0.0
	for t: int in FIRE_TICKS + DRAIN_TICKS:
		var input: PilotInput = PilotInput.new()
		input.buttons = PilotInput.FIRE1 if t < FIRE_TICKS else 0
		_pin(w, shooter, target, hull)
		rig.send_input(0, input)
		rig.step()
		for e: WireEvent in cs.events:
			hits += 1 if e.kind == Protocol.EventKind.HIT else 0
		for k: int in cs.view().read_shots(pos, vel, info):
			var row: int = k * NetSimView.SHOT_STRIDE
			drawn[info[row + 1] | (info[row + 2] << 8)] = 1
			worst = maxf(worst, pos[k].y)
	print("NET67 host %s hits=%d shots_drawn=%d farthest_m=%.0f (target %.0f)"
			% ["clean" if model == null else "target", hits, drawn.size(), worst, RANGE_M])
	assert_int(hits).is_greater(40)
	assert_int(drawn.size()).is_greater(40)
	assert_float(worst).is_greater(RANGE_M * 0.5)
	assert_float(worst).is_less(RANGE_M + SLACK_M)
