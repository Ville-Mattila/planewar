class_name NetDefReads extends RefCounted
## NetSimView's def-gated reads: hp, flags, the barrel elevation and dome charge of the tier-A byte (NET-61, NET-66) and a wreck's
## Ore (split out of net_sim_view.gd by NET-39). Keeps the last dome charge seen per roster index.

var _dome_last: PackedFloat32Array = PackedFloat32Array()   # per roster index: the last dome charge from a held byte, -1 none
var _dome_gen: PackedInt32Array = PackedInt32Array()


func _init() -> void:
	var _r: int = _dome_last.resize(Roster.CAPACITY) | _dome_gen.resize(Roster.CAPACITY)
	_dome_last.fill(-1.0)


## The pilot block's hull for the own possessed unit, else the frame's hp byte.
static func hp01(v: NetSimView, id: int) -> float:
	var i: int = v.index_of(id)
	if i < 0:
		return 0.0
	if i == v.own_index():
		var d: int = v.roster.def_of(i)
		var m: float = v.defs.hp[d] if v.defs.valid(d) else 0.0
		return clampf(float(v.decoder.pilot.hull) / m, 0.0, 1.0) if m > 0.0 else 0.0
	var f: BaselineFrame = v.pose.frame()
	return Codec.dequantize_hp(f.hp[i]) if f != null else 0.0


## ALIVE from the roster, DOCKED from the wire bit, POSSESSABLE from the def, TETHERED from the pairs (NetTow).
static func flags(v: NetSimView, id: int) -> int:
	var i: int = v.index_of(id)
	if i < 0:
		return 0
	var out: int = NetSimView.F_ALIVE
	if (v.flags_byte(i) & Codec.FLAG_DOCKED) != 0:
		out |= NetSimView.F_DOCKED
	var d: int = v.roster.def_of(i)
	if v.defs.valid(d) and v.defs.possessable[d] != 0 and v.defs.kind_of(d, i) != NetSimView.K_WRECK:
		out |= NetSimView.F_POSSESSABLE
	if v.tow.tethered(i, v.flags_byte(i)):
		out |= NetSimView.F_TETHERED
	return out


## R0 B.31 A-152 (NET-61): the barrel byte held from tier A (BaselineFrame.barrel); 0.0 + field_unknown at tier B / C or
## after a KEYFRAME, 0.0 known without a barrel. The possessing client shows this replicated value too.
func barrel_elevation(v: NetSimView, id: int) -> float:
	var i: int = v.index_of(id)
	var f: BaselineFrame = v.pose.frame()
	if i < 0 or f == null or not v.defs.valid(v.roster.def_of(i)) or v.defs.barrel_def[v.roster.def_of(i)] == 0:
		return 0.0
	return v.defs.barrel_rad(v.roster.def_of(i), f.barrel[i])


## NET-66: a dome def's charge / cap (0..1) from its tier-A byte (within 1 / 255); 0.0 when flags bit 6 ("shield up") is
## clear, for a collapsed dome and for any entity without one. Bit 6 up with no byte held (tier B / C, after a KEYFRAME)
## reads the last charge this view saw (or 1.0 when none) with `field_unknown` true.
func shield01(v: NetSimView, id: int) -> float:
	var i: int = v.index_of(id)
	var d: int = v.roster.def_of(i) if i >= 0 else -1
	if i < 0 or not v.defs.valid(d) or v.defs.dome[d] == 0 or (v.flags_byte(i) & Codec.FLAG_CLASS_BIT) == 0:
		return 0.0
	var f: BaselineFrame = v.pose.frame()
	if _dome_gen[i] != v.roster.generation_of(i):
		_dome_gen[i] = v.roster.generation_of(i)
		_dome_last[i] = -1.0
	if f != null and f.barrel[i] != 0:
		_dome_last[i] = v.defs.barrel_rad(d, f.barrel[i])
	return _dome_last[i] if _dome_last[i] >= 0.0 else 1.0


## NET-66: the Ore of a live wreck from its hp byte (the sim's wreck hp is the Ore) x the from-def hp: within one hp
## quantum, saturating at the from-def hp; 0.0 for any other entity or a dead id.
static func wreck_ore(v: NetSimView, id: int) -> float:
	var i: int = v.index_of(id)
	var d: int = v.roster.def_of(i) if i >= 0 else -1
	return v.hp01(id) * v.defs.hp[d] if i >= 0 and v.defs.valid(d) and v.defs.kind_of(d, i) == NetSimView.K_WRECK else 0.0
