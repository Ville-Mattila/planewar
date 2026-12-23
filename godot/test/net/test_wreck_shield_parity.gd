extends GdUnitTestSuite
## NET-66 (04 s3.3 flags bit 6 "shield up", s3.7 `shield01` / `wreck_ore`): a loopback client (NetViewRig: the real codec and
## ClientSession over LocalTransport) reads `wreck_ore` and `shield01` as LocalSimView does on the same ticks, so
## WreckHookPrompt.from_view / AssistContext.hook_available and ShieldDomePool see real values online.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const SK: GDScript = preload("res://test/unit/sim/combat/shield_test_kit.gd")
const REACH_M: float = 25.0

var _rig: NetViewRig
var _cs: ClientSession


func _start(w: SimWorld) -> void:
	_rig = NetViewRig.new(w, WorldTestKit.content())
	_cs = _rig.add_client(0, 0)
	_rig.pump(4)


func _tick(n: int = 1) -> void:
	for _i: int in n:
		_rig.world.step()
		for wr: int in _rig.world.store().wrecks:
			_rig.world.store().visible_mask[wr] |= 1
		var ev: Array[SimEvent] = _rig.world.drain_events()
		_rig.send_tick(_rig.world.tick())
		_rig.send_events(ev)
		_rig.pump(3)
	_cs.view().sample(float(_rig.world.tick()))


func _wreck(w: SimWorld, def: StringName, ore: float, east: float) -> int:
	var s: int = K.wreck_at(w, def, ore, K.at(0.0, east))
	w.store().fwd[s] = Sphere.tangent_frame(w.store().pos[s]).y
	w.store().visible_mask[s] |= 1
	return w.store().id_of(s)


func test_wreck_ore_matches_local_within_one_hp_quantum() -> void:
	var w: SimWorld = K.world()
	var h: int = K.put(w, &"hauler", 0, 0, 20.0, 3000.0)
	var a: int = _wreck(w, &"bomber", 30.0, 3010.0)
	var b: int = _wreck(w, &"dart", 1.0, 3040.0)
	_start(w)
	_tick()
	var v: NetSimView = _cs.view()
	var hid: int = w.store().id_of(h)
	for id: int in [a, b]:
		assert_bool(v.alive(id)).is_true()
		var d: float = v.defs.hp[v.def_id(id)]
		assert_float(v.wreck_ore(id)).is_greater_equal(0.0)
		assert_float(v.wreck_ore(id)).is_equal_approx(_rig.local.wreck_ore(id), d / 255.0)
		assert_bool(v.field_unknown(id, &"wreck_ore")).is_false()
	assert_float(v.wreck_ore(hid)).is_equal(0.0)                               # a ship is not a wreck: the SimView default
	assert_float(v.wreck_ore(0)).is_equal(0.0)


func test_a_wreck_made_by_a_death_reads_its_ore() -> void:
	var w: SimWorld = K.world()
	var s: int = K.put(w, &"hauler", 0, 0, 20.0, 3000.0)
	var _e: Array[SimEvent] = K.kill(w, s)
	assert_int(w.store().wrecks.size()).is_greater(0)
	_start(w)
	_tick()
	var v: NetSimView = _cs.view()
	for ws: int in w.store().wrecks:
		var id: int = w.store().id_of(ws)
		assert_bool(v.alive(id)).is_true()
		assert_float(v.wreck_ore(id)).is_greater_equal(0.0)
		assert_float(v.wreck_ore(id)).is_equal_approx(_rig.local.wreck_ore(id), v.defs.hp[v.def_id(id)] / 255.0)


func test_hook_prompt_matches_local_for_the_same_state() -> void:
	var w: SimWorld = K.world()
	var h: int = K.put(w, &"hauler", 0, 0, 20.0, 3000.0)
	var hid: int = w.store().id_of(h)
	var near: int = _wreck(w, &"dart", 60.0, 3010.0)
	_start(w)
	_tick()
	var v: NetSimView = _cs.view()
	assert_bool(WreckHookPrompt.from_view(v, hid, 1, REACH_M)).is_true()
	assert_bool(WreckHookPrompt.from_view(v, hid, 1, REACH_M)).is_equal(WreckHookPrompt.from_view(_rig.local, hid, 1, REACH_M))
	assert_int(w.economy().salvage.try_attach(h, EntityId.slot(near))).is_equal(Salvage.Hook.OK)     # the only wreck is towed: no prompt
	_tick(2)
	assert_bool(WreckHookPrompt.from_view(_rig.local, hid, 1, REACH_M)).is_false()
	assert_bool(WreckHookPrompt.from_view(v, hid, 1, REACH_M)).is_false()
	assert_bool(WreckHookPrompt.from_view(v, hid, 0, REACH_M)).is_false()                    # no slot


