# app/match/command - MODULE.md

Contract for APP-05: commanding inside the running match. A nested contract so `app/MODULE.md` stays <= 300 lines. A change
to "Public API" or "Invariants" is a contract change: contract tests first, same PR; `tools/gen_module_api.py --check`.

| Field | Value |
|---|---|
| Responsibility | Mount the finished `ui/rts` and `ui/hud` parts in every match (offline, online) and turn input intents into Commands. |
| Lane owner tier | Sonnet (Opus review) |
| May depend on | everything below `app` (`tools/deps.json`) |
| Must never touch | sim state (reads `SimView`; writes only `MatchController.submit` / `possess`) |
| Status | APP-05 implemented |

## How a mission or another host uses it

`MatchHost.command` is a `MatchCommandHost` in every match. `command.selection` (`SelectionSet`), `command.build`
(`CommandBuild`: `is_placing`, `placement`, `drawer`) and `command.orders.sent` tell what the player has done; `command.say`
puts a line on screen. `MatchFlow` wires `close_top` (Esc / Android back), `overlay_open` (pad B) and `pause_requested`.

## Public API

```gdscript
class_name CommandBar extends Control
signal possess_pressed
signal orders_pressed
signal clear_pressed
const TOAST_S: float = 4.0;  const REFRESH_S: float = 0.25;  const BOTTOM_DU: float = 12.0;  const HINT_DU: float = 56.0
const TOAST_Y_DU: float = 72.0;  const FLIGHT_HINT_DU: float = 120.0;  const PERCENT: float = 100.0
var resources: Label = null
var info: Label = null
var hint: Label = null
var toast_label: Label = null
var panel: PanelContainer = null
var possess_button: Button = null
var orders_button: Button = null
var clear_button: Button = null
var toasts: int = 0
var refusal_label: Label = null
var refusals: int = 0
func say(text: String) -> void
func refuse(text: String) -> void
func set_hint(text: String) -> void
func set_resources(v: SimView, team: int, player: int) -> void
func set_selection(text: String, can_possess: bool) -> void
func refresh(cmd: MatchCommandHost) -> void
func hint_text(cmd: MatchCommandHost) -> String
func set_command_shown(on: bool) -> void;  func set_economy_shown(on: bool) -> void   # A-204: off while watching

class_name CommandBuild extends Node
const DRAWER_SCENE: String = "res://scenes/ui/production_drawer.tscn";  const REFRESH_S: float = 0.25
const ARM_SLACK_M: float = 1.0;  const MARGIN_DU: float = 8.0
var controller: MatchController = null
var picker: CommandPicker = null
var rig: CameraRig = null
var say: Callable = Callable()
var outcomes: CommandOutcomes = null
var drawer: ProductionDrawer = null
var handle: Button = null
var placement: PlacementController = PlacementController.new()
var open: bool = false
var allowed: bool = true
var allowed_defs: PackedStringArray = []
var cursor: Vector2 = Vector2.INF
func bind(p_controller: MatchController, p_picker: CommandPicker, p_rig: CameraRig, root: HudRoot) -> void
func is_placing() -> bool
func has_focus() -> bool
func release_focus() -> void
func toggle() -> void
func on_drawer(payload: Dictionary) -> void
func back() -> bool
func arm(def_id: StringName) -> void
func move_to(pos: Vector2) -> void
func rotate_by(steps: int) -> void
func confirm(pos: Vector2, keep: bool) -> void
func cancel() -> void
func ghost_text() -> String
func reason_line() -> String
func focus_point() -> Vector3

class_name CommandCombatHud extends Node
const THREAT_SCENE: String = "res://scenes/ui/threat_overlay.tscn"
const SIGHT_SCENE: String = "res://scenes/ui/bomb_sight_view.tscn"
const SERVICE_SCENE: String = "res://scenes/ui/service_panel.tscn";  const THREAT_S: float = 0.1
const SLOW_S: float = 0.25;  const SIGHT_S: float = 1.0 / 15.0;  const SERVICE_POS_X: float = 16.0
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
func bind(p_controller: MatchController, p_picker: CommandPicker, p_content: ContentSet, root: HudRoot, p_names: Dictionary) -> void
func ship() -> int

class_name CommandContext extends RefCounted
const PLAYER_SLOTS: int = 8
static func from_view(v: SimView, player: int) -> DrawerContext
static func mission_of(c: Object) -> Object
static func allowed_defs_of(c: Object) -> PackedStringArray
static func words(c: MatchController, key: String) -> String
static func spectating(c: Object) -> bool
static func skip_offered(c: Object) -> bool
static func side_reserve_du(c: Object) -> float

class_name CommandCursor extends Node
var controller: MatchController = null
var want: bool = false
var needs_click: bool = false
var allowed: bool = true
var set_mode_hook: Callable = Callable()
var get_mode_hook: Callable = Callable()
func refresh() -> void

class_name MatchCommandHost extends Node
signal pause_requested
const HUD_S: float = 0.25
var host: MatchHost = null
var controller: MatchController = null
var content: ContentSet = null
var selecting: CommandSelection = CommandSelection.new()
var selection: SelectionSet = selecting.selected
var picker: CommandPicker = CommandPicker.new()
var orders: CommandOrders = null
var overlay: CommandOverlay = null
var radial: CommandRadial = null
var build: CommandBuild = null
var bar: CommandBar = null
var cursor: CommandCursor = null
var combat: CommandCombatHud = null
var follow: bool = false
var spectating_hook: Callable = Callable()
func spectating() -> bool
var outcomes: CommandOutcomes = CommandOutcomes.new()
var focus: CommandFocus = CommandFocus.new()
func bind(p_host: MatchHost) -> void
func say(text: String) -> void
func refuse(text: String) -> void
func commanding() -> bool
func on_intent(kind: StringName, payload: Dictionary) -> void
func close_top() -> bool
func overlay_open() -> bool

class_name CommandOutcomes extends RefCounted
var controller: MatchController = null
var refuse: Callable = Callable()
func bind(p_controller: MatchController) -> void
func submit(cmd: Command, accepted: Callable = Callable(), failed: Callable = Callable()) -> bool

class_name CommandFocus extends RefCounted
enum Holder { PAUSE, FLIGHT, OVERLAY, PLACEMENT, MENU, DRAWER, RTS, SPECTATE }
const WATCHING: Array[StringName]
var cmd: MatchCommandHost = null
func holder() -> Holder
func overlay_open() -> bool
func close_top() -> bool
func deselect() -> void
func sync_menu() -> void

class_name CommandMarkers extends RefCounted
const SLICE: int = 64;  const LINE_CAP: int = 8;  const LINE_REFRESH_S: float = 0.2;  const LINE_SEGMENTS: int = 16
const LINE_W: float = 1.5;  const LIFT_M: float = 2.0;  const RING_POINTS: int = 32;  const RING_INNER: float = 0.86
const MARK_MIN_DU: float = 12.0;  const BAR_GAP_DU: float = 3.0;  const SAME_PLACE_M: float = 20.0
var rings: MultiMesh = null
var bars: MultiMesh = null
func update(picker: CommandPicker, ids: PackedInt32Array, orders: CommandOrders, delta: float) -> void
func draw(on: CanvasItem, picker: CommandPicker) -> void
func marked() -> int
func line_count() -> int

class_name CommandOrders extends RefCounted
const PADS: PackedStringArray = ["pad", "hangar", "core", "outpost"];  const RELAY: StringName = &"relay_station"
const ICE: StringName = &"ice_extractor";  const TOWER: StringName = &"tower"
var controller: MatchController = null
var picker: CommandPicker = null
var rules: OrderClassRules = null
var say: Callable = Callable()
var rally: Dictionary[int, Vector3] = {}
var sent: int = 0
var outcomes: CommandOutcomes = null
func class_key(id: int) -> StringName
static func def_name(def: int) -> StringName
func classify(id: int, ground: Vector3) -> OrderResolver.Target
func context(ids: PackedInt32Array, pos: Vector2, queue: bool) -> bool
func hold(ids: PackedInt32Array) -> bool
func return_home(ids: PackedInt32Array) -> bool
static func refusal(code: CommandResult.Code) -> String

class_name CommandOverlay extends Control
const LIFT_M: float = 2.0;  const RING_SEGMENTS: int = 64;  const MARK_MIN_DU: float = 12.0;  const PING_S: float = 3.0
const RETICLE_DU: float = 10.0
var picker: CommandPicker = null
var selection: SelectionSet = null
var build: CommandBuild = null
var orders: CommandOrders = null
var box: Rect2 = Rect2()
var box_on: bool = false
var paint_center: Vector2 = Vector2.ZERO
var paint_radius: float = 0.0
var reticle: bool = false
var marks: bool = true
var markers: CommandMarkers = CommandMarkers.new()
func ping(at: Vector3) -> void
func ping_count() -> int
func busy() -> bool

class_name CommandPicker extends RefCounted
const GROUND_STEPS: int = 4;  const FAR_M: float = 1000000.0;  const BACK_DOT: float = -0.05
const RANGE_FACTOR: float = 4.0
var controller: MatchController = null
var camera: Camera3D = null
func bind(p_controller: MatchController, p_camera: Camera3D) -> void
func team() -> int
func candidates() -> PackedInt32Array
func anchor(id: int) -> Vector3
func on_screen(p: Vector3) -> bool
func screen_of(p: Vector3) -> Vector2
func screen_radius(p: Vector3, radius_m: float) -> float
func device() -> PickMath.PickDevice
func pick(pos: Vector2) -> int
func is_structure(id: int) -> bool
func own_inside(inside: Callable) -> PackedInt32Array
func ground_at(pos: Vector2) -> Vector3
func on_terrain(p: Vector3, lift: float) -> Vector3

class_name CommandRadial extends Control
signal chosen(item: StringName)
const ITEMS: Array[StringName] = [&"move", &"hold", &"return", &"follow"]
const OFFSETS: Array[Vector2] = [Vector2(0.0, -64.0), Vector2(96.0, 0.0), Vector2(0.0, 64.0), Vector2(-96.0, 0.0)]
const ITEM_SIZE: Vector2 = Vector2(88.0, 40.0)
var is_open: bool = false
var at: Vector2 = Vector2.ZERO
var ground: Vector3 = Vector3.ZERO
var pad: bool = false
func open(pos: Vector2) -> void
func close() -> void
func button_of(item: StringName) -> Button
func item_at(pos: Vector2, stick: Vector2 = Vector2.ZERO) -> StringName
func choose(item: StringName) -> void

class_name CommandSelection extends RefCounted
var selected: SelectionSet = SelectionSet.new()
var groups: ControlGroups = ControlGroups.new()
var picker: CommandPicker = null
var overlay: CommandOverlay = null
var rig: CameraRig = null
var say: Callable = Callable()
func click(pos: Vector2, add: bool) -> void
func box(rect: Rect2, add: bool, on: bool) -> void
func paint(center: Vector2, radius: float, on: bool) -> void
func same(pos: Vector2, view_rect: Rect2) -> void
func assign(slot: int) -> void
func recall(slot: int, jump: bool) -> void
func centroid() -> Vector3
func entity_name(id: int) -> String
```

