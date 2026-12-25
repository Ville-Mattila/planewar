# ui/settings - MODULE.md

Contract for the UX-28 Settings screen in `godot/src/ui/settings/**` (06 s8 Settings tabs, A11Y-06/12, R0 C2-36; A-143 split of
`ui/MODULE.md`). A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR;
`tools/gen_module_api.py --check` must pass; <= 300 lines. The app-side `SettingsModel` extends `SettingsStore`: see `app/settings/MODULE.md`.

| Field | Value |
|---|---|
| Responsibility | The setting table (`content/ui/settings.json`), validated values with persistence (`SettingsStore`), the plain preference snapshot other lanes read (`SettingsPrefs`), the touch layout maths and editor, and the tabbed Settings screen. Pure parts are unit-tested; the screen only builds Controls. |
| Lane owner tier | Sonnet |
| May depend on | as `ui/MODULE.md`; `Saves` (core) |
| Must never touch | sim internals, `input/`, `camera/`, `net/` sources, `app/` (the host injects the store) |
| Autoloads used | `ContentDB` only in tests |
| Status | UX-28 implemented |

## Public API

```gdscript
class_name SettingsDefs extends RefCounted
const PATH: String = "res://content/ui/settings.json"
const KIND_BOOL: StringName = &"bool"
const KIND_CHOICE: StringName = &"choice"
const KIND_RANGE: StringName = &"range"
const KIND_LAYOUT: StringName = &"layout"
const KIND_ACTION: StringName = &"action"
static func num(v: Variant, fallback: float = 0.0) -> float
static func flag(v: Variant) -> bool
static func list(v: Variant) -> Array
static func dict(v: Variant) -> Dictionary
static func param_str(key: String) -> String
static func param_int(key: String) -> int
static func tabs() -> Array[StringName]
static func all_keys() -> Array[StringName]
static func keys_of(tab: StringName) -> Array[StringName]
static func has(key: StringName) -> bool
static func entry(key: StringName) -> Dictionary
static func kind(key: StringName) -> StringName
static func settable(key: StringName) -> bool
static func default_of(key: StringName) -> Variant
static func options_of(key: StringName) -> PackedStringArray
static func range_of(key: StringName) -> Vector3
static func is_ranked_locked(key: StringName) -> bool
static func syncs(key: StringName) -> bool
static func blob_name(key: StringName) -> String
static func coerce(key: StringName, value: Variant) -> Variant
class_name SettingsPrefs extends RefCounted
const KEY_TIER: String = "tier"
const AUTO: String = "auto"
const ON: String = "on"
static func build(values: Dictionary, ranked: bool) -> Dictionary
class_name SettingsRows extends RefCounted
static func label_key(key: StringName) -> StringName
static func option_key(key: StringName, id: String) -> StringName
static func build(host: Control, store: SettingsStore, key: StringName) -> Control
static func range_text(v: float) -> String
class_name SettingsScreen extends ScreenBase
signal back_requested
signal remap_requested
signal sign_in_requested
signal sign_out_requested
signal delete_account_requested
var store: SettingsStore
var tab: StringName = &"gameplay"
var signed_in: bool = false
func enter(args: Dictionary) -> void
func initial_focus() -> Control
func handle_back() -> bool
func show_tab(id: StringName) -> void
func tab_button(id: StringName) -> Button
func control_of(key: StringName) -> Control
func state_text() -> String
func editor() -> TouchLayoutEditor
func refresh() -> void
class_name SettingsStore extends RefCounted
signal changed(key: StringName)
enum State { CLEAN, DIRTY, APPLIED }
const REASON_RANKED: StringName = &"ui.settings.locked_ranked"
const SECTION: String = "settings"
const META: String = "meta"
var path: String = ""
var ranked: bool = false
var state: State = State.CLEAN
var updated_at: int = 0
var blocked: Dictionary[StringName, StringName] = {}
func set_blocked(key: StringName, reason: StringName) -> void
var clock: Callable = Callable()
func now() -> int
func get_value(key: StringName) -> Variant
func get_bool(key: StringName) -> bool
func get_float(key: StringName) -> float
func get_str(key: StringName) -> String
func values() -> Dictionary
func is_locked(key: StringName) -> bool
func lock_reason(key: StringName) -> StringName
func set_value(key: StringName, value: Variant) -> bool
func reset_tab(tab: StringName) -> void
func reset_all(persist: bool = true) -> void
func snapshot() -> Dictionary
func replace(p_values: Dictionary, at: int, persist: bool = true) -> void
func save() -> Error
func load_file() -> Error
class_name TouchLayout extends RefCounted
const PATH: String = "res://content/ui/touch_layout.json"
static func param(key: String) -> float
static func ref_size() -> Vector2
static func control_ids() -> Array[StringName]
static func def_of(id: StringName) -> Dictionary
static func default_layout() -> Dictionary
static func sanitize(layout: Variant) -> Dictionary
static func is_mirrored(layout: Dictionary) -> bool
static func scale_of(layout: Dictionary, id: StringName) -> float
static func opacity_of(layout: Dictionary, id: StringName) -> float
static func offset_of(layout: Dictionary, id: StringName) -> Vector2
static func size_of(layout: Dictionary, id: StringName) -> Vector2
static func default_center(id: StringName) -> Vector2
static func center_of(layout: Dictionary, id: StringName) -> Vector2
static func rect_of(layout: Dictionary, id: StringName) -> Rect2
static func right_half_count(layout: Dictionary) -> int
static func spacing_violations(layout: Dictionary) -> Array[PackedStringArray]
static func with_scale(layout: Dictionary, id: StringName, s: float) -> Dictionary
static func with_opacity(layout: Dictionary, id: StringName, o: float) -> Dictionary
static func with_mirror(layout: Dictionary, on: bool) -> Dictionary
static func moved(layout: Dictionary, id: StringName, delta: Vector2) -> Dictionary
class_name TouchLayoutEditor extends VBoxContainer
signal layout_changed(layout: Dictionary)
var layout: Dictionary = TouchLayout.default_layout()
var selected: StringName = &""
func set_layout(p_layout: Dictionary) -> void
func select(id: StringName) -> void
func nudge_selected(dir: StringName) -> void
func preview() -> TouchLayoutPreview
func pick_button(id: StringName) -> Button
func note_text() -> String
func refresh() -> void
class_name TouchLayoutPreview extends Control
signal control_picked(id: StringName)
signal control_dragged(id: StringName, delta_du: Vector2)
var layout: Dictionary = TouchLayout.default_layout()
var selected: StringName = &""
var zoom: float = 1.0
var interactive: bool = true
func set_layout(p_layout: Dictionary, p_selected: StringName) -> void
func pick(p_pos: Vector2) -> StringName
```

