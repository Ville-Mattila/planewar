extends GdUnitTestSuite
## NET-63 (04 s3.7 rows `link` / `flags`; R0 B.34 A-165, B.23 A-116 / A-117): NetSimView derives the tow state from the
## TETHERED / UNTETHERED pairs (stamped, applied by `sample`): link(wreck) = the towing ship, flags() TETHERED on both ends.
## Wire flags bit 6 is only the late joiner's source: on a wreck "is towed" (TETHERED, link 0, link unknown), on a ship
## "carries cargo or tows" and never read as TETHERED (a ferrying Hauler is not TETHERED).

const G: float = 6.0
const SHIP_I: int = 7
const WRECK_I: int = EntityId.WRECK_SLOT_MIN + 3
const OTHER_I: int = EntityId.WRECK_SLOT_MIN + 4
const F_T: int = NetSimView.F_TETHERED

var _roster: Roster
var _dec: SnapshotDecoder
var _view: NetSimView


func before_test() -> void:
	_roster = Roster.new()
	var _a: bool = _roster.add(SHIP_I, 2, 9, 0, 0)
	var _b: bool = _roster.add(WRECK_I, 4, 9, 255, 255)
	var _c: bool = _roster.add(OTHER_I, 1, 9, 255, 255)
	_dec = SnapshotDecoder.new(G, 30, 0, _roster)
	_view = NetSimView.new(_roster, _dec)
	var defs: NetDefs = NetDefs.new()
	defs.gravity = G
	_view.bind(defs, null)
	_frame(10, 0, 0, 0)


func _ship() -> int:
	return EntityId.make(SHIP_I, 2)


func _wreck() -> int:
	return EntityId.make(WRECK_I, 4)


## Frame at tick `t`: ship, wreck and the other wreck as FULL records with the given wire flags bytes.
func _frame(t: int, ship_flags: int, wreck_flags: int, other_flags: int) -> void:
	var f: BaselineFrame = _dec.store.begin(t, 0)
	var p: Vector3 = Sphere.from_lat_lon(0.4, 1.1, Sphere.PLANET_RADIUS + 800.0)
	var pq: int = Codec.quantize_pos(p)
	var q: int = Codec.quantize_quat(Quaternion.IDENTITY)
	var v: int = Codec.quantize_vel(Vector3.ZERO, Codec.pos_cell(pq))
	f.set_full(SHIP_I, t, pq, q, v, 255, ship_flags, -1)
	f.set_full(WRECK_I, t, pq, q, v, 255, wreck_flags, -1)
	f.set_full(OTHER_I, t, pq, q, v, 255, other_flags, -1)
	_dec.store.newest_tick = maxi(_dec.store.newest_tick, t)


func test_a_pair_gives_link_and_tethered_on_both_ends() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 10)
	_view.sample(10.0)
	assert_int(_view.link(_wreck())).is_equal(_ship())
	assert_int(_view.flags(_wreck()) & F_T).is_equal(F_T)
	assert_int(_view.flags(_ship()) & F_T).is_equal(F_T)
	assert_int(_view.flags(_wreck()) & NetSimView.F_ALIVE).is_equal(NetSimView.F_ALIVE)
	assert_bool(_view.field_unknown(_wreck(), &"link")).is_false()
	assert_int(_view.link(_ship())).is_equal(0)                              # the ship's own link is NET-39's (pad end)


func test_the_pair_applies_at_its_tick_not_before() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 12)
	_view.sample(11.5)
	assert_int(_view.link(_wreck())).is_equal(0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)
	_view.sample(12.0)
	assert_int(_view.link(_wreck())).is_equal(_ship())


func test_untethered_clears_both_ends_and_order_is_kept() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 10)
	_view.on_tow(WRECK_I, SHIP_I, false, 10)
	_view.sample(10.0)
	assert_int(_view.link(_wreck())).is_equal(0)
	assert_int((_view.flags(_wreck()) | _view.flags(_ship())) & F_T).is_equal(0)
	assert_bool(_view.field_unknown(_wreck(), &"link")).is_false()           # a free wreck: link 0 is exact
	_view.on_tow(WRECK_I, SHIP_I, true, 11)
	_view.sample(11.0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(F_T)
	_view.on_tow(WRECK_I, SHIP_I, false, 12)
	_view.sample(12.0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)


func test_a_ship_stays_tethered_while_it_tows_another_wreck() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 10)
	_view.on_tow(OTHER_I, SHIP_I, true, 10)
	_view.sample(10.0)
	_view.on_tow(WRECK_I, SHIP_I, false, 11)
	_view.sample(11.0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(F_T)
	assert_int(_view.link(EntityId.make(OTHER_I, 1))).is_equal(_ship())
	assert_int(_view.link(_wreck())).is_equal(0)


func test_a_late_joiner_reads_a_towed_wreck_as_tethered_with_link_unknown() -> void:
	_frame(11, Codec.FLAG_CLASS_BIT, Codec.FLAG_CLASS_BIT, 0)
	_view.sample(11.0)
	assert_int(_view.flags(_wreck()) & F_T).is_equal(F_T)
	assert_int(_view.link(_wreck())).is_equal(0)
	assert_bool(_view.field_unknown(_wreck(), &"link")).is_true()
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)                       # bit 6 on a ship is never TETHERED
	assert_int(_view.flags(EntityId.make(OTHER_I, 1)) & F_T).is_equal(0)
	assert_bool(_view.field_unknown(EntityId.make(OTHER_I, 1), &"link")).is_false()


