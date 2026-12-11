class_name DevFlightHud extends Node
## UX-66: hosts `FlightInstruments` beside the ChaseHud under the HudRoot (06 s6.1) and feeds it `FlightHudData.from_state`
## from the possessed render pose every frame. Shown only while the local slot possesses a live ship; hidden for nothing
## and for ground units.

const SCENE: String = "res://scenes/ui/flight_instruments.tscn"

var instruments: FlightInstruments = null
var controller: MatchController = null
var home_dir: Vector3 = Vector3.ZERO


func attach(root: HudRoot, mc: MatchController) -> void:
	controller = mc
	instruments = (load(SCENE) as PackedScene).instantiate() as FlightInstruments
	root.add_child(instruments)
	instruments.profile = root.profile
	var _a: int = root.profile_changed.connect(_on_profile)
	instruments.visible = false


func _on_profile(p: UiScale.Profile) -> void:
	instruments.profile = p
	instruments.queue_redraw()


func _process(_delta: float) -> void:
	refresh()


func refresh() -> void:
	if instruments == null or controller == null or not controller.is_running():
		return
	var id: int = controller.possessed_id
	var v: SimView = controller.view()
	var show: bool = id != 0 and v.alive(id) and DefRanges.kind_of(v.def_id(id)) == DefRanges.K_SHIP and controller.render.has_pose
	instruments.visible = show
	if not show:
		return
	var xf: Transform3D = controller.render_pose(controller.alpha())
	var ground_r: float = Sphere.PLANET_RADIUS + controller.terrain().height_at(xf.origin.normalized())
	instruments.set_data(FlightHudData.from_state(xf.origin, v.vel(id), xf.basis, ground_r, home_dir))
