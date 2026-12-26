class_name CommandCombatHud extends Node
## APP-05: the finished HUD parts that had no home: the threat ring with tower hints, pending order, piloted-by badges,
## canister beacons and the hand-over toast (`ThreatOverlayView`), the bomb sight and the service panel. All read the
## SimView for the possessed ship; nothing shows while nothing is possessed.

const THREAT_SCENE: String = "res://scenes/ui/threat_overlay.tscn"
const SIGHT_SCENE: String = "res://scenes/ui/bomb_sight_view.tscn"
const SERVICE_SCENE: String = "res://scenes/ui/service_panel.tscn"
const THREAT_S: float = 0.1            ## 10 Hz (ui/hud contract)
const SLOW_S: float = 0.25             ## hints and badges 4 Hz
const SIGHT_S: float = 1.0 / 15.0      ## BombPredictor.HZ
const SERVICE_POS_X: float = 16.0
const SERVICE_DU: Vector2 = Vector2(240.0, 140.0)

var controller: MatchController = null
var picker: CommandPicker = null
var content: ContentSet = null
var names: Dictionary = {}
var threat: ThreatOverlayView = null
var sight: BombSightView = null
var service: ServicePanelView = null
var toast: HandoverToast = HandoverToast.new()
var beacons: BeaconTracker = BeaconTracker.new()
var predictor: BombPredictor = null

var _root: Control = null
var _threat_s: float = THREAT_S
var _slow_s: float = SLOW_S
var _sight_s: float = SIGHT_S


func bind(p_controller: MatchController, p_picker: CommandPicker, p_content: ContentSet, root: HudRoot, p_names: Dictionary) -> void:
	controller = p_controller
	picker = p_picker
	content = p_content
	names = p_names
	_root = root
	predictor = BombPredictor.new(content)
	threat = (load(THREAT_SCENE) as PackedScene).instantiate() as ThreatOverlayView
	threat.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(threat)
	sight = (load(SIGHT_SCENE) as PackedScene).instantiate() as BombSightView
	sight.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(sight)
	service = (load(SERVICE_SCENE) as PackedScene).instantiate() as ServicePanelView
	root.add_child(service)
	service.visible = false
	threat.profile = root.profile
	service.profile = root.profile
	ScreenKit.on(root.profile_changed, _on_profile)
	ScreenKit.on(controller.ticked, _on_ticked)


func _on_profile(p: UiScale.Profile) -> void:
	threat.profile = p
	service.profile = p
	threat.queue_redraw()


## The possessed, living ship, or 0.
func ship() -> int:
	var id: int = controller.possessed_id
	var v: SimView = controller.view()
	if id == 0 or not v.alive(id) or DefRanges.kind_of(v.def_id(id)) != DefRanges.K_SHIP:
		return 0
	return id


func _on_ticked(_tick: int) -> void:
	for e: SimEvent in controller.events():
		beacons.on_event(e, picker.team())
		if toast.on_event(e, controller.view(), controller.local_slot(), names):
			threat.set_toast(toast)


func _process(delta: float) -> void:
	if controller == null or not controller.is_running():
		return
	toast.tick(delta)
	var id: int = ship()
	threat.visible = controller.possessed_id != 0 or toast.active()
	sight.visible = id != 0
	if id == 0:
		service.visible = false
		return
	_threat_s += delta
	_slow_s += delta
	_sight_s += delta
	if _threat_s >= THREAT_S:
		_threat_s = 0.0
		threat.set_threats(ThreatData.from_view(controller.view(), id, picker.team()))
	if _slow_s >= SLOW_S:
		_slow_s = 0.0
		_refresh_slow(id)
	if _sight_s >= SIGHT_S:
		_sight_s = 0.0
		_refresh_sight(id)


func _refresh_slow(id: int) -> void:
	var v: SimView = controller.view()
	var p: Vector3 = v.pos(id)
	var agl: float = p.length() - Sphere.PLANET_RADIUS - controller.terrain().height_at(p.normalized())
	threat.set_hints(TowerHint.from_view(v, id, picker.team(), agl))
	threat.set_pending(PendingLine.from_view(v, id, names, _entity_label))
	var badges: Array[PilotBadge] = PilotedBadges.from_view(v, controller.local_slot(), picker.team(), names)
	var at: PackedVector2Array = PackedVector2Array()
	for b: PilotBadge in badges:
		var seen: bool = picker.on_screen(b.pos)
		var _a: bool = at.append(picker.screen_of(b.pos) - _root.global_position if seen else Vector2(-1.0, -1.0))
	threat.set_badges(badges, at)
	threat.set_beacons(beacons.pips(p, HudMath.heading_deg(-v.basis(id).z, p.normalized()), HudMath.param("tape_width_du"),
			HudMath.param("tape_deg_span")))
	var sd: StructureDef = null
	var pad: int = v.nearest_friendly_pad(id)
	if pad > 0 and v.alive(pad):
		sd = ContentDB.structure(v.def_id(pad))
	service.set_data(LandingHudData.from_view(v, id, agl, sd.pad_radius_m if sd != null else 0.0))
	service.position = Vector2(SERVICE_POS_X, (_root.size.y - SERVICE_DU.y) * 0.5)


func _entity_label(id: int) -> String:
	var v: SimView = controller.view()
	return tr(DrawerCatalog.name_key(CommandOrders.def_name(v.def_id(id)))) if v.alive(id) else ""


func _refresh_sight(id: int) -> void:
	var v: SimView = controller.view()
	if v.bombs(id) <= 0:
		sight.hide_ring()
		return
	var hit: Vector4 = predictor.impact(v.pos(id), v.vel(id), controller.terrain())
	var p: Vector3 = Vector3(hit.x, hit.y, hit.z)
	if not Ballistics.has_impact(hit) or not picker.on_screen(p):
		sight.hide_ring()
		return
	sight.set_ring(picker.screen_of(p) - _root.global_position, predictor.hit_at(p, picker.team(), v), hit.w)
