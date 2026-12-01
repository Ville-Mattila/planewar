class_name ChaseHud extends Control
## The Chase HUD widget host scene (scenes/ui/chase_hud.tscn; UX-51, 06 s4.3): the status cluster and the barrel
## readout, the Landing guide and the COMPACT shield chip at their anchors, fed each frame for the possessed entity. All
## hide when nothing is possessed. The guide is ship-only and never shows with the barrel readout (06 s6.4; UX-57).
## Thin: data comes from LandingHudData / BarrelReadoutData, placement from ChaseLayout.

@onready var status: StatusClusterView = $StatusCluster as StatusClusterView
@onready var barrel: BarrelReadoutView = $BarrelReadout as BarrelReadoutView
@onready var chip: ShieldChipView = $ShieldChip as ShieldChipView
@onready var guide: LandingGuideView = $LandingGuide as LandingGuideView

var profile: UiScale.Profile = UiScale.Profile.REGULAR
var _canvas_du: Vector2 = Vector2.ZERO
var _content_w: float = 0.0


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
	guide.position = ChaseLayout.guide_rect(canvas_du).position
	_sync_chip()


## COMPACT shows the Core shield as the top-row chip (the strip has no room); REGULAR keeps it in the cluster.
func _sync_chip() -> void:
	chip.visible = status.visible and status.strip() and status.shield_shown
	chip.set_shield(status.shield_left_s, status.shield_ring01)


func set_profile(p: UiScale.Profile) -> void:
	profile = p
	status.profile = p
	barrel.profile = p
	guide.profile = p
	status.queue_redraw()
	barrel.queue_redraw()
	if _canvas_du != Vector2.ZERO:
		layout(_canvas_du)


func hide_all() -> void:
	status.visible = false
	barrel.visible = false
	chip.visible = false
	guide.visible = false


## `id` = the possessed entity (0 or dead = none); `ground` = ContentDB.ground_unit(v.def_id(id)) looked up by the host
## (null for a ship or structure); `shield_until_s` = match_rules core_shield_until_s.
func feed(v: SimView, id: int, ground: GroundUnitDef, shield_until_s: float) -> void:
	if id <= 0 or not v.alive(id):
		hide_all()
		return
	status.visible = true
	var ship: bool = ground == null and v.ships().has(id)
	var data: LandingHudData = _landing_data(v, id)
	status.set_data(data)
	status.set_shield(v.team_state(v.team(id)).flags, shield_until_s, v.match_clock_s())
	if _canvas_du != Vector2.ZERO and not is_equal_approx(status.content_rect().size.x, _content_w):
		layout(_canvas_du)      # the shield badge widened the cluster: keep it centred
	_sync_chip()
	var b: BarrelReadoutData = BarrelReadoutData.from_view(v, id, ground)
	barrel.visible = b.shown
	barrel.set_data(b)
	guide.set_data(data)
	guide.visible = LandingMath.guide_in_chase(data.visible, ship, b.shown)


## Landing data with the ship's height above the terrain and the nearest friendly pad's radius from its def.
func _landing_data(v: SimView, id: int) -> LandingHudData:
	var p: Vector3 = v.pos(id)
	var agl: float = p.length() - Sphere.PLANET_RADIUS - v.terrain_height(p.normalized())
	var pad: int = v.nearest_friendly_pad(id)
	var sd: StructureDef = ContentDB.structure(v.def_id(pad)) if pad > 0 and v.alive(pad) else null
	return LandingHudData.from_view(v, id, agl, sd.pad_radius_m if sd != null else 0.0)
