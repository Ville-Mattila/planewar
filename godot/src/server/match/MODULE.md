# server/match - MODULE.md

Contract for `godot/src/server/match/**` (NET-22): the process-level match lifecycle of 04 s8 over one `ServerSession`, the
`MatchConfig` allocation of 04 s9.3 and the `MATCH_END` message of 04 s2.3. Lane rules, dependencies and size limits are
`server/MODULE.md`'s. A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR.

## Public API

```gdscript
class_name MatchConfig extends RefCounted           # server/match/match_config.gd: tools/schemas/match_config.schema.json
const MAP_IDS: PackedStringArray; const ADJUTANT_RANKS: PackedStringArray; const DOCTRINE_PICK_IN_LOBBY: int   # map ids; off < economy < full; 255
var match_id: String; var mode: StringName; var map_id: String; var team_count: int; var slots: PackedInt32Array
var player_slot: PackedInt32Array; var player_team: PackedInt32Array; var player_doctrine: PackedInt32Array; var player_name: PackedStringArray
var player_user_id: PackedStringArray               # UUID, unique per player
var caps_profile: StringName; var core_exposure_s: float; var hard_end_s: float   # -1 = null (never fires)
var join_window_s: float; var load_timeout_s: float; var countdown_s: float; var reconnect_grace_s: float; var doctrine_pick_s: float
var doctrine_blind: bool; var adjutant_policy: StringName; var ranked: bool; var debug_commands: bool
var fill_after_s: float; var vs_bot: bool; var rating_weight: float; var bot_tier: StringName
var spectator_delay_ticks: int; var spectators_max: int; var allow_all_chat: bool; var moving_sun: bool; var replay: bool
var errors: PackedStringArray
func ok() -> bool
static func from_dict(d: Dictionary, content: ContentSet) -> MatchConfig   # never throws; `errors` names every problem
static func for_mode(mode_id: StringName, map: String, player_count: int, content: ContentSet) -> MatchConfig   # defaults from defs
func add_player(slot: int, team: int, doctrine: int = DOCTRINE_PICK_IN_LOBBY, display_name: String = "", user_id: String = "") -> void
func set_adjutant(slot: int, preference: String) -> void   # after add_player
var player_adjutant: PackedStringArray              # preference: off | economy | full (O-6)
func team_of(slot: int) -> int                       # the player's, else equal consecutive blocks of the sorted slots
func validate(content: ContentSet) -> PackedStringArray
static func map_allowed(map: String, debug_build: bool) -> bool   # a MAP_IDS id; tiny_test only in debug builds
static func is_tier(id: StringName, content: ContentSet) -> bool   # easy..brutal with a bot_profiles.json row
static func mode_def(id: StringName, content: ContentSet) -> ModeDef
func match_rules(content: ContentSet) -> MatchRules
func new_world(content: ContentSet, seed_value: int) -> SimWorld   # load_map with match_rules; null on failure

class_name LobbyPhase extends RefCounted             # server/match/lobby_phase.gd (NET-46): the doctrine pick
const MISSION: StringName; const NO_PICK: int        # &"mission", -1
var rng: RandomNumberGenerator; var revealed: bool
func _init(content: ContentSet, config: MatchConfig) -> void   # config doctrines other than 255 are locked
func open_slots() -> PackedInt32Array;  func team_of(slot: int) -> int   # slots without a player (bots)
static func connected(session: ServerSession, slot: int) -> bool   # the seat has a link
static func held(session: ServerSession, slot: int) -> bool        # seated, link gone, may return (A-201)
func auto_economy(slot: int) -> bool;  func locked(slot: int) -> bool
func pick(slot: int, doctrine: int, lock: bool) -> bool;  func submit(slot: int, b: PackedByteArray) -> void   # V-LOBBY
func all_locked(session: ServerSession) -> bool;  func reveal() -> void;  func doctrine_id(slot: int) -> StringName
func state(session: ServerSession, countdown_ticks: int) -> LobbyState;  func send(session: ServerSession, countdown_ticks: int) -> void

class_name MatchConfigShape extends RefCounted     # server/match/match_config_shape.gd: the schema at runtime, static
const UUID_PATTERN: String; const PLAYERS_MAX: int; const NAME_CHARS_MAX: int   # 12; 24
const INT_RANGES: Dictionary; const NUMBER_RANGES: Dictionary; const NULLABLE_RANGES: Dictionary; const PLAYER_INT_RANGES: Dictionary; const PLAYER_ENUMS: Dictionary
const BOOL_KEYS: PackedStringArray; const STRING_KEYS: PackedStringArray
static func errors_of(d: Dictionary) -> PackedStringArray   # types, integers, unknown keys / roles, ranges
static func in_range(v: Variant, range_of: Array) -> bool
static func is_uuid(s: String) -> bool

class_name MatchLifecycle extends RefCounted        # server/match/match_lifecycle.gd
var session: ServerSession; var config: MatchConfig; var lobby: LobbyPhase; var phase: int; var end_reason: int   # Protocol.SessionPhase / MatchEndReason (-1 none)
var result: MatchResult; var result_hash: PackedByteArray; var match_end: PackedByteArray   # set on ENDED / ABORTED
func _init(p_session: ServerSession, content: ContentSet) -> void   # POOLED
func allocate(p_config: MatchConfig) -> bool         # POOLED -> ALLOCATED: seats, hashes, validator settings, session.tokens
func tick() -> void                                  # session.tick(), then the phase machine
func connected_humans() -> int
func abort(reason: int = Protocol.MatchEndReason.ABANDONED) -> void   # -> ABORTED
func mark_reported() -> void                         # ENDED / ABORTED -> REPORTED

class_name MatchEndMsg extends RefCounted           # server/match/match_end_msg.gd: MATCH_END 0x8E + result_hash, static
const NO_WINNER: int; const PLAYER_FIXED_BYTES: int; const U16_MAX: int; const U32_MAX: int   # 255; 44
static func result_hash(match_id: String, r: MatchResult) -> PackedByteArray   # SHA-256, 32 bytes
static func encode(r: MatchResult, reason: int, team_count: int, hash_bytes: PackedByteArray) -> PackedByteArray

class_name StartKits extends RefCounted             # server/match/start_kits.gd
const MAPS_ROOT: String                              # "res://content/maps/"
static func place(world: SimWorld, map_id: String, slot: int) -> bool   # true also when the map has no start slot
```