func test_shield01_of_a_core_and_a_projector_follows_the_dome() -> void:
	var w: SimWorld = SK.world()
	var core: int = SK.core_slot(w)
	var proj: int = SK.projector(w, 400.0)
	var _f: int = SK.fill(w, core, proj)
	_start(w)
	_tick()
	var v: NetSimView = _cs.view()
	var cid: int = w.store().id_of(core)
	var pid: int = w.store().id_of(proj)
	for id: int in [cid, pid]:
		assert_bool(v.alive(id)).is_true()
		assert_float(_rig.local.shield01(id)).is_equal(1.0)
		assert_float(v.shield01(id)).is_equal_approx(_rig.local.shield01(id), 1.0 / 255.0)
		assert_bool(v.field_unknown(id, &"shield01")).is_false()
	var shot: int = SK.hit(w, proj, 1)                                          # one absorbed bomb: a partial charge
	assert_int(shot).is_equal(1)
	_tick(2)
	var part: float = _rig.local.shield01(pid)
	assert_float(part).is_between(0.01, 0.99)
	assert_float(v.shield01(pid)).is_equal_approx(part, 1.0 / 255.0)
	assert_float(v.shield01(cid)).is_equal_approx(_rig.local.shield01(cid), 1.0 / 255.0)
	assert_float(v.barrel_elevation(pid)).is_equal(0.0)                         # the dome byte is not a barrel
	var hid: int = w.store().id_of(K.put(w, &"hauler", 0, 0, 20.0, 3000.0))
	_tick()
	assert_float(v.shield01(hid)).is_equal(0.0)                                 # no dome: the SimView default, never -1.0


func test_a_collapsed_dome_clears_the_bit() -> void:
	var w: SimWorld = SK.world()
	var core: int = SK.core_slot(w)
	var cid: int = w.store().id_of(core)
	_start(w)
	_tick()
	var v: NetSimView = _cs.view()
	assert_float(v.shield01(cid)).is_equal(1.0)
	SK.collapse(w, core)                                                         # a shot above the charge: the dome collapses
	_tick(2)
	assert_float(_rig.local.shield01(cid)).is_equal(0.0)
	assert_float(v.shield01(cid)).is_equal(0.0)


## The real server path (ServerSession + FrameFiller over LocalTransport): the Core dome bit and the wreck ore reach the client.
func test_the_server_session_path_replicates_the_dome_bit_and_the_wreck() -> void:
	var w: SimWorld = SK.world()
	var core: int = SK.core_slot(w)
	var cid: int = w.store().id_of(core)
	var wid: int = _wreck(w, &"dart", 60.0, 3010.0)
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var cs: ClientSession = rig.add_client(0, 0)
	assert_int(rig.join_all()).is_less(20)
	rig.step(6)
	var v: NetSimView = cs.view()
	assert_bool(v.alive(cid)).is_true()
	assert_float(v.shield01(cid)).is_equal(w.view().shield01(cid))
	assert_float(v.shield01(cid)).is_greater(0.0)
	assert_float(v.wreck_ore(wid)).is_greater_equal(0.0)
	assert_float(v.wreck_ore(wid)).is_equal_approx(w.view().wreck_ore(wid), v.defs.hp[v.def_id(wid)] / 255.0)
	assert_int(rig.total_malformed()).is_equal(0)


## Partial charge through ServerSession + FrameFiller: a Shield Projector after one absorbed bomb reads the sim's fraction.
func test_the_server_session_path_replicates_a_partial_charge() -> void:
	var w: SimWorld = SK.world()
	var proj: int = SK.projector(w, 400.0)
	var _f: int = SK.fill(w, proj)
	assert_int(SK.hit(w, proj, 1)).is_equal(1)
	var pid: int = w.store().id_of(proj)
	var ship: int = SK.put(w, &"dart", WorldTestKit.at(60.0, 420.0))        # the possessed unit keeps the dome in tier A
	var before: float = w.view().shield01(pid)
	assert_float(before).is_between(0.01, 0.99)
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var cs: ClientSession = rig.add_client(0, 0)
	assert_int(rig.join_all()).is_less(20)
	var _seq: int = rig.clients[0].send_command(Command.possess(rig.slots[0], ship))
	rig.step(30)
	var after: float = w.view().shield01(pid)                                  # the dome recharges while the rig runs
	var v: NetSimView = cs.view()
	assert_bool(v.alive(pid)).is_true()
	assert_float(v.shield01(pid)).is_between(minf(before, after) - 1.0 / 255.0, maxf(before, after) + 1.0 / 255.0)
	assert_float(absf(v.shield01(pid) - after)).is_less(0.1)
	assert_bool(v.field_unknown(pid, &"shield01")).is_false()
	assert_int(rig.total_malformed()).is_equal(0)
