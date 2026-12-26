# ui/session - MODULE.md

Contract for the UX-42 screens around a match in `godot/src/ui/session/**` (06 s7.7 spectator overlay, s8 Pause Save/Load).
A nested contract so `ui/screens/MODULE.md` stays <= 300 lines. A change to "Public API" or "Invariants" is a contract
change: contract tests first, same PR; `tools/gen_module_api.py --check` must pass.

| Field | Value |
|---|---|
| Responsibility | Drawing and input of the Save / Load screen and the spectator overlay (live and replay). Models are pure; the screens only raise signals. `app` reads and writes the files and moves the camera. |
| Lane owner tier | Sonnet |
| May depend on | as `ui/MODULE.md` |
| Must never touch | sim internals, `app`, `camera/`, `net/`; files on disk |
| Status | UX-42 implemented |

## Public API

```gdscript
class_name SaveLoadModel extends RefCounted
enum Mode { SAVE, LOAD }
enum RowState { EMPTY, OK, INCOMPATIBLE, DAMAGED }     # ordinals equal app's MatchSaves.State
var mode: Mode;  var in_match: bool;  var armed: StringName
static func mode_of(text: String) -> Mode
static func selectable(p_mode: Mode, state: int) -> bool      # state: a RowState ordinal
func needs_confirm(state: int) -> bool
func press(id: StringName, state: int) -> bool                # true = goes through, false = armed or not selectable
static func reason_key(state: int) -> StringName
static func slot_number(id: StringName) -> int
static func match_seconds(row: Dictionary) -> int
class_name SaveLoadScreen extends ScreenBase           # scenes/ui/screens/save_load.tscn
signal slot_chosen(id: StringName)
signal back_requested
var model: SaveLoadModel;  var rows: Array[Dictionary];  var notice: Label
func enter(args: Dictionary) -> void                   # {mode: "save" | "load", rows: Array of {id, state, map, players, tick, tick_hz, unix}, in_match}
func set_rows(p_rows: Array[Dictionary]) -> void
func slot_name(id: StringName) -> String
func row_text(row: Dictionary) -> String
func show_notice(key: StringName) -> void
func show_saved(id: StringName) -> void
func focus_slot(id: StringName) -> void
func button_of(id: StringName) -> Button
func initial_focus() -> Control
func handle_back() -> bool
class_name SpectatorModel extends RefCounted
const K_SHIP: int;  const K_GROUND: int
static func targets(v: SimView, viewer_team: int) -> PackedInt32Array
static func stepped(list: PackedInt32Array, current: int, step: int) -> int
static func target_of(v: SimView, list: PackedInt32Array, slot: int) -> int
static func next_speed(speed: float) -> float
static func speed_text(speed: float) -> String
class_name SpectatorOverlay extends Control            # scenes/ui/spectator_overlay.tscn
signal step_requested(step: int)
signal free_requested
signal players_requested
signal player_picked(slot: int)
signal play_requested
signal seek_requested(direction: int)
signal speed_requested(direction: int)
const MARGIN: float
var replay: bool;  var status: Label;  var target: Label;  var hint: Label;  var playback: Label
var list_open: bool;  var rows: Array[RosterRow]
func set_replay(on: bool) -> void
func button_of(id: StringName) -> Button              # prev next free players back play forward speed close
func row_button(index: int) -> Button
func set_status(at_s: int, length_s: int = -1) -> void
func set_target(text: String) -> void
func set_hint(glyphs: String) -> void                  # "kbm", "pad" or "" (touch)
func set_playback(playing: bool, speed: float, ended: bool) -> void
func set_rows(p_rows: Array[RosterRow], def_names: Dictionary) -> void
func open_list() -> void
func close_list() -> bool
func handle(event: InputEvent) -> bool
```

## Invariants

- U1: only an OK slot can be chosen for loading; an older or damaged file is shown with its reason, never offered.
  `app` passes no autosave row in SAVE mode.
- U2: writing over a slot that holds anything, and loading during a match, take a second press.
- U3: the overlay shows no consumables, drawer or flight control; at most four buttons sit on the right half.
- U4: every action has a button, a key and a pad button; no text is literal.

## Test entry points

- `godot/test/unit/ui/session/test_save_load.gd`, `test_spectator.gd`
