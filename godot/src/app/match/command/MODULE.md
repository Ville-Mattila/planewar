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
const TOAST_S: float = 4.0
const REFRESH_S: float = 0.25
const BOTTOM_DU: float = 12.0
const HINT_DU: float = 56.0
const TOAST_Y_DU: float = 72.0
const PERCENT: float = 100.0
var resources: Label = null
var info: Label = null
var hint: Label = null
var toast_label: Label = null
var panel: PanelContainer = null
var possess_button: Button = null
var orders_button: Button = null
var clear_button: Button = null
var toasts: int = 0
func say(text: String) -> void
func set_hint(text: String) -> void
func set_resources(v: SimView, team: int, player: int) -> void
func set_selection(text: String, can_possess: bool) -> void
func refresh(cmd: MatchCommandHost) -> void
func hint_text(cmd: MatchCommandHost) -> String
func set_command_shown(on: bool) -> void

class_name CommandBuild extends Node
const DRAWER_SCENE: String = "res://scenes/ui/production_drawer.tscn"
const REFRESH_S: float = 0.25
const ARM_SLACK_M: float = 1.0
const ONLINE_WAIT_S: float = 3.0
const MARGIN_DU: float = 8.0
var controller: MatchController = null
var picker: CommandPicker = null
var rig: CameraRig = null
var say: Callable = Callable()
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
func reason_line() -> String
func focus_point() -> Vector3

class_name CommandCombatHud extends Node
const THREAT_SCENE: String = "res://scenes/ui/threat_overlay.tscn"
const SIGHT_SCENE: String = "res://scenes/ui/bomb_sight_view.tscn"
const SERVICE_SCENE: String = "res://scenes/ui/service_panel.tscn"
const THREAT_S: float = 0.1
const SLOW_S: float = 0.25
const SIGHT_S: float = 1.0 / 15.0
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
func bind(p_controller: MatchController, p_picker: CommandPicker, p_content: ContentSet, root: HudRoot, p_names: Dictionary) -> void
func ship() -> int

class_name CommandContext extends RefCounted
const PLAYER_SLOTS: int = 8
static func from_view(v: SimView, player: int) -> DrawerContext
static func mission_of(c: Object) -> Object
static func allowed_defs_of(c: Object) -> PackedStringArray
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
func bind(p_host: MatchHost) -> void
func say(text: String) -> void
func commanding() -> bool
func on_intent(kind: StringName, payload: Dictionary) -> void
func close_top() -> bool
func overlay_open() -> bool

class_name CommandOrders extends RefCounted
const PADS: PackedStringArray = ["pad", "hangar", "core", "outpost"]
const RELAY: StringName = &"relay_station"
const ICE: StringName = &"ice_extractor"
const TOWER: StringName = &"tower"
var controller: MatchController = null
var picker: CommandPicker = null
var rules: OrderClassRules = null
var say: Callable = Callable()
var rally: Dictionary[int, Vector3] = {}
var sent: int = 0
func class_key(id: int) -> StringName
static func def_name(def: int) -> StringName
func classify(id: int, ground: Vector3) -> OrderResolver.Target
func context(ids: PackedInt32Array, pos: Vector2, queue: bool) -> bool
func hold(ids: PackedInt32Array) -> bool
func return_home(ids: PackedInt32Array) -> bool
static func refusal(code: CommandResult.Code) -> String

class_name CommandOverlay extends Control
const LIFT_M: float = 2.0
const RING_SEGMENTS: int = 64
const LINE_SEGMENTS: int = 16
const MARK_MIN_DU: float = 12.0
const PING_S: float = 3.0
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
func ping(at: Vector3) -> void
func ping_count() -> int
func busy() -> bool

class_name CommandPicker extends RefCounted
const GROUND_STEPS: int = 4
const FAR_M: float = 1000000.0
const BACK_DOT: float = -0.05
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
- I2: every click that cannot do what was asked says why (`say`); a refused Command shows `CommandOrders.refusal`.
- I3: Esc, Android back and pad B close the topmost thing first: placement, order menu, Roster, re-embodiment chooser,
  drawer, selection; only then the match pauses.
- I4: a press dropped by a mode change or focus loss sends no end event, so the host closes its box, paint circle and order
  menu itself.
- I5: nothing is drawn and no entity is projected while nothing is selected, placed, boxed or pinged (`CommandOverlay.busy`).
- I6: the pointer is captured in FLIGHT / TURRET / GROUND for the pointer class only, and free in RTS, menus, pause, overlays
  and after focus loss (on web until the next click) (06 line 854). `CommandCursor` alone decides it, from
  the state of the frame, against the real mode; a mission's offered Skip frees the pointer too.
- I8: with a mission the drawer and its handle leave `mission_panel_w_du` free at the right edge.
- I7: offline placement preview is `Build.can_place` of the `LocalSimView`; online the client-side rules, and the server's
  CommandResult decides (the ghost waits as "pending").

## Test entry points

- `godot/test/unit/app/test_match_command.gd` (end to end through real input events, mouse + keyboard and gamepad)
- `godot/test/unit/app/test_match_command_parts.gd` (the parts on their own)

## Recipes

A new order in the menu: add the id to `CommandRadial.ITEMS` with an offset and a `ui.cmd.radial.<id>` locale key, then a
branch in `MatchCommandHost._on_radial`.
