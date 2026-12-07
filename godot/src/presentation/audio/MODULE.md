# presentation/audio - MODULE.md

Audio runtime of `godot/src/presentation/audio/` (ART-25; 07 s8.1-s8.3). Sub-module of `presentation/` (same deps:
`core`, `content`, named sim types `SimEvent`). A change to "Public API" or "Invariants" is a contract change: contract tests first.

| Field | Value |
|---|---|
| Responsibility | Bus layout, code ducking, sfx def loader, pooled `AudioEmitter` with a voice cap and priority stealing, event -> sound routing (`SfxRouter`, incl. the `LANDING` grade touchdown choice and the 32-kind alert map). No music (ART-27), no synthesis (ART-22/23/24 own recipes and WAVs), no settings UI |
| Lane owner tier | Sonnet |
| Status | implemented (ART-25); `content/defs/sfx.json` and the WAV files arrive with ART-23/24, an absent file gives an empty catalog and silence |

## Public API

```gdscript
class_name SfxDef extends RefCounted
const PRIORITY_MIN: int = 0
const PRIORITY_MAX: int = 9
var id: StringName = &""
var files: PackedStringArray = PackedStringArray()
var bus: StringName = &"SFX_World"
var priority: int = 5
var max_instances: int = 4
var cooldown_ms: int = 0
var pitch_jitter: float = 0.0
var loop: bool = false
var caption: String = ""
static func from_dict(d: Dictionary) -> SfxDef

class_name SfxCatalog extends RefCounted
const PATH: String = "res://content/defs/sfx.json"
var defs: Dictionary[StringName, SfxDef] = {}
static func load_file(path: String = PATH) -> SfxCatalog
static func from_variant(parsed: Variant) -> SfxCatalog
func has(id: StringName) -> bool
func get_def(id: StringName) -> SfxDef
func size() -> int

class_name AudioBuses extends RefCounted
const MASTER: StringName = &"Master"
const MUSIC: StringName = &"Music"
const SFX_WORLD: StringName = &"SFX_World"
const SFX_OWN: StringName = &"SFX_Own"
const SFX_UI: StringName = &"SFX_UI"
const ALERTS: StringName = &"Alerts"
const AMBIENCE: StringName = &"Ambience"
const VOICE: StringName = &"Voice"
const NAMES: Array[StringName] = [MUSIC, SFX_WORLD, SFX_OWN, SFX_UI, ALERTS, AMBIENCE, VOICE]
const DEFAULT_DB: PackedFloat32Array = [-8.0, -4.0, -3.0, -6.0, -2.0, -14.0, -4.0]
const LIMITER_CEILING_DB: float = -1.0
const ALERT_DUCK_MUSIC_DB: float = 6.0
const ALERT_DUCK_WORLD_DB: float = 3.0
const ALERT_DUCK_S: float = 1.2
const OWN_DUCK_WORLD_DB: float = 3.0
const OWN_DUCK_HOLD_S: float = 0.25
static func default_db(bus: StringName) -> float
static func build_layout() -> AudioBusLayout
static func apply_native_limiter() -> void

class_name BusDucker extends RefCounted
const ATTACK_DB_PER_S: float = 120.0
const RELEASE_DB_PER_S: float = 24.0
func set_base_db(bus: StringName, db: float) -> void
func base_db(bus: StringName) -> float
func offset_db(bus: StringName) -> float
func volume_db(bus: StringName) -> float
func on_play(bus: StringName) -> void
func update(delta: float) -> void
func apply() -> void

class_name AudioEmitter extends Node3D
const VOICES_PC: int = 48
const VOICES_LITE: int = 32
const NEVER_STOLEN_PRIORITY: int = 9
const FALLBACK_S: float = 1.0
const POSITIONAL_BUSES: Array[StringName] = [AudioBuses.SFX_WORLD, AudioBuses.SFX_OWN]
const JITTER_SEED: int = 25
var catalog: SfxCatalog = SfxCatalog.new()
var ducker: BusDucker = BusDucker.new()
var listener_pos: Vector3 = Vector3.ZERO
var stolen_total: int = 0
var rejected_total: int = 0
static func default_voice_cap() -> int
static func pick_victim(prio: PackedInt32Array, pos: PackedVector3Array, active: PackedInt32Array, from: Vector3) -> int
func setup(p_catalog: SfxCatalog, cap: int = -1) -> void
func voice_cap() -> int
func active_count() -> int
func active_of(id: StringName) -> int
func request(id: StringName, pos: Vector3, priority: int = -1) -> int
func release(voice: int) -> void
func update(delta: float) -> void

class_name SfxRouter extends RefCounted
const HARD_GRADES: PackedInt32Array = [0, 1, 2]
const TOUCHDOWN_SOFT: StringName = &"touchdown_soft"
const TOUCHDOWN_HARD: StringName = &"touchdown_hard"
const ALERT_PRIORITY: int = 9
const ALERT_IDS: PackedStringArray
var emitter: AudioEmitter = null
var handled: int = 0
static func touchdown_id(grade: int) -> StringName
static func alert_id(kind: int) -> StringName
static func route(ev: SimEvent) -> StringName
func handle(ev: SimEvent) -> int
func drain(events: Array[SimEvent]) -> int
```

## Invariants

- V11: `AudioEmitter` creates its `AudioStreamPlayer3D` pool once in `setup` (32 web/mobile, 48 PC, 07 s8.2) and never allocates nodes in `request`; when full it steals the lowest-priority, farthest voice only if that voice ranks below the request; priority 9 (Alerts) is never stolen. Per-def `cooldown_ms` and `max_instances` gate requests.
- V12: Bus ducking is code on every platform (`BusDucker`, no bus effects); `res://default_bus_layout.tres` equals `AudioBuses.build_layout()` (07 s8.2). `LANDING` plays `touchdown_hard` for grades CRASH, BENT, HARD (`ev.extra[0]` 0..2), else `touchdown_soft`. `route` reads the `AlertKind` of `ALERT` from `ev.a` (never `extra`, which holds the optional reason byte) and the grade of `LANDING` from `ev.extra[0]`; ints are pinned to `LandingGrade.Grade` / `AlertKind.Kind` by `test_ordinals_pinned_to_sim_enums`.

## Data owned

Voice table (packed arrays) in `AudioEmitter`; reads `content/defs/sfx.json` (hash-excluded). `res://default_bus_layout.tres` sits at `godot/` root (Godot's default path) and is generated from `AudioBuses.build_layout()`.

## Performance budget

Not a hot path: `request` is O(voices) (<= 48) per event, no allocation beyond one scratch array on a steal; `update` ramps 7 buses. Follow-ups: merged non-possessed engine loops (nearest 6), ambience by camera tier.

## Test entry points

`godot/test/unit/presentation/test_audio_runtime.gd`.
