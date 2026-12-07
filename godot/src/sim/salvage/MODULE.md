# sim/salvage - MODULE.md

Contract for `godot/src/sim/salvage/**`: wrecks, salvage pods, tow slots and delivery credit (GD-19; 02 s13, 03 s5.7, R0
B.1 `economy.json`, R0 C3-17; A-21 split of `sim/MODULE.md`). A change to "Public API" or "Invariants" is a contract
change: contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | A dying ship, ground unit or finished structure leaves wrecks worth `wreck_fraction` of its Ore cost: one wreck for a unit, `ceil(value / salvage_pod_max_ore)` pods for a structure or the Core. A wreck lives `wreck_lifetime_s`, is hooked by a Hauler within tether reach (at most its `tow_slots`; Foundry 2) and is turned into Ore when its Hauler reaches a friendly Refinery. The tether follow (GD-37, `TowFollow`: 25 m behind / 8 m below, critically damped), the towing turn-rate cap and "no collision while towed" are here too. Not here: scoring points for salvage (GD-26), completing the HAUL order (the Hauler brain does, from SALVAGE_DELIVERED). |
| Lane owner tier | Sonnet against this file (Opus review) |
| May depend on | `core`, `content`, `sim` (incl. `sim/world/`: `WorldDefs`, `SimEvents`; `sim/orders/` `OrderQueue`; `sim/economy/` `Economy`; `sim/steer/` `Assist.dock_pick`, GD-55 A-165; `PilotInput`) |
| Must never touch | Nodes, `net`, `presentation`, `ui`, `sim_ai`; no `await`, signals, `Thread`, autoloads, RNG |
| Autoloads used | None |
| Status | implemented (GD-19, 2026-10-21; W13 tow events NET-63); `EconomyHub.on_death` spawns, `EconomyHub.step` runs `step` after production. No saved wreck state (W9); the W12 held-DOCK latch `dock_latch` is the one saved array (GD-55, A-164, FORMAT 19, economy section) |

## Public API

