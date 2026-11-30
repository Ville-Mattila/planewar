extends GdUnitTestSuite
## NET-63 integration (04 s3.3 bit 6, s3.6 rows 34-35, s3.7 `link` / `flags`; R0 B.34 A-165): one server (NetViewRig: the
## real EventRouter and SnapshotCodec) and ClientSessions over LocalTransport in one process. A client that sees the hook,
## the tow and the delivery (or a drop, or the Hauler's death) reads link() and the TETHERED flag of both ends exactly as
## LocalSimView does on the same ticks; a late joiner reads the towed wreck as TETHERED with link unknown; a Hauler
## carrying Ice with no tow reads TETHERED clear; with loss / reorder injection the view converges to the same answer.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const F_T: int = NetSimView.F_TETHERED
const HOVER_EAST: float = 60.0
const REFINERY_EAST: float = 3600.0

var _rig: NetViewRig
var _cs: ClientSession
var _world: SimWorld = null


func _start(w: SimWorld, join: bool = true, model: FaultModel = null) -> void:
	_rig = NetViewRig.new(w, WorldTestKit.content(), model)
	if join:
		_join()


func _join() -> void:
	_cs = _rig.add_client(0, 0)
	_rig.pump(4)


## The visible wreck: the client's team sees it (the scene's vision step may not have marked this one yet).
func _show(wreck: int) -> void:
	_world.store().visible_mask[EntityId.slot(wreck)] |= 1


## One tick: `act` already applied; step (the possessed ship holds `buttons`), then ENTITY_META + SNAPSHOT + EVENTS.
func _tick(buttons: int = 0, wait: int = 3) -> void:
	DockingTestKit.step_piloted(_rig.world, 0, buttons)
	var ev: Array[SimEvent] = _rig.world.drain_events()
	for wr: int in _rig.world.store().wrecks:
		_show(_rig.world.store().id_of(wr))
	_rig.send_tick(_rig.world.tick())
	_rig.send_events(ev)
	_rig.pump(wait)
	_cs.view().sample(float(_rig.world.tick()))


func _same(ids: Array[int]) -> void:
	var v: NetSimView = _cs.view()
	for id: int in ids:
		assert_int(v.link(id)).is_equal(_rig.local.link(id))
		assert_int(v.flags(id) & F_T).is_equal(_rig.local.flags(id) & F_T)


func _scene(refinery: bool = false) -> Vector3i:
	var w: SimWorld = K.world()
	_world = w
	var ref: int = K.put(w, &"refinery", 0, 0, 0.0, REFINERY_EAST) if refinery else 0
	var h: int = K.put(w, &"hauler", 0, 0, 20.0, 3000.0)
	var wr: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3000.0))
	w.store().fwd[wr] = Sphere.tangent_frame(w.store().pos[wr]).y             # the kit's wreck has no heading: the wire needs one
	assert_bool(DockingTestKit.possess(w, w.store().id_of(h), 0)).is_true()
	_show(w.store().id_of(wr))
	return Vector3i(h, wr, ref)


func test_hook_tow_and_delivery_read_like_the_local_view() -> void:
	var s: Vector3i = _scene(true)
	var world: SimWorld = _world
	_start(world)
	var hid: int = world.store().id_of(s.x)
	var wid: int = world.store().id_of(s.y)
	_show(wid)
	_tick()
	assert_bool(_cs.view().alive(wid)).is_true()                              # the wreck reaches the client
	_same([hid, wid])
	assert_int(_cs.view().link(wid)).is_equal(0)
	assert_bool(_cs.view().field_unknown(wid, &"link")).is_false()
	_tick(PilotInput.DOCK)                                                    # the hook (W12)
	assert_int(world.store().link[s.y]).is_equal(hid)
	_same([hid, wid])
	assert_int(_cs.view().link(wid)).is_equal(hid)
	assert_int(_cs.view().flags(hid) & F_T).is_equal(F_T)
	assert_int(_cs.view().flags(wid) & F_T).is_equal(F_T)
	_tick()
	_tick()
	_same([hid, wid])                                                         # towing
	assert_int(_cs.view().link(wid)).is_equal(hid)
	world.store().pos[s.x] = K.at(20.0, REFINERY_EAST + HOVER_EAST)           # fly to the Refinery: delivery
	world.store().vel[s.x] = Vector3.ZERO
	_tick()
	assert_bool(world.store().alive(wid)).is_false()
	_same([hid])
	assert_int(_cs.view().link(wid)).is_equal(0)                              # the pair ended with the delivery
	assert_int(_cs.view().flags(hid) & F_T).is_equal(0)


func test_a_drop_ends_the_tow_on_the_client() -> void:
	var s: Vector3i = _scene()
	var world: SimWorld = _world
	_start(world)
	var hid: int = world.store().id_of(s.x)
	var wid: int = world.store().id_of(s.y)
	assert_int(world.economy().salvage.try_attach(s.x, s.y)).is_equal(Salvage.Hook.OK)
	_tick()
	_same([hid, wid])
	assert_int(_cs.view().link(wid)).is_equal(hid)
	assert_int(world.economy().salvage.drop(s.x)).is_equal(1)
	_tick()
	_same([hid, wid])
	assert_int(_cs.view().link(wid)).is_equal(0)
	assert_int((_cs.view().flags(wid) | _cs.view().flags(hid)) & F_T).is_equal(0)
	assert_bool(_cs.view().field_unknown(wid, &"link")).is_false()


