class_name ChaseHud extends Control
## The Chase HUD widget host scene (scenes/ui/chase_hud.tscn; UX-51, 06 s4.3): the status cluster and the barrel
## readout at their anchors, fed each frame for the possessed entity. Both hide when nothing is possessed.
## Thin: data comes from LandingHudData / BarrelReadoutData, placement from ChaseLayout.

@onready var status: StatusClusterView = $StatusCluster as StatusClusterView
@onready var barrel: BarrelReadoutView = $BarrelReadout as BarrelReadoutView
@onready var chip: ShieldChipView = $ShieldChip as ShieldChipView
@onready var hook_prompt: WreckHookPromptView = $WreckHookPrompt as WreckHookPromptView

var profile: UiScale.Profile = UiScale.Profile.REGULAR
var _canvas_du: Vector2 = Vector2.ZERO
var _content_w: float = 0.0
var _input_kind: int = InputClass.Kind.POINTER   ## UX-52: active input class / glyph set / bindings for the DOCK label
var _glyph_set: StringName = &"kbm"
var _bindings: BindingStore = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide_all()


## Anchors both widgets inside a canvas of `canvas_du`.
func layout(canvas_du: Vector2) -> void:
	_canvas_du = canvas_du
	size = canvas_du
	_content_w = status.content_rect().size.x
	status.position = ChaseLayout.status_pos(canvas_du, status.content_rect())
	barrel.position = ChaseLayout.barrel_pos(canvas_du, status.content_rect(), barrel.size)
	chip.position = ChaseLayout.chip_rect(canvas_du).position
	_sync_chip()
	hook_prompt.position = WreckHookPrompt.rect(canvas_du).position
	hook_prompt.size = WreckHookPrompt.rect(canvas_du).size


## COMPACT shows the Core shield as the top-row chip (the strip has no room); REGULAR keeps it in the cluster.
func _sync_chip() -> void:
	chip.visible = status.visible and status.strip() and status.shield_shown
	chip.set_shield(status.shield_left_s, status.shield_ring01)


func set_profile(p: UiScale.Profile) -> void:
	profile = p
	status.profile = p
	barrel.profile = p
	status.queue_redraw()
	barrel.queue_redraw()
	if _canvas_du != Vector2.ZERO:
		layout(_canvas_du)


func hide_all() -> void:
	status.visible = false
	barrel.visible = false
	chip.visible = false
	hook_prompt.visible = false


## UX-52: the input class, glyph set and bindings the host reads from the input lane (DOCK label in the wreck prompt).
func set_input_context(kind: int, glyph_set: StringName, store: BindingStore) -> void:
	_input_kind = kind
	_glyph_set = glyph_set
	_bindings = store


## `id` = the possessed entity (0 or dead = none); `ground` = ContentDB.ground_unit(v.def_id(id)) looked up by the host
## (null for a ship or structure); `shield_until_s` = match_rules core_shield_until_s.
func feed(v: SimView, id: int, ground: GroundUnitDef, shield_until_s: float) -> void:
	if id <= 0 or not v.alive(id):
		hide_all()
		return
	status.visible = true
	status.set_data(LandingHudData.from_view(v, id, 0.0, 0.0))   # agl / pad radius feed only the landing guide
	status.set_shield(v.team_state(v.team(id)).flags, shield_until_s, v.match_clock_s())
	if _canvas_du != Vector2.ZERO and not is_equal_approx(status.content_rect().size.x, _content_w):
		layout(_canvas_du)      # the shield badge widened the cluster: keep it centred
	_sync_chip()
	var b: BarrelReadoutData = BarrelReadoutData.from_view(v, id, ground)
	barrel.visible = b.shown
	barrel.set_data(b)
	_feed_hook(v, id)


## UX-52: the "DOCK: hook wreck" prompt while the possessed ship has a free tow slot and a free wreck in reach.
func _feed_hook(v: SimView, id: int) -> void:
	var sd: ShipDef = ContentDB.ship(v.def_id(id)) if v.def_kind(id) == WreckHookPrompt.KIND_SHIP else null
	var reach: float = ContentDB.economy.salvage_hook_m if ContentDB.economy != null else 0.0
	var show_it: bool = sd != null and WreckHookPrompt.from_view(v, id, sd.tow_slots, reach)
	hook_prompt.visible = show_it
	if show_it:
		hook_prompt.set_message(WreckHookPrompt.text(WreckHookPrompt.binding_label(_input_kind, _glyph_set, _bindings)))
