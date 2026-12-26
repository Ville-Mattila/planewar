# net/team_detail - MODULE.md

Contract for `godot/src/net/team_detail/**`: TEAM_DETAIL (0x92) and PLAYER_STATUS (0x8D) (NET-39; 04 s2.3, s3.7, s4.6;
R0 C2-05, B.22 A-111, B.23 A-116 / A-117). `net/MODULE.md` is at its 300-line cap, so this subsystem has its own file. A
change to "Public API", "Wire layout" or "Invariants" is a contract change: contract tests first, same PR (ADR-11);
`tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | The wire form of the per-team private state: the server-side change tracker (`TeamDetailSender`), the codec, the client store (`TeamDetailState`) that `NetSimView` reads. Not here: cadence, slot staggering and the KEYFRAME hook (`server/`). |
| Lane owner tier | Opus |
| May depend on | `core`, `content`; `net` (`Protocol`, `Codec`, `Roster`, `NetDefs`, `NetSimView` constants); named `sim` types `SimView`, `OrderSpec`, `PlayerStateView`, `TeamStateView` |
| Must never touch | Nodes, `await`, `Thread`, `server/` |
| Autoloads used | None |

## Public API

```gdscript
class_name TeamDetailWire extends RefCounted          # one message as rows of exact wire bytes, per section
const FACTORIES: int; const ORDERS: int; const PADS: int; const SUPPLY: int; const FIELDS: int; const PLAYERS: int; const SECTIONS: int   # 0 1 2 3 4 5 6
var tick: int; var full: bool; var sections: Array[Array]
func clear() -> void;  func add(section: int, bytes: PackedByteArray) -> void;  func count(section: int) -> int;  func entry(section: int, k: int) -> PackedByteArray

class_name TeamDetailCodec                            # static, total
const HEAD_BYTES: int; const NO_INDEX: int; const NO_KIND: int; const ORDER_HAS_POINT: int; const ORDER_MORE_QUEUED: int; const ORDER_FIXED_BYTES: int   # 6 0xFFFF 255 1 2 8
const EARLY_NONE: int; const QUEUE_MAX: int; const PAD_QUEUE_MAX: int; const REPLENISH_MAX: int; const FIELD_MAX: int; const SLOTS: int; const PLAYER_BYTES: int; const COUNT_MAX: int   # 0xFFFF 5 16 32 1024 8 11 255
static func entry_size(section: int, b: PackedByteArray, at: int) -> int   # bytes of the row at `at`; -1 invalid
static func encode(w: TeamDetailWire) -> Array[PackedByteArray]            # split at 1,200 B; empty delta = no message
static func decode(b: PackedByteArray, out: TeamDetailWire) -> bool        # false = nothing written

class_name TeamDetailRows                             # static: the row bytes of one entity / player from a SimView
const EMPTY_BYTES: PackedInt32Array
static func empty(section: int, index: int) -> PackedByteArray   # the all-default entity row (never sent first)
static func factory(view: SimView, id: int, defs: NetDefs, queuer: Callable) -> PackedByteArray;  static func order(view: SimView, id: int) -> PackedByteArray
static func pad(view: SimView, id: int) -> PackedByteArray;  static func supply(view: SimView, id: int) -> PackedByteArray;  static func field(node: int, remaining: int, capacity: int) -> PackedByteArray
static func player(view: SimView, slot: int, member: bool) -> PackedByteArray

class_name TeamDetailSender extends RefCounted        # one per client (server side)
var defs: NetDefs; var field_capacity: PackedInt32Array; var field_visible: Callable; var queuer: Callable
func _init(net_defs: NetDefs) -> void
func reset() -> void                                  # next build is FULL (join, KEYFRAME(ALL))
func build(view: SimView, team: int, tick: int, slots: PackedInt32Array) -> Array[PackedByteArray]   # changed rows only
func gather(view: SimView, team: int, slots: PackedInt32Array) -> TeamDetailBatch   # NET-20: the rows, built once per team
func send(view: SimView, tick: int, batch: TeamDetailBatch) -> Array[PackedByteArray]   # this client's delta (build = gather + send)

class_name TeamDetailBatch extends RefCounted        # net/team_detail/team_detail_batch.gd: one team's rows at one tick
var rows: Dictionary; var ids: Dictionary   # section << 16 | index -> row bytes / EntityId
func put(section: int, index: int, id: int, row: PackedByteArray) -> void