```gdscript
class_name Salvage extends RefCounted
enum Hook { OK, NOT_HAULER, NO_SLOT, BAD_WRECK, TOO_FAR }                    # try_attach outcomes
var players: PlayerTable;  var inputs: InputSlots                             # GD-40 W12: set by SimWorld; the possessed ship's DOCK edge
var orders: OrderQueue                                                       # set by SimWorld; the head standing order of a ship decides the auto-hook
var follow: TowFollow                                                        # GD-37 W14: Salvage.follow; SimWorld runs `follow.step(dt)` in step 5 after the ships
var paths: WreckPaths                                                        # GD-39 W11: set by SimWorld (`paths.pathing`); path weight 255 under resting wrecks
var cap: int                                                                 # live wreck cap (`caps.wrecks`; 0 = the whole wreck range)
func _init(store: EntityStore, defs: WorldDefs, economy: Economy, events: SimEvents, terrain: Terrain, hz: int, wreck_cap: int)
static func value_of(defs: WorldDefs, def_id: int) -> int                    # W1: Ore value of the wrecks a def leaves (0 = none)
static func pods_of(value: int, pod_max: int) -> int                        # W2: ceil(value / pod_max), at least 1
static func pod_value(value: int, pods: int, i: int) -> int                  # W2: share of pod i (integers, differ by <= 1, sum = value)
func reach_m() -> float;  func deliver_m() -> float                          # W6 / W8: economy.json salvage_hook_m, salvage_deliver_m (33 m each, R0 B.20 A-105)
func on_death(s: int, tick: int) -> int                                      # step 9, before the deferred free of slot `s`: spawns its wrecks, returns how many
func step(t: int) -> void                                                    # step 10: expiry, release, delivery, then the auto-hook
func claim_docks() -> void                                                   # W12: step 4, once per tick: every player's DOCK claim (nearest free wreck in reach) decided here
func dock_claimed(p: int) -> bool                                            # W12: player p holds a claim this tick; `AutoDock` (sim/docking) skips p then
func dock_spent(p: int) -> bool                                              # A-164 (GD-55): p's held press hooked a wreck; `AutoDock` skips p while true
var dock_latch: PackedInt64Array                                             # A-164: per player the EntityId of the ship whose press hooked (0 none); SAVED (S4)
func write_state(buf: StreamPeerBuffer) -> void;  func read_state(buf: StreamPeerBuffer) -> bool   # the 8 latch ids (economy section; EconomyHub)
var dock_wreck: PackedInt64Array;  var dock_ship: PackedInt64Array           # W12 per-player claim scratch (wreck id, possessed ship id), cleared in step 10, never saved
func towed_count(hauler: int) -> int                                         # wrecks whose link is this ship (slot) and flagged TETHERED
func tow_slots_of(hauler: int) -> int                                        # resolved ShipDef.tow_slots of a live ship slot, else 0
func try_attach(hauler: int, wreck: int) -> Hook                             # slots; sets link and F_TETHERED on both
func drop(hauler: int) -> int                                                # releases every wreck of the ship, returns the count
# Reads: `SimView.wreck_ore(id)` = `hp` of a live K_WRECK, 0 otherwise, -1 on a view without data (GD-41, A-108; test_wreck_ore_view)

class_name DockClaims extends RefCounted                                     # GD-55 W12 helpers owned by Salvage (file cap): the A-164 latch clear and the A-165 free-wreck pick
func clear_latches(latch: PackedInt64Array, players: PlayerTable, store: EntityStore, inputs: InputSlots) -> void
func pick(store: EntityStore, h: int, reach_m: float) -> int                 # nearest free wreck EntityId via Assist.dock_pick, 0 none
static func latch_ok(latch: PackedInt64Array) -> bool                        # S4 range check

class_name TowFollow extends RefCounted                                       # GD-37 W14: owned by Salvage (`Salvage.follow`); no saved state
func _init(store: EntityStore, defs: WorldDefs)
func step(dt: float) -> void                                                 # step 5, after ShipMotion: every towed wreck follows its anchor (ascending wreck slot)
static func rest_pos(terrain: Terrain, p: Vector3) -> Vector3                # where a wreck cut loose at p rests: the terrain surface point of its radial

class_name WreckPaths extends RefCounted                                     # GD-39 W11: owned by Salvage (`Salvage.paths`)
var pathing: Pathing;  var sets: int;  var scans: int;  var reads: int      # pathing set by SimWorld; hard counters
func _init(store: EntityStore)
func rest(w: int) -> void;  func lift(w: int) -> void                        # a wreck slot comes to rest / was just hooked
func defer(w: int) -> void;  func settle() -> void                           # a resting wreck will be freed / the pass freed its wrecks
```

Constants come from `economy.json` (`wreck_fraction`, `wreck_lifetime_s`, `salvage_pod_max_ore`), `match_rules.json`
(`core_value`, `caps.wrecks`), `economy.json` `salvage_hook_m` / `salvage_deliver_m` (A-105) and `ships.json` (`tow_slots`, resolved
per owner so the Foundry doctrine gives 2). Slots in the API are entity slots; `store.link` holds an EntityId.

## Invariants

- W1 Value. `value_of(def)` = `roundi(wreck_fraction x base Ore cost)` from the undoctrined defs (a Foundry unit leaves
  the same wreck as a Vanguard one); the Core (a structure with an `integrated_shield` and no Ore cost) uses
  `match_rules.core_value`; a def with no base value (Relay Station) leaves nothing. 02 s13 table: Dart 60, Lancer 120,
  Bomber 180, Scout 24, Hauler 80, Harvester 100, Siege Crawler 180, Pad 60, Autocannon 80, Flak 120, Missile Tower 140,
  Refinery 120, Shipyard 160, Outpost 180, Core 800. A site (`F_BUILDING`) and a wreck leave nothing.
- W2 Pods. A ship or ground unit leaves one wreck of the whole value. A structure leaves `pods_of(value)` pods
  (`ceil(value / salvage_pod_max_ore)`); pod i is worth `value / n` rounded down, plus 1 for the first `value mod n` pods:
  Shipyard 80 + 80, Outpost 90 + 90, Core 7 pods (two of 115, five of 114), a 120 Ore structure one pod.