func test_the_towing_ships_death_frees_the_wreck_on_the_client() -> void:
	var s: Vector3i = _scene()
	var world: SimWorld = _world
	_start(world)
	var wid: int = world.store().id_of(s.y)
	assert_int(world.economy().salvage.try_attach(s.x, s.y)).is_equal(Salvage.Hook.OK)
	_tick()
	assert_int(_cs.view().link(wid)).is_equal(world.store().id_of(s.x))
	world._applier.kill(s.x)
	_tick()
	_tick()
	assert_int(world.store().link[s.y]).is_equal(0)
	_same([wid])
	assert_int(_cs.view().link(wid)).is_equal(0)
	assert_int(_cs.view().flags(wid) & F_T).is_equal(0)


func test_a_late_joiner_reads_the_towed_wreck_tethered_with_link_unknown() -> void:
	var s: Vector3i = _scene()
	var world: SimWorld = _world
	_start(world, false)
	assert_int(world.economy().salvage.try_attach(s.x, s.y)).is_equal(Salvage.Hook.OK)
	var _d: Array[SimEvent] = world.drain_events()                            # the hook happened before the client joined
	_join()
	var hid: int = world.store().id_of(s.x)
	var wid: int = world.store().id_of(s.y)
	_tick()
	var v: NetSimView = _cs.view()
	assert_bool(v.alive(wid)).is_true()
	assert_int(v.flags(wid) & F_T).is_equal(F_T)
	assert_int(v.link(wid)).is_equal(0)
	assert_bool(v.field_unknown(wid, &"link")).is_true()
	assert_int(v.flags(hid) & F_T).is_equal(0)                                # bit 6 on a ship is never TETHERED
	assert_int(world.economy().salvage.drop(s.x)).is_equal(1)
	_tick()
	_tick()
	assert_int(v.flags(wid) & F_T).is_equal(0)                                # the bit clears in the snapshot
	assert_bool(v.field_unknown(wid, &"link")).is_false()


func test_a_hauler_carrying_ice_with_no_tow_reads_tethered_clear() -> void:
	var s: Vector3i = _scene()
	var world: SimWorld = _world
	_start(world)
	world.store().cargo[s.x] = 200.0
	var hid: int = world.store().id_of(s.x)
	_tick()
	var v: NetSimView = _cs.view()
	var i: int = v.index_of(hid)
	assert_int(v.flags_byte(i) & Codec.FLAG_CLASS_BIT).is_equal(Codec.FLAG_CLASS_BIT)   # bit 6: carries cargo
	assert_int(v.flags(hid) & F_T).is_equal(0)                                          # not TETHERED
	_same([hid])


## Roster churn: the wreck leaves the client's roster (OUT_OF_VISION), the tow ends while it is away (the UNTETHERED is
## roster scope on the wreck, so the client never uses it), and the wreck re-enters with the same generation: free, not the
## old pair; the ship is not TETHERED. A wreck that re-enters while still towed reads TETHERED with link unknown.
func test_a_wreck_leaving_and_re_entering_the_roster_does_not_revive_the_pair() -> void:
	var s: Vector3i = _scene()
	var world: SimWorld = _world
	_start(world)
	var hid: int = world.store().id_of(s.x)
	var wid: int = world.store().id_of(s.y)
	assert_int(world.economy().salvage.try_attach(s.x, s.y)).is_equal(Salvage.Hook.OK)
	_tick()
	assert_int(_cs.view().link(wid)).is_equal(hid)
	_rig.send_remove(0, s.y)
	_rig.pump(3)
	assert_int(_cs.view().flags(hid) & F_T).is_equal(0)                       # the pair ended with the roster entry
	assert_int(world.economy().salvage.drop(s.x)).is_equal(1)                 # the tow ends while the wreck is away
	_tick()
	_tick()                                                                    # ENTITY_META again, then the snapshot (bit 6 clear)
	assert_bool(_cs.view().alive(wid)).is_true()
	assert_int(_cs.view().link(wid)).is_equal(0)
	assert_int(_cs.view().flags(wid) & F_T).is_equal(0)
	assert_int(_cs.view().flags(hid) & F_T).is_equal(0)
	assert_bool(_cs.view().field_unknown(wid, &"link")).is_false()
	_same([hid, wid])
	assert_int(world.economy().salvage.try_attach(s.x, s.y)).is_equal(Salvage.Hook.OK)
	_tick()
	_rig.send_remove(0, s.y)
	_rig.pump(3)
	_tick()
	_tick()                                                                    # back while still towed, no pair replayed
	assert_int(_cs.view().flags(wid) & F_T).is_equal(F_T)
	assert_int(_cs.view().link(wid)).is_equal(0)
	assert_bool(_cs.view().field_unknown(wid, &"link")).is_true()
	assert_int(_cs.view().flags(hid) & F_T).is_equal(0)


func test_loss_and_reorder_converge_to_the_local_answer() -> void:
	var s: Vector3i = _scene()
	var world: SimWorld = _world
	_start(world, true, FaultModel.preset(FaultModel.Preset.BAD, 5))
	_rig.pump(60)                                                              # the handshake takes a few round trips of 250 ms
	var hid: int = world.store().id_of(s.x)
	var wid: int = world.store().id_of(s.y)
	for _i: int in 6:
		_tick(0, 1)
	var _a: int = world.economy().salvage.try_attach(s.x, s.y)
	for _i: int in 10:
		_tick(0, 1)
	_rig.pump(40)                                                              # drain the slow reliable stream
	_cs.view().sample(float(world.tick()))
	assert_int(_cs.view().link(wid)).is_equal(hid)
	_same([hid, wid])
	var _b: int = world.economy().salvage.drop(s.x)
	for _i: int in 10:
		_tick(0, 1)
	_rig.pump(40)
	_cs.view().sample(float(world.tick()))
	assert_int(_cs.view().link(wid)).is_equal(0)
	_same([hid, wid])

