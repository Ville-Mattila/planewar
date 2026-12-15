extends GdUnitTestSuite
## NET-63 (04 s3.3 flags bit 6, "per def class"; R0 B.34 A-165): ClassFlags.bit is the one rule the snapshot frame filler
## uses. A Hauler class ship (cargo_ice or tow_slots in its def) sets it while it carries cargo or tows at least one wreck;
## a wreck sets it while it is towed; every other def class leaves it clear (the dome row of the same bit is NET-66, below).

var _defs: NetDefs
var _hauler: int
var _dart: int


func before_test() -> void:
	_defs = NetDefs.new(WorldTestKit.content())
	_hauler = WorldTestKit.def_id(&"hauler")
	_dart = WorldTestKit.def_id(&"dart")


func test_the_hauler_class_table_comes_from_the_defs() -> void:
	assert_int(_defs.hauler[_hauler]).is_equal(1)
	assert_int(_defs.hauler[_dart]).is_equal(0)
	var n: int = 0
	for d: int in _defs.hauler.size():
		n += _defs.hauler[d]
	assert_int(n).is_equal(1)                                                # only the Hauler in the shipped defs


func test_a_hauler_sets_the_bit_with_cargo_or_a_tow_and_not_otherwise() -> void:
	assert_int(ClassFlags.bit(_defs, _hauler, 5, 0.0, EntityStore.F_ALIVE)).is_equal(0)
	assert_int(ClassFlags.bit(_defs, _hauler, 5, 100.0, EntityStore.F_ALIVE)).is_equal(Codec.FLAG_CLASS_BIT)
	assert_int(ClassFlags.bit(_defs, _hauler, 5, 0.0, EntityStore.F_ALIVE | EntityStore.F_TETHERED)).is_equal(Codec.FLAG_CLASS_BIT)
	assert_int(ClassFlags.bit(_defs, _hauler, 5, 100.0, EntityStore.F_TETHERED)).is_equal(Codec.FLAG_CLASS_BIT)


func test_a_wreck_sets_the_bit_while_towed() -> void:
	var w: int = EntityId.WRECK_SLOT_MIN + 2
	assert_int(ClassFlags.bit(_defs, _dart, w, 0.0, EntityStore.F_ALIVE)).is_equal(0)
	assert_int(ClassFlags.bit(_defs, _dart, w, 0.0, EntityStore.F_ALIVE | EntityStore.F_TETHERED)).is_equal(Codec.FLAG_CLASS_BIT)
	assert_int(ClassFlags.bit(_defs, _hauler, w, 50.0, EntityStore.F_ALIVE)).is_equal(0)   # a Hauler's wreck is a wreck: cargo is not read


func test_other_classes_leave_the_bit_clear() -> void:
	assert_int(ClassFlags.bit(_defs, _dart, 5, 0.0, EntityStore.F_TETHERED)).is_equal(0)
	assert_int(ClassFlags.bit(_defs, _dart, 5, 9.0, EntityStore.F_ALIVE)).is_equal(0)
	assert_int(ClassFlags.bit(_defs, -1, 5, 9.0, EntityStore.F_TETHERED)).is_equal(0)
	assert_int(ClassFlags.bit(_defs, 99999, 5, 9.0, EntityStore.F_TETHERED)).is_equal(0)


func test_the_bit_is_the_codec_class_bit_and_survives_the_wire() -> void:
	var f: int = Codec.make_flags(Protocol.ControlState.AUTO, ClassFlags.bit(_defs, _hauler, 5, 1.0, 0))
	assert_int(f & Codec.FLAG_CLASS_BIT).is_equal(Codec.FLAG_CLASS_BIT)
	assert_int(Codec.spare_to_flags(Codec.flags_to_spare(f)) & Codec.FLAG_CLASS_BIT).is_equal(Codec.FLAG_CLASS_BIT)   # tier B keeps it (A-24)


## NET-66: a def with a dome (Core, Shield Projector) sets the bit while its dome is up; nothing else reads it.
func test_a_dome_def_sets_the_bit_while_its_dome_is_up() -> void:
	var core: int = WorldTestKit.def_id(&"core")
	var proj: int = WorldTestKit.def_id(&"shield_projector")
	assert_int(_defs.dome[core]).is_equal(1)
	assert_int(_defs.dome[proj]).is_equal(1)
	assert_int(_defs.dome[_dart]).is_equal(0)
	for d: int in [core, proj]:
		assert_int(ClassFlags.bit(_defs, d, 5, 0.0, EntityStore.F_ALIVE, true)).is_equal(Codec.FLAG_CLASS_BIT)
		assert_int(ClassFlags.bit(_defs, d, 5, 0.0, EntityStore.F_ALIVE, false)).is_equal(0)
	assert_int(ClassFlags.bit(_defs, _dart, 5, 0.0, EntityStore.F_ALIVE, true)).is_equal(0)   # no dome def: the flag is ignored
