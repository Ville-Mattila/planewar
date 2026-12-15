class_name ClassFlags
## Wire flags bit 6 (`Codec.FLAG_CLASS_BIT`, 04 s3.3 "shield up / cargo loaded / towing, per def class"): the one rule the
## snapshot frame filler uses per entity (NET-63, R0 B.34 A-165). Hauler class (a ship def with `cargo_ice` or `tow_slots`):
## set while the ship carries cargo or tows at least one wreck. Wreck: set while it is towed (the A-165 clause). Every other
## class leaves it clear. A client never reads the bit on a ship as TETHERED (a ferrying Hauler is not), only on a wreck;
## the TETHERED / UNTETHERED pairs are the source of `link` (NetSimView). Dome def (Shield Projector, Core): set while the dome is
## up (`SimView.shield01 > 0`, NET-66), the gate for the dome charge byte NetSimView.shield01 reads (the charge itself is the def-gated tier-A byte).
## Static, allocation-free.


## `Codec.FLAG_CLASS_BIT` or 0 for the entity of def `def_id` at roster slot `slot` with `cargo` (SimView.cargo) and the
## sim flags byte `sim_flags` (EntityStore.F_*: F_TETHERED = tows a wreck / is towed); `dome_up` = the dome of a dome def is up.
static func bit(defs: NetDefs, def_id: int, slot: int, cargo: float, sim_flags: int, dome_up: bool = false) -> int:
	if not defs.valid(def_id):
		return 0
	if defs.dome[def_id] != 0:
		return Codec.FLAG_CLASS_BIT if dome_up else 0
	var tethered: bool = (sim_flags & NetSimView.F_TETHERED) != 0
	if defs.kind_of(def_id, slot) == NetSimView.K_WRECK:
		return Codec.FLAG_CLASS_BIT if tethered else 0
	if defs.hauler[def_id] != 0 and (tethered or cargo > 0.0):
		return Codec.FLAG_CLASS_BIT
	return 0
