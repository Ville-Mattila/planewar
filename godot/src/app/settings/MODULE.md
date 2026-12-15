# app/settings - MODULE.md

Contract for the app side of the UX-28 settings (06 s8, R0 C2-36, 04 s10.3): `SettingsModel`, the source of truth, in `godot/src/app/settings_model.gd`
(a nested contract so `app/MODULE.md` stays <= 300 lines). It extends `ui` `SettingsStore` (values, validation, persistence; see
`ui/settings/MODULE.md`). A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR; `tools/gen_module_api.py --check` must pass.

| Field | Value |
|---|---|
| Responsibility | Local file is truth; a signed-in client mirrors the `settings.client` blob (last-write-wins by `updated_at`), guests never sync; hands the snapshot to `QualityManager` and `MatchController` and switches the UI language. |
| Lane owner tier | Sonnet |
| May depend on | everything below `app` |
| Must never touch | `net` internals: it only emits `push_requested(blob)`; the host calls the `settings_put` RPC |
| Status | UX-28 implemented |

## Public API

```gdscript
# owns: godot/src/app/settings_model.gd
class_name SettingsModel extends SettingsStore
signal push_requested(blob: Dictionary)
var signed_in: bool = false
func set_signed_in(on: bool) -> void
func sync_enabled() -> bool
func to_blob() -> Dictionary
func blob_bytes() -> int
func pull(remote: Dictionary) -> bool
func bind(quality: QualityManager, match_ctl: MatchController) -> void
func apply_all() -> void
func apply_locale() -> void

# owns: godot/src/app/settings_applier.gd
class_name SettingsApplier extends RefCounted
const MIN_DB: float; const FPS_NONE: String; const SPEED_PERCENT: float; const VOLUME_BUSES: Dictionary[String, Array]
static func apply(prefs: Dictionary, win: Window, quality: QualityManager, offline_match: bool) -> void
static func apply_text_scale(prefs: Dictionary, win: Window) -> float; static func apply_audio(prefs: Dictionary) -> void
static func apply_fps(prefs: Dictionary, quality: QualityManager) -> void; static func apply_game_speed(prefs: Dictionary, offline_match: bool) -> void
static func effective_fps(user_cap: String, tier_cap: int) -> int   # min(user cap, tier cap); "none" = the tier's cap; re-applied on every tier change
static func volume_db(bus: StringName, linear: float) -> float; static func game_speed(prefs: Dictionary) -> float
```

## Invariants

- S1 (R0 C2-36): the local file `user://settings/settings.cfg` is the truth; every accepted write saves it first, then emits `changed` and, when signed in, `push_requested(to_blob())`. A guest (`signed_in` false) never emits a push and `pull` returns false without touching the values.
- S2: `pull(remote)` is last-write-wins by `updated_at`: a strictly newer remote replaces the synced values (validated through `SettingsDefs.coerce`; bad values fall back to defaults) and the stamp, saves, and does not echo a push; an equal or older remote changes nothing and, when the local copy is newer, answers with `push_requested`.
- S3: the blob is `{updated_at, input_class_override, assist_tier_override, video_tier, locale, reduced_motion, colour_blind_mode}` plus one sub-dictionary per tab for the other synced settings (04 s10.3), at most `max_blob_bytes` (8192, test-enforced); device-local settings (`sync` false: touch layout, fullscreen) never leave the device.
- S5: over `max_blob_bytes` `to_blob()` returns an empty Dictionary and nothing is pushed (local file kept); `pull` ignores a remote whose JSON exceeds the cap (local kept, returns false). A remote with `updated_at` equal to the local stamp is a tie: local wins, nothing changes and nothing is pushed.
- S4: `bind(quality, match)` applies `snapshot()` to `QualityManager.apply_prefs` and `MatchController.apply_settings` at once; afterwards `MatchController.apply_settings` runs on every change but `QualityManager.apply_prefs` only when `quality_tier` changed (it clears the session downshift cap, TA-31; APP-01); a `locale` change also calls `LocaleSelect` (saved override and active locale).

## Test entry points

`godot/test/unit/app/test_settings_model.gd` (S1-S4), `test_settings_applier.gd` (APP-01).
