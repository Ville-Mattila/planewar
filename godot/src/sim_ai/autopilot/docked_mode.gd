class_name DockedMode extends RefCounted
## AI-45: the DOCKED mode of the ship brains against the real Docking (05 s6.2 as amended by R0 B.24 A-119). A ship
## parked on a service pad keeps its brain mode DOCKED (thrust 0, nothing driven) until `leaves` says so: its service
## is complete (`SimView.service_progress` full, the state SERVICED announces), or an ALERT WAITING_FOR_ICE / WAITING_FOR_ORE
## named it (`note_alert` sets `AiState.OV_SVC_PAUSED`, fed by `AiDriver.on_event`) and `fuel01` has reached
## `landing.auto_launch_fuel01` (02 s2.3: an AUTO ship waits until fuel >= 50 %). Then the brain is in LAUNCH mode and
## drives full thrust along the pad normal; the sim's thrust hold (flight_common, A-119) does the rest. The Bomber leaves only on an order (05 s2.5 row 3). The sim completes a RETURN head at SERVICED or LAUNCHED (R0 B.34 A-167), so no brain pops it. All numbers are defs; static, no allocation.


## ALERT event (a = AlertKind, b = ship): remembers a service pause for a registered ship of a class that hears it
## (`AiBrain.hears_service_pause`); the memory survives Overlays.enter / clear and ends when the ship flies (`clear`).
static func note_alert(st: AiState, ev: SimEvent, brains: Array[AiBrain]) -> void:
	if ev.a != AlertKind.Kind.WAITING_FOR_ICE and ev.a != AlertKind.Kind.WAITING_FOR_ORE:
		return
	var s: int = EntityId.slot(ev.b)
	if s <= 0 or s >= st.capacity or st.cls[s] == AiState.NO_CLASS or st.eid[s] != ev.b:
		return
	var br: AiBrain = brains[st.cls[s]] if st.cls[s] < brains.size() else null
	if br != null and br.hears_service_pause():   # ships only: construction / production alerts name structures
		st.ov_flags[s] |= AiState.OV_SVC_PAUSED


## True when the docked ship `id` (slot `s`) should launch now. `needs_order`: the Bomber, which only leaves on an
## order: an order head exists (BUG-7). A RETURN head is the one order that waits for the full service, as every class
## does: Docking completes it at SERVICED (A-167) and the order behind it, if any, leads at the next think; one that is
## still standing over a full service (issued after SERVICED) leaves and is completed at LAUNCHED. `auto_launch01`: the
## class's landing.auto_launch_fuel01 (negative: no pause exit). `launch_pad` (R0 A-189): the ship is DOCKED on a
## `launch_pad` structure (the Shipyard), which gives no service: a released ship leaves at once (D13 hold, then patrols) and
## the socket is free for the next one; the order rule of `needs_order` (Bomber) comes first and is unchanged.
static func leaves(id: int, s: int, view: SimView, st: AiState, needs_order: bool, auto_launch01: float, launch_pad: bool = false) -> bool:
	var pr: Vector3 = view.service_progress(id)
	var full: bool = pr.x >= 1.0 and pr.y >= 1.0 and pr.z >= 1.0
	if needs_order:
		var head: OrderSpec = view.order_head(id)
		return head != null and (head.kind != OrderSpec.Kind.RETURN or full)
	if full or launch_pad:
		return true
	return (st.ov_flags[s] & AiState.OV_SVC_PAUSED) != 0 and auto_launch01 >= 0.0 and view.fuel01(id) >= auto_launch01


## The pause memory ends with the stay.
static func clear(st: AiState, s: int) -> void:
	st.ov_flags[s] &= ~AiState.OV_SVC_PAUSED


## R0 A-189: by def id, 1 = a `launch_pad` structure (the Shipyard: gives no service); built once at bind.
static func launch_pad_defs(c: ContentSet) -> PackedByteArray:
	var out: PackedByteArray = PackedByteArray()
	var _r: int = out.resize(DefRanges.END)
	for sd: StructureDef in c.structures:
		var d: int = c.entity_index.get(sd.id, -1)
		if d >= 0 and d < DefRanges.END and sd.raw.get("launch_pad", false) == true:
			out[d] = 1
	return out


## True when docked ship `id` sits on a `launch_pad` structure (`by_def` from `launch_pad_defs`).
static func on_launch_pad(id: int, view: SimView, by_def: PackedByteArray) -> bool:
	var d: int = view.def_id(view.link(id))
	return d >= 0 and d < by_def.size() and by_def[d] != 0