class_name TeamDetailState extends RefCounted         # client side
const ROW_SECTIONS: int                               # 4
var roster: Roster; var received: bool; var tick: int; var field_capacity: PackedInt32Array
func _init(roster_ref: Roster) -> void
func receive(b: PackedByteArray) -> bool              # FULL clears first
func row(section: int, i: int) -> PackedByteArray     # the row of roster index i's current generation; empty when none
func indices(section: int) -> Array
func head_spec(i: int) -> OrderSpec;  func pending_spec(i: int) -> OrderSpec   # one reused OrderSpec per index (S3); null when none
func field_byte(node: int) -> int                     # -1 not received
func player_row(slot: int) -> PackedByteArray
func on_docked(ship: int, pad: int) -> void;  func on_launched(ship: int, pad: int) -> void;  func on_remove(index: int) -> void   # roster indices
func partner(i: int) -> int                           # the DOCKED event pair of index i, -1 none

class_name PlayerStatusCodec                          # static, total
const BYTES: int; const SLOTS: int; const FLAGS_MASK: int                   # 6 8 7
static func encode(slot: int, status: int, grace_ticks: int, flags: int) -> PackedByteArray   # empty when out of range
static func decode(b: PackedByteArray, out: PackedInt32Array) -> bool       # [slot, status, grace_ticks, flags]
```

## Wire layout

TEAM_DETAIL, channel 3 reliable, little-endian, <= 1,200 B per message: id 0x92, tick u32 (> 0), flags u8
(`TEAM_DETAIL_FULL` or 0), then six sections in this order, each `count u8` + rows. "Unit" indices are roster indices.

| Section | Row |
|---|---|
| factories | roster u16, queue_len u8 (<= 5), (def u16, owner u8)*, progress01 u8, replenish_on u8 (0/1), n u8 (<= 32), (def u16, count u8)* |
| orders | unit u16, head_kind u8, pending_kind u8, issuer u8, flags u8 (1 has point, 2 more queued), target u16 (0xFFFF none), [point vec3q 8 B] |
| pads | pad u16, occupant u16 (0xFFFF none), n u8 (<= 16), ship u16 * n |
| supply | structure u16, supply01 u8, flags u8 (0) |
| fields | field u16 (< 1024), remaining01 u8 |
| players | slot u8 (0-7, unique), score_pilot u32, score_commander u32, early_spend_left_ore u16 (0xFFFF none / other team) |

PLAYER_STATUS 0x8D (6 B): id, slot u8 (0-7), status u8 (`PlayerStatus`), grace_ticks u16, flags u8 (bits 0-1).

## Invariants

- TD1: decoders are total: validate the whole message, then write; 100,000 mutations per id
  (`test_team_detail_codec.gd`); accepted messages re-encode to the identical bytes.
- TD2: the first build and the first after `reset` are FULL (on the first message only when split); later builds carry
  only rows that changed for that client. A row equal to the default is sent only to overwrite a non-default one.
- TD3: rows describe own-team entities only, except players (all slots; `early` for own members only) and fields (only
  those `field_visible` accepts). An entity that leaves the own set while alive (capture) gets its default row.
- TD4: client rows bind to the roster generation: a recycled index never shows the previous entity's row.
- TD5: DOCKED / LAUNCHED pairs apply in channel order with TEAM_DETAIL; `on_launched` also clears the pad's occupant.

## Known gaps

- `ORDER_MORE_QUEUED` and supply flags are sent 0: `SimView` does not expose them. `pending_order` carries the kind only.
- A send costs one pass over `visible_ids(team)` and builds a row per own entity: 2.5 ms p50 / 4.1 ms p95 (dev box) for 160
  own entities of the 940 canonical ones, at 2 Hz per client. It is charged to 03 s4.2 row 12 (4.0 ms p95 for events +
  interest + encode + replay); stagger by slot.
- Server wiring: `server/reconnect` (`TeamDetailFeed`, NET-20) gathers once per team. Still open: pad occupants in one
  ship pass (`pad_occupant` scans all ships per pad).

## Test entry points

`test/unit/net/test_team_detail_codec.gd`, `test/unit/net/test_net_team_detail_view.gd`, `test/net/test_team_detail.gd`
(team_detail_test: 600 canonical ticks, <= 300 B/s; helper `test/net/team_detail_rig.gd`), the TEST-02 `SimView`
contract (`test/unit/sim/contract/factories/net_sim_view_factory.gd`).
