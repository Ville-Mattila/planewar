class_name SfxRouter
extends RefCounted
## Maps drained `SimEvent`s to sound ids and requests them from an `AudioEmitter` (07 s8.1 trigger column). Pure
## tables: `route`, `touchdown_id`, `alert_id`. `LANDING` carries the grade in `extra[0]` (`LandingGrade.Grade`,
## ordinals frozen: CRASH 0, BENT 1, HARD 2, FAIR 3, CLEAN 4, ACE 5, AUTO 6): CRASH, BENT, HARD play `touchdown_hard`,
## the rest `touchdown_soft`.

const HARD_GRADES: PackedInt32Array = [0, 1, 2]
const TOUCHDOWN_SOFT: StringName = &"touchdown_soft"
const TOUCHDOWN_HARD: StringName = &"touchdown_hard"
const ALERT_PRIORITY: int = 9

## 07 s8.1 alert map, indexed by `AlertKind` ordinal 0..31.
const ALERT_IDS: PackedStringArray = [
	"alert_core_attack", "alert_core_exposure", "alert_core_exposure", "alert_base_attack",
	"alert_structure_lost", "alert_low_power", "alert_bombers", "handover_request",
	"alert_harvester_lost", "alert_unit_lost", "alert_resource_wait", "alert_contested",
	"alert_chat_ping", "alert_info", "alert_resource_wait", "alert_info",
	"alert_info", "uplink_fade_static", "alert_chat_ping", "alert_info",
	"alert_resource_wait", "alert_structure_lost", "alert_resource_wait", "alert_resource_wait",
	"alert_contested", "alert_objective", "alert_core_exposure", "alert_resource_wait",
	"alert_info", "alert_dusk", "alert_chat_ping", "alert_chat_ping",
]

var emitter: AudioEmitter = null
var handled: int = 0


func _init(p_emitter: AudioEmitter = null) -> void:
	emitter = p_emitter


static func touchdown_id(grade: int) -> StringName:
	return TOUCHDOWN_HARD if HARD_GRADES.has(grade) else TOUCHDOWN_SOFT


## Sound id of an `AlertKind` ordinal; empty for out-of-range ordinals.
static func alert_id(kind: int) -> StringName:
	if kind < 0 or kind >= ALERT_IDS.size():
		return &""
	return StringName(ALERT_IDS[kind])


## Sound id for an event; `ALERT` and `LANDING` read `ev.extra[0]`. Kinds without a sound give the empty id.
static func route(ev: SimEvent) -> StringName:
	match ev.kind:
		SimEvent.Kind.DEATH: return &"explode_ship"
		SimEvent.Kind.STRUCTURE_LOST: return &"explode_structure_s"
		SimEvent.Kind.BOMB_IMPACT: return &"bomb_impact_s"
		SimEvent.Kind.HIT: return &"gun_hit_hull"
		SimEvent.Kind.DOCKED: return &"dock_clamp"
		SimEvent.Kind.SERVICED: return &"service_done"
		SimEvent.Kind.LAUNCHED: return &"launch_pad"
		SimEvent.Kind.POSSESSED: return &"possess_in"
		SimEvent.Kind.RELEASED: return &"release_out"
		SimEvent.Kind.BUILD_DONE: return &"build_done"
		SimEvent.Kind.BUILD_STARTED: return &"build_start"
		SimEvent.Kind.SHIELD_COLLAPSE: return &"shield_down"
		SimEvent.Kind.HANDOVER: return &"handover_accept"
		SimEvent.Kind.MATCH_END: return &"alert_match_end"
		SimEvent.Kind.LANDING:
			return touchdown_id(ev.extra[0] if not ev.extra.is_empty() else -1)
		SimEvent.Kind.ALERT:
			return alert_id(ev.extra[0] if not ev.extra.is_empty() else -1)
	return &""


## Requests the sound of `ev`; returns the voice index or -1.
func handle(ev: SimEvent) -> int:
	var id: StringName = route(ev)
	if id == &"" or emitter == null:
		return -1
	handled += 1
	var prio: int = ALERT_PRIORITY if ev.kind == SimEvent.Kind.ALERT else -1
	return emitter.request(id, ev.pos, prio)


func drain(events: Array[SimEvent]) -> int:
	var n: int = 0
	for ev: SimEvent in events:
		if handle(ev) >= 0:
			n += 1
	return n