## Invariants

- U24 (UX-28): every setting of 06 s8 lives in `content/ui/settings.json` (tab, kind, default, range, options, `ranked_lock`, `sync`, `blob`); `SettingsStore.set_value` validates through `SettingsDefs.coerce` (bool as is, a choice must be an option, a range clamped and snapped to its step, a layout sanitised) and writes `user://settings/settings.cfg` at once. The tabs are Gameplay, Controls, Touch layout, Camera, Graphics, Audio, Accessibility, Language, Account, About.
- U25 (UX-28): while `store.ranked` is set a `ranked_lock` setting refuses writes, is omitted from `snapshot()` and is drawn disabled with the `ui.settings.locked_ranked` reason. A key in `blocked` (NET-41: `crash_reports` under 13) is disabled the same way with the reason given to `set_blocked`. State is CLEAN until the first change, APPLIED once saved, DIRTY while a change could not be written (storage unavailable).
- U26 (UX-28): `snapshot()` is the only thing other lanes read: `tier` (0 raw .. 2 full) and `steer` (0 direct .. 2 mouse_aim) are omitted for "auto", the five tri-state assists (auto_level, auto_dock, auto_throttle, cruise, bomb_release) are omitted for "auto" else bool, `quality_tier` is the `QualityManager.apply_prefs` key, every other setting passes through under its key.
- U27 (UX-28): the touch layout is `{mirror, controls: {id: {dx, dy, scale, opacity}}}` over the 06 s4.3 defaults in `content/ui/touch_layout.json` (within 1 du of the table, test-enforced); scale 75-150 %, opacity 30-100 %, the drawn size never below 44 du (64 du for stick, FIRE, BOMB), the rect stays inside the 720 x 340 safe rect, a move that puts more than 7 centres on the right half is refused (06 s4.3 lint), the default layout keeps every pair >= 8 du apart and a closer pair is flagged, not blocked.
- U28 (UX-28): the screen is navigable by pad and keyboard alone (every row, the editor's pick, nudge and slider controls and the footer are `FOCUS_ALL`; LB / RB step the tabs; B / Esc closes the delete confirmation, then leaves); buttons >= `button_h_du`, text >= `font_du_min`; every string is a locale key (`ui.settings.*`, `ui.touch.*`).

## Data owned

`content/ui/settings.json`, `content/ui/touch_layout.json`, `scenes/ui/screens/settings.tscn`.

## Events emitted / consumed

`SettingsStore.changed(key)` on every accepted write. `SettingsScreen` emits `back_requested`, `remap_requested`, `sign_in_requested`, `sign_out_requested`, `delete_account_requested`; the host routes them (`ScreenId.SETTINGS`; `remap_requested` opens `RemapScreen`).

## Test entry points

`godot/test/unit/ui/settings/test_touch_layout.gd` (U27), `test_settings_store.gd` (U24-U26), `test_settings_screen.gd` (U25, U28, editor drag, focus walk, retranslate). App side: `godot/test/unit/app/test_settings_model.gd`.

## Open items

needs app: ScreenFlow registers `settings.tscn` under `ScreenId.SETTINGS`, passes `{store, signed_in, version}` and routes the five signals; APP-01 builds `SettingsModel`, calls `load_file()`, `bind(quality, match)` and feeds `snapshot()` to `UiScale.apply` (`text_scale`), the audio buses, `Engine.time_scale` (`game_speed`) and camera tuning.
needs input: `aim_assist_strength`, `sens_*`, `dead_zone_pad`, `hold_*`, `vibration*` and `input_class_override` are stored and snapshotted but no mapper reads them yet; the touch HUD (UX-06) reads `touch_layout` through `TouchLayout`.
needs net: `settings_put` / pull RPCs call `SettingsModel.push_requested` and `pull(blob)`.