- W3 The wreck. Created in step 9 of the tick the owner dies: kind WRECK, ALIVE, `def_id` = the source def, owner and
  team 255 (neutral), `hp` = the pod value in Ore, `spawn_tick` = the death tick, `radius` = source radius / pods, resting
  on the terrain surface under the death point (a flying ship's wreck is on the ground); several pods sit on a ring of
  radius 0.5 x the source radius around it, pod 0 first. WRECK_SPAWNED(a = wreck id, b = source def, value = pod Ore) per
  wreck, in pod order, emitted in step 9 before the dying entity's own RELEASED (C15) and DEATH. The wreck's `hash_cell` is 0 until the next step 7.
- W4 Lifetime. In step 10 of tick `spawn_tick + roundi(wreck_lifetime_s x tick_hz)` (90 s = 2,700 ticks at 30 Hz) the
  wreck is freed with DEATH(a = wreck id, b = 0, cause `SimEvent.DeathCause.EXPIRED` = 1, A-106), towed or not; a tether on it ends with it.
- W5 Cap. At `cap` live wrecks no further wreck is created (no event); pods that do not fit are lost. A full wreck range
  (256 slots, quarantine included) behaves the same.
- W6 Tow slots and hook. A ship tows at most its resolved `tow_slots` (Hauler 1; Foundry sets 2; other ships 0).
  `try_attach(h, w)` returns OK and links when: h is a live ship, not DOCKED, below its slots; w is a live, free wreck;
  `|pos_h - pos_w| <= reach_m()` (`salvage_hook_m`). It sets `link[w]` = h's EntityId, F_TETHERED on both and DIRTY_CONTROL; the failure
  order is NOT_HAULER, NO_SLOT, BAD_WRECK, TOO_FAR and a failure changes nothing. Step 10 hooks, for each live ship whose
  head standing order is HAUL with `HaulMode.TOW` and a free slot: the order's target first (when a wreck in reach), then,
  only while the ship already tows at least one wreck, the other free wrecks in reach in ascending slot order until its
  slots are full. A ship without such an order never hooks by itself (a possessed ship also hooks on its DOCK edge, W12, before this pass). A hook never moves the wreck itself: `TowFollow` does (W14).
- W7 Release. In step 10 a wreck whose hauler is dead (or no longer a ship) is released: `link` 0, F_TETHERED off, the
  wreck rests on the terrain surface under its last position, `vel` 0 (W14). A ship carries F_TETHERED exactly while `towed_count >= 1` (refreshed in the same pass after a
  release, delivery or expiry, and by `drop`). `drop(h)` releases all of h's wrecks.
- W8 Delivery. In step 10 a towed wreck whose hauler is within `radius(refinery) + deliver_m()` (`salvage_deliver_m`) (centre distance) of a
  finished (not a site) living structure of the hauler's team whose def has `docks > 0` (the Refinery) is delivered:
  `Economy.credit(team, round(hp), 0, owner of the hauler)` (so the cap clamps and the Ore ledger counts it),
  WRECK_SALVAGED(a = wreck id, b = hauler id, value = Ore) then SALVAGE_DELIVERED(a = hauler id, b = refinery id,
  value = Ore) with the hauler's team, and the wreck is freed without a DEATH. The Ore is the value, whatever the clamp
  kept. Wrecks are processed in ascending slot order.
- W9 State. Salvage keeps no saved wreck state (the one saved array is the W12 latch, A-164) and no `tether_target` table (R0 B.20 A-104; `link[wreck]` = the towing ship's EntityId while F_TETHERED): everything is in `EntityStore` (`link`, `flags`, `hp`, `spawn_tick`), so a
  save / restore / continue at any tick of a wreck's life is byte-exact (S4) and expiry lands on the same tick. The
  Refinery list it caches is derived (rebuilt when `Economy.structure_epoch` or the structure count moves) and never saved.
- W10 Cost. `step` returns at once while no wreck lives; otherwise one pass over the wreck list plus one over the ships
  for the byte compare `order_kind == HAUL`; no Dictionary, no per-entity allocation.

- W11 Path weights (GD-39; R0 B.20 A-108; 03 s6.1). `WreckPaths` (`wreck_paths.gd`) keeps the path cell of every *resting* wreck (alive, not F_TETHERED)
  at weight 255 and a towed wreck blocks nothing. Hooks: a wreck comes to rest (`_spawn` in step 9, `_release` in step 10 or `drop`) ->
  `rest`: `Pathing.set_weight(cell_of(pos, GRID_PATH), 255)`; it is hooked (`_link`, after F_TETHERED is set) -> `lift`; a resting wreck
  expires -> `defer`, then `settle` after the pass freed its wrecks. A delivered or tether-expired wreck was lifted at its hook and
  touches nothing. `lift`/`settle` restore the cell's baked weight, `Pathing.baked_weight(cell)` (from the in-memory bake of the loaded
  map, no file access in the tick; flat datum = 1), unless another live untethered wreck still rests on the cell (one scan of the
  wreck list per leave, distance pre-filtered), so two wrecks on one cell keep it blocked until the last leaves. A call that would not
  change the weight is skipped (no version bump). Every change goes through `Pathing.set_weight`, so `path_grid_version` and the route
  cache follow. No saved state: the weights are in the S4 path section, so `SimSerialize.FORMAT` is unchanged and a restore gives
  the same expiry restores. Cost per wreck event only (counters `sets`, `scans`, `reads`); no per-tick scan. Open: when Build
  blocks cells under structures (TA-19), the restore must not unblock a structure footprint.
- W12 DOCK hook (GD-40; R0 B.20 A-108; 02 s13). The claim is decided once per tick and executed, never recomputed. Step 4 (`claim_docks`, first line of `SimWorld._assist_substitution`) gives every player a claim: the wreck EntityId of the nearest free wreck within `reach_m()` (centre distance at that moment, lowest slot on a tie, `<=` hooks) of the possessed ship, when the DOCK edge went down this tick (`InputSlots.dock_edge`, derived in step 2 by `copy_player_to_entity` from saved slots, so a restore continues byte-exact), the ship has a free tow slot and is not DOCKED; otherwise none. `dock_claimed(p)` is that fact: `AutoDock` (GD-55, `Assist.auto_dock`) skips player p exactly when it is true, and while the A-164 latch holds (PM-07), so a claimed press never also starts auto-dock; with no wreck in reach, no free slot (Dart: `tow_slots` 0) or no edge DOCK keeps its auto-dock meaning (SC-16). Step 10 `_dock_pass` runs after expiry / delivery / release and before the W6 auto-hook and hooks exactly the claimed wreck through `_link`, with no new reach test (the claim fixed the decision; a ship that moved out of reach in step 5 still tows it, GD-37's follow pulls it in): nothing is hooked, and the press is spent, if the wreck is gone (expired, freed, a new wreck reusing the slot has another id), already tethered, or the ship is gone, no longer possessed by that player, DOCKED or full. It never hooks an unclaimed wreck. WRECK_SALVAGED is not emitted until delivery (W8). Claims live only inside one `step()` (made in step 4, consumed and cleared in step 10 or by the empty-wreck path), so a save between ticks always sees zeros and a restore between claim and hook cannot happen; `dock_wreck` / `dock_ship` are not saved. The edge is DOCK down against the previous tick's entity-slot buttons: after `Assist.link_bridge` wrote 0 the first held tick counts as an edge, and `AutoDock` does not strip DOCK from the entity slot. A held DOCK is one edge. Not a predicted effect: the client sees F_TETHERED from the snapshot (NET-18's predicted step 4 would need the same claim to skip auto_dock). HUD prompt: `needs ui:`.
  **A-164 latch and A-165 pick (GD-55).** `dock_latch[p]` is the EntityId of the ship whose held press hooked a wreck; `dock_spent(p)` = non-zero.
  Step 10 `_dock_pass` sets it when it links p's claimed wreck (a claim whose hook fails, the wreck gone or already tethered, the ship
  DOCKED / full / no longer possessed, sets none: `AutoDock` acts from the next tick). `claim_docks` clears it every tick for all 8 slots,
  before the empty-wreck early return, when `players.possessed[p]` is not that ship, the ship is gone, or its entity slot does not hold DOCK
  (a LINK_BRIDGE zero ends the hold); no `clear_player`, no ControlMachine change. `AutoDock` skips p while `dock_claimed(p)` or `dock_spent(p)`
  and never strips DOCK from the entity slot. The 8 ids are saved in S4 (FORMAT 19, one bump with the AutoDock landing records, economy
  section; `read_state` refuses sizes != 8 and ids out of range); the claim stays unsaved. The pick is `Assist.dock_pick(ship_pos, ids, pos,
  reach_m)` (sim/steer, pure; A-165): nearest free wreck by centre distance <= `reach_m()`, lowest slot on a tie, 0 none; `claim_docks` calls it,
  and the GD-40 suite passes unchanged. Tests: `test_salvage_dock_latch.gd` (e)-(i), `test_dock_pick.gd`.
- W13 Tow events (NET-63; R0 B.34 A-165, B.23 A-116). `_link` (every hook: `try_attach`, the W6 order hook, the W12 DOCK hook) emits TETHERED(a = wreck id, b = ship id, pos = the wreck, team -1) once, after both flags are set; `_release` (a `drop`, or a towed wreck whose ship is dead or no longer a ship, W7) emits UNTETHERED(a = wreck id, b = the ship's id as it was linked, team -1) once per wreck. A tow that ends by delivery (W8: WRECK_SALVAGED, SALVAGE_DELIVERED) or by the wreck's death (W4: DEATH cause EXPIRED) emits neither: the client ends the pair on those. Event order inside step 10 follows the passes (release / delivery in slot order, then the DOCK hook, then the order hook). One event per hook or release, no allocation beyond the event itself; no saved state (W9). 04 s3.6 rows 34-35, roster scope on the wreck; 04 s3.3 flags bit 6 (wreck: towed; Hauler: cargo or tow) is the late joiner's source. Test: `test_salvage_tether_events.gd`.
- W14 Tow follow (GD-37; R0 C3-17, B.20 A-104; 03 s5.7). `TowFollow.step(dt)` runs in step 5 after `ShipMotion` (post-move ship pose) and before Projectiles. For each wreck with F_TETHERED whose `link` is a live ship, in ascending slot order: the anchor is the ship's `pos` - `fwd` x `tether_len_m` x (rank + 1) - `up` x `tether_drop_m`, `rank` = 0 for the lowest wreck slot linked to that ship, 1 for the next (A-104; the sim has no hardpoints, `HP_Tether` is the ship's centre; the second wreck hangs one more `tether_len_m` back). The wreck's `pos` / `vel` take the exact critically damped step of time constant `tether_tau_s` (omega = 1 / tau) towards it, relative to the anchor velocity `vel + (right x rates.x + up x rates.y + fwd x rates.z) x offset`, so a steady turn leaves no lag (a 1 g turn at loaded cruise stays within 3 m, asserted; acceptance 10 m); `fwd` / `up` are the ship's, DIRTY_POSE set. No collision at all (a towed wreck is skipped by the hash tests, the terrain and the ships; it can sit under the ground). Release (R0 A-179: "stay" = stay on its radial; W7: `drop`, dead hauler) zeroes `vel` and puts the wreck on the terrain surface point of its radial before `WreckPaths.rest`. Turn cap (R0 A-178): `ShipMotion` sets `ShipState.rate_mult` = `flight_common.tow_turn_rate_mult` (0.6) for a ship with F_TETHERED, which `Kinematics` multiplies into the commanded pitch / yaw / roll rates (acceleration and flips unchanged). Client: pilot block `TOWING` bit, NET-65 / NET-18 (a client never reads wire flags bit 6 on a ship as TETHERED). Landing: `Touchdown._dock` calls `Salvage.drop(ship)` before it writes `link = pad` (`EconomyHub` sets `docking.touchdown.tows`), so a docked ship tows nothing and its `link` has one meaning. No saved state (`pos`, `vel`, `link`, `flags` are S4 already): `SimSerialize.FORMAT` unchanged. Cost (03 s4.2 step 5 Kinematics; the 200 us bound is the reused row-10 salvage bound): one pass over the wreck list per tick, no allocation (`_rank.fill(0)` once per pass, no growing buffer): 65 us at 200 wrecks with 16 towed, 1 us with none (debug build, `test_salvage_perf.gd`, bound 200 us / 5 us). Tests: `test_tow_follow.gd`.

## Data owned

Nothing of its own (W9): scratch lists `_gone`, `_touched`, the derived Refinery list and one `OrderSpec`.

## Events emitted / consumed

Emits WRECK_SPAWNED (19), WRECK_SALVAGED (20), SALVAGE_DELIVERED (28), TETHERED (34), UNTETHERED (35, W13) and DEATH (1) with cause 1 for an expired wreck.
Consumes nothing.

## Performance budget

03 s4.2 row 10 (economy / production / build; the Economy row of `TickProfiler`, budget 0.8 ms). `step` is free while no wreck
exists (0.15 us). With 200 live wrecks (the Standard cap), 16 of them towed by 8 Foundry Haulers and 8 more Haulers holding a
TOW order: 62 us per `step` on a dev laptop, debug build (`test_salvage_perf.gd`, bound 200 us, PerfGate). `perf_tick.gd --full`
(120 idle wrecks): Economy row p50 0.029 -> 0.072 ms, p95 0.132 -> 0.217 ms (before / after this change).

## Test entry points

`godot/test/unit/sim/salvage/test_salvage_values.gd` (W1, W2, W3: the 02 s13 table, pod split, Shipyard 2 x 80, Core 7
pods, Foundry-independent value, sites and Relay Station leave nothing, ground placement, WRECK_SPAWNED fields),
`test_salvage_life.gd` (W4, W5: expiry at tick 2,700 exactly, DEATH cause, cap),
`test_salvage_dock_hook.gd` (W12: edge hook, nearest, no salvage event, Foundry second press, Dart, restore; real ticks: claim honoured before a TOW order, no claim when the gap closes after step 4, claim kept after leaving reach, expiry, tie-break),
`test_salvage_tow.gd` (W6, W7, W8: slots 1 / 2, hook order and reach, auto-hook by order, release on death, delivery
credit, cap clamp, events, no hook without order),
`test_salvage_tether_events.gd` (W13: one TETHERED per W6 / W12 / `try_attach` hook, UNTETHERED on `drop` and on the ship's death, none on delivery or expiry),
`test_wreck_paths.gd` (W11: block / lift / restore, two on one cell, map bake restore, route before / after, S4), `test_wreck_paths_perf.gd` (W11 counters; PerfGate),
`test_tow_follow.gd` (W14: anchor geometry, critically damped step, rank offsets, 1 g turn within 10 m, no collision, release rest, x0.6 turn cap, landing drop),
`test_salvage_state.gd` (W9: save / restore / continue byte-exact mid-lifetime and mid-tow, FORMAT unchanged, refusal of a
changed FORMAT), `test_salvage_perf.gd` (W10 counters; PerfGate).

## How to add X (recipes for the cheapest tier)

- **A new wreck source:** nothing; any def with a base Ore cost leaves a wreck through `EconomyHub.on_death`.
- **The tether follow (GD-37, done: W14):** `TowFollow`; the tow state is `link[wreck]` (A-104), a wreck's attach slot is its rank in ascending wreck slot among the wrecks linked to its ship; do not add a table.

## Open items

- Ruled by R0 B.20 (`docs/reviews/R0-amendments-14.md`): A-104 tow state, A-105 reach fields, A-106 `SimEvent.DeathCause`, A-107 the step-9 event order (W3). Follow-up tasks (A-108): path weight 255 under wrecks (GD-39, done: W11), the possessed Hauler's hook on DOCK (GD-40, done: W12), `SimView` wreck Ore value (GD-41), ORDER_DONE for HAUL/TOW (AI-15).
