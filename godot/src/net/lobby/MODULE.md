# net/lobby - MODULE.md

Contract for `godot/src/net/lobby/**`: the LOBBY phase on the wire and on the client (NET-46; 04 s2.3, s8; R0 C2-16,
B.41 A-201). The server half is `server/match/MODULE.md`; the session calls are in `net/client/MODULE.md`. A change to
"Public API" or "Invariants" is a contract change: contract tests first, same PR (ADR-11);
`tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | DOCTRINE_PICK / LOBBY_STATE codecs, the client's lobby state, Ore Field capacities of the loaded map. |
| Lane owner tier | Sonnet |
| May depend on | as `net` |
| Must never touch | Nodes, `await`, `Thread`, `server/`, `presentation/` |
| Autoloads used | None |

## Public API

```gdscript
class_name ClientLobby extends RefCounted             # net/lobby/client_lobby.gd
var state: LobbyState; var revision: int              # latest LOBBY_STATE; +1 per applied one
func apply(b: PackedByteArray, now_ms: float, players: NetPlayers, prediction: Prediction) -> bool   # false = malformed
func flags_of(slot: int) -> int;  func doctrine_of(slot: int) -> int   # Protocol.LOBBY_SLOT_*; DOCTRINE_HIDDEN until shown
func remaining_s(now_ms: float, tick_hz: int) -> float   # local countdown; -1 before the window opens
class_name LobbyState extends RefCounted              # net/lobby/lobby_state.gd: LOBBY_STATE data + both codecs
const NOT_STARTED: int; const PICK_BYTES: int; const HEAD_BYTES: int; const ENTRY_BYTES: int; const SLOTS_MAX: int; const SLOT_FLAG_MASK: int
var revealed: bool; var countdown_ticks: int; var slot: PackedInt32Array; var flags: PackedInt32Array; var doctrine: PackedInt32Array
func add(p_slot: int, p_flags: int, p_doctrine: int) -> void;  func index_of(p_slot: int) -> int
static func encode_pick(p_doctrine: int, lock: bool) -> PackedByteArray;  static func decode_pick(b: PackedByteArray, out: PackedInt64Array) -> bool
static func encode(s: LobbyState) -> PackedByteArray;  static func decode(b: PackedByteArray, out: LobbyState) -> bool
class_name MapFields extends RefCounted               # net/lobby/map_fields.gd: static
const MAPS_ROOT: String;  static func capacities(map_id: String) -> PackedInt32Array   # per ore_field of features.json
```

## Invariants

1. NL1: decoders are total: malformed bytes change nothing.
2. NL2: at REVEALED the client's player table lists every BOT slot as a bot and `prediction` has every shown doctrine.

## For the lobby and loading screens

App and UI, not NET-46:
- After WELCOME load `welcome.map_id` while the pick runs; `pick_doctrine(i, false)` on select, `(i, true)` on confirm
  (final; 2 picks/s, burst 4; own lock = `lobby.flags_of(welcome.slot) & LOBBY_SLOT_LOCKED`).
- Per slot: `lobby.state` flags (LOCKED, AUTO_ECONOMY tag, CONNECTED, BOT), names and teams from `welcome`; timer
  `lobby.remaining_s(now_ms(), tick_hz)`; doctrines once `lobby.state.revealed` (coop: at once).
- `mark_loaded` is never sent by the session on its own (a reconnect WELCOME repeats a call already made, and one made while
  RECONNECTING is kept): call it once the map is loaded AND the view is warm (a stall of ~0.37 s after
  possession reads as a weak uplink). The server's load timeout (60 s from WELCOME, pick window included) still applies.

## Test entry points

`godot/test/net/server/test_lobby.gd`, `test_lobby_grace.gd` (on `lobby_rig.gd`), `godot/test/net/test_lobby_client.gd`,
`godot/test/net/test_prediction_doctrine.gd`.