## Invariants

1. M1: `tick()` replaces `ServerSession.tick()`; `ServerSession.phase` equals `phase`, so the world steps only while PLAYING
   and a HELLO after ENDED / ABORTED is refused MATCH_ENDED.
2. M2: ALLOCATED -> LOBBY on the first tick. The window opens when every human of the config is connected or
   `join_window_s` has passed, and lasts `doctrine_pick_s` (R0 C2-16). No human connecting within `join_window_s` aborts.
3. M3: LOBBY -> LOADING: in slot order each slot gets `SimWorld.add_player` and its start kit; a slot whose human
   was never seated, or quit, or has none (open) loses its seat and becomes a bot via `add_bot(slot, bot_tier)` (L2, A-201).
4. M4: LOADING -> COUNTDOWN when every connected human sent LOADED or after `load_timeout_s`; COUNTDOWN lasts
   `countdown_s`; world tick 0 is its end.
5. M5: ENDED on the sim's MATCH_END (reason = `MatchJudge.end_reason`); ABORTED (ABANDONED, winner none) when the config
   has a human and none has been connected for `reconnect_grace_s`; a returning peer resets the window.
6. M6: MATCH_STATE goes out on each phase or loaded-mask change before PLAYING (the PLAYING one is ServerFeed's); at the end
   MATCH_STATE(ENDED) then MATCH_END, once, on channel 0.
7. M7: `result_hash` = SHA-256(match_id str8, tick u32, winner u8 (255 none), per player in slot order slot u8,
   score_pilot u32, score_commander u32), little-endian. MATCH_END layout: `match_end_msg.gd`; medals are cut to fit 640 B.
8. M8: every timer and limit is the config's (`load_timeout_s` also sets the links' LOADED timeout); `for_mode` takes them
   from modes.json / match_rules.json. `validator().adjutant_policy` / `ranked` / `debug_commands` are the config's.
   `reconnect_grace_s` also sets `session.reconnect.grace_ticks` and the Adjutant caretaker's `prm.grace_ticks` (NET-20).
9. M9: a config with a `match_id` sets `session.tokens` from `JoinKeys.from_env()`, that id
   and the content hash (NET-27); without one the session keeps `tokens` null, which `ServerMain.start` refuses (S10).

10. M10: `from_dict` and `validate` refuse what the schema refuses (`MatchConfigShape`; one case table,
    `test/net/server/fixtures/match_config_cases.json`, runs against both), plus: `debug_commands` with `ranked` or a
    `match_id`, `tiny_test` outside debug builds, and a `pvp_*` mode with more than two teams (no spectator delay is ruled for it, R0 A-209 (3)). Only role `player` is seated.
11. M11: every player entry has a UUID `user_id` that no other has (case-insensitive; NET-28). The schema holds the
    presence and the format, the parser and `validate` also the uniqueness.

LOBBY phase (NET-46; `test/net/server/test_lobby.gd`):

11. L1: the window opens per M2 and closes after `doctrine_pick_s` (match_rules.json unless the allocation sends it) or as
    soon as every connected human has locked and no seated human in grace is without a lock (R0 B.41 A-201). A lock is final; a bad, late or repeated pick is ignored without a strike.
12. L2: at the close every slot without a locked doctrine, bots included, gets a random core one (not in `mission` modes);
    a provisional pick is not a pick. One LOBBY_STATE(REVEALED) precedes MATCH_STATE(LOADING); it declares every bot
    (BOT flag, no AUTO_ECONOMY), including a configured human who was never seated or quit. A seated human without a link
    keeps the seat: added as human, then `remove_player` (grace from the match start), so the caretaker starts for it.
13. L3: while `doctrine_blind` (every mode but coop by default) no LOBBY_STATE, WELCOME or log line carries a doctrine
    before the reveal. LOBBY_STATE goes to each listening peer on change (the countdown alone is no change); before the
    window opens its countdown is `LobbyState.NOT_STARTED`. A WELCOME in the lobby lists player-less slots as OPEN.
14. L4: `players[].adjutant` "economy" (policy not off, not ranked) sets the "Auto economy" flag and
    `validator().set_auto_economy`, and is applied at tick 0 as that player's SET_ADJUTANT(economy); a bot has neither.
15. L5: LOADED in LOBBY is accepted, so map loading overlaps the window.

## Test entry points

`godot/test/net/server/test_match_lifecycle.gd` (scripted lifecycle, abort, abandon, settings, start kits),
`test_lobby.gd`, `test_match_config.gd`, `test_match_end_msg.gd`; `tools/tests/test_match_config_schema.py`.

## Open items

- needs NET-30: allocation intake (`ServerMain.start_match`), heartbeat, result
  POST (`server-ops/fleet-manager`, fields in `test/net/server/fixtures/fleet_payloads.json`), replay upload; the replay's owner calls `ReplayWriter.finish(result_hash, result.tick)`.
- WELCOME `config` (04 s2.3, the serialized `MatchConfig`) is still sent empty (the client accepts that).