## Invariants

- I1: intents act only while the router is in `RTS`; placement stays in `RTS` (never `Mode.PLACEMENT`) and sets
  `rts_actions.placement_armed`, `drawer_focused` and `has_selection` every frame.
- I2: every click that cannot do what was asked says why. Every command goes through `CommandOutcomes` and has one outcome,
  shown once: accepted (only then "ordered", "Building", "Rally point set"), refused with its reason on its own line (the
  same reason again is counted), or no answer. A refused possession is told by the camera's toast alone.
- I3: one holder of the input (`CommandFocus`): only it gets Esc, Android back, pad B and the stick. Back closes the
  topmost thing: Roster or chooser, placement, order menu, drawer, selection; only then the match pauses. In flight nothing
  of the command view is live or drawn, so the first Back pauses. An open order menu closes alone, keeps the ground point
  it was opened on, and its stick neither pans the camera nor ends Follow.
- I9: while `spectating()` (`MatchController.spectating`, UX-42) selection may stay, but no order, build, produce,
  possess or group intent acts and none is offered; its keys belong to the spectator overlay.
- I4: a press dropped by a mode change or focus loss sends no end event, so the host closes its box, paint circle and order
  menu itself.
- I5: nothing is drawn and no entity is projected while nothing is selected, placed, boxed or pinged (`CommandOverlay.busy`);
  a selection of any size places `CommandMarkers.SLICE` markers a frame and draws `LINE_CAP` order lines at most.
- I6: the pointer is captured in FLIGHT / TURRET / GROUND for the pointer class only, and free in RTS, menus, pause, overlays
  and after focus loss (until the next click; the hint line says so) (06 line 854). `CommandCursor` alone decides it, from
  the state of the frame, against the real mode; a button a mission offers (Skip, "Fly the new ship") frees it too.
- I8: with a mission the drawer and its handle leave `mission_panel_w_du` free at the right edge.
- I7: offline placement preview is `Build.can_place` of the `LocalSimView`; online the client-side rules, the ghost offers to
  send (not to build), waits as "pending" and the server decides. Online Ore Fields come from the map's `features.json`.

## Test entry points

- `godot/test/unit/app/test_match_command.gd` (end to end through real input events, mouse + keyboard and gamepad)
- `godot/test/unit/app/test_match_command_parts.gd` (the parts on their own), `test_match_command_rules.gd` (I1-I6)
- `godot/test/unit/app/test_match_command_online.gd`, `test_command_ledger.gd` (I2, I7)

## Recipes

A new order in the menu: add the id to `CommandRadial.ITEMS` with an offset and a `ui.cmd.radial.<id>` locale key, then a
branch in `MatchCommandHost._on_radial`.