func test_a_ferrying_hauler_with_bit_6_and_no_pair_is_not_tethered() -> void:
	_frame(11, Codec.FLAG_CLASS_BIT, 0, 0)
	_view.sample(11.0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)
	assert_int(_view.flags(_ship()) & NetSimView.F_ALIVE).is_equal(NetSimView.F_ALIVE)


func test_an_event_pair_wins_over_a_wreck_bit_still_clear_in_the_rendered_frame() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 10)
	_view.sample(10.0)
	assert_int(_view.flags(_wreck()) & F_T).is_equal(F_T)
	assert_int(_view.link(_wreck())).is_equal(_ship())


func test_a_pair_with_a_ship_outside_the_roster_reads_tethered_with_link_unknown() -> void:
	_view.on_tow(WRECK_I, EventCodec.NONE_REF, true, 10)
	_view.sample(10.0)
	assert_int(_view.flags(_wreck()) & F_T).is_equal(F_T)
	assert_int(_view.link(_wreck())).is_equal(0)
	assert_bool(_view.field_unknown(_wreck(), &"link")).is_true()


## ROSTER_REMOVE as ClientSession delivers it: the roster entry goes, then the view is told.
func _remove(index: int) -> void:
	var _r: bool = _roster.remove(index, 0)
	_view.on_roster_remove(index)


func test_a_reused_wreck_slot_does_not_inherit_the_pair() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 10)
	_view.sample(10.0)
	_remove(WRECK_I)
	var _a: bool = _roster.add(WRECK_I, 5, 9, 255, 255)
	_frame(11, 0, 0, 0)
	_view.sample(11.0)
	var fresh: int = EntityId.make(WRECK_I, 5)
	assert_int(_view.link(fresh)).is_equal(0)
	assert_int(_view.flags(fresh) & F_T).is_equal(0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)                      # the old wreck left the roster: its pair ended with it


func test_a_wreck_that_leaves_the_roster_ends_its_pair_and_a_same_generation_return_is_free() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 10)
	_view.sample(10.0)
	_remove(WRECK_I)                                                         # OUT_OF_VISION; the tow then ends: no event reaches us
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)
	assert_int(_view.tow.pair_of(WRECK_I)).is_equal(NetTow.NONE)
	var _a: bool = _roster.add(WRECK_I, 4, 9, 255, 255)                      # ENTITY_META again, same generation
	_frame(12, 0, 0, 0)
	_view.sample(12.0)
	assert_int(_view.link(_wreck())).is_equal(0)
	assert_int(_view.flags(_wreck()) & F_T).is_equal(0)
	assert_bool(_view.field_unknown(_wreck(), &"link")).is_false()
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)


func test_a_wreck_that_returns_still_towed_reads_tethered_with_link_unknown() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 10)
	_view.sample(10.0)
	_remove(WRECK_I)
	var _a: bool = _roster.add(WRECK_I, 4, 9, 255, 255)
	_frame(12, 0, Codec.FLAG_CLASS_BIT, 0)
	_view.sample(12.0)
	assert_int(_view.flags(_wreck()) & F_T).is_equal(F_T)
	assert_int(_view.link(_wreck())).is_equal(0)
	assert_bool(_view.field_unknown(_wreck(), &"link")).is_true()
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)                       # the ship's pair is not replayed


func test_a_ship_removed_and_re_added_with_the_same_generation_is_not_tethered() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 10)
	_view.sample(10.0)
	_remove(SHIP_I)
	var _a: bool = _roster.add(SHIP_I, 2, 9, 0, 0)
	_frame(11, 0, 0, 0)
	_view.sample(11.0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)
	assert_int(_view.link(_wreck())).is_equal(0)                             # the ship end is gone: link unknown, not the old id
	_view.on_tow(WRECK_I, SHIP_I, false, 11)                                 # the wreck is still in the roster, so UNTETHERED arrives
	_view.sample(11.0)
	assert_bool(_view.field_unknown(_wreck(), &"link")).is_false()
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)


func test_a_tethered_applied_after_its_wreck_left_the_roster_counts_nothing() -> void:
	_view.on_tow(WRECK_I, SHIP_I, true, 12)                                  # queued, not yet applied
	_remove(WRECK_I)                                                         # its queued change is dropped
	var _a: bool = _roster.add(WRECK_I, 4, 9, 255, 255)
	_frame(12, 0, 0, 0)
	_view.sample(12.0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)
	assert_int(_view.link(_wreck())).is_equal(0)
	var _r: bool = _roster.remove(WRECK_I, 0)                                # applied while the wreck is not in the roster
	_view.on_tow(WRECK_I, SHIP_I, true, 13)
	_view.sample(13.0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)


func test_non_wreck_indices_and_bad_arguments_are_ignored() -> void:
	_view.on_tow(SHIP_I, WRECK_I, true, 10)
	_view.on_tow(-1, SHIP_I, true, 10)
	_view.on_tow(Roster.CAPACITY, SHIP_I, true, 10)
	_view.sample(10.0)
	assert_int(_view.flags(_ship()) & F_T).is_equal(0)
	assert_int(_view.flags(_wreck()) & F_T).is_equal(0)


func test_link_is_still_unknown_for_ships_and_structures() -> void:
	assert_bool(_view.field_unknown(_ship(), &"link")).is_true()
	assert_bool(NetUnknown.NEVER.has("link")).is_false()
	assert_bool(NetUnknown.NEVER.has("overlay")).is_true()


func test_the_flag_mirror_is_the_sims() -> void:
	assert_int(NetSimView.F_TETHERED).is_equal(EntityStore.F_TETHERED)
