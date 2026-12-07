# R0 amendments 32: three rulings given on task PRs, and one erratum (PM-11; UX-02 PR #253, GD-37 PR #252, ART-16 PR #250)

| Field | Value |
|---|---|
| **Register id** | R0 Part B, subsection B.38 (append-only): A-177, A-178, A-179 added 2026-12-07. Parts B.1-B.37 are unchanged except one trailing pointer on B.20 A-104 (A-179). No ADR is amended and 01 is not edited; no enumeration, `step_ship` signature, `deps.json` edge or named type, autoload, addon or thread change. |
| **Status** | All three rows were given on the task PRs and merged with them (PR #253 and PR #252, both 2026-12-07); this batch is their record and re-rules nothing. Every backlog patch the rulings asked for is already in `backlog.json`, so **this batch carries no backlog patch**. |
| **Raised by** | PM-11: the UX-02 (PR #253) Architect ruling, comment 7479417564, and the owner comfort check, comment 7482787236; the GD-37 (PR #252) Opus review (escalated), comment 7479416382, and Architect ruling, comment 7479588110; the ART-16 (PR #250) Architect ruling, comment 7479405703 (erratum only). |
| **Decided by** | Architect (Fable), 10 s4.1; owner defaults marked OWNER in the rows. |
| **Size** (10 s4.1) | A-177: two `camera.json` keys (append), no def field (B.1 already has `chase_distance_m`), content values and 06 text moved to two tasks. A-178: one `ShipState` field (append); a pilot-block bit and a `PROTOCOL_VERSION` bump scheduled as NET-65. A-179: one clarified word of A-104. This PR: three register rows, one pointer; 03 s5.2, s5.7, s13 and revision log; 10 s4.1 and revision log. No `godot/**`, no `tools/**`, no `backlog.json`, no 01, no 04, no 06. |

Reading order: the B.38 rows in `docs/reviews/R0-resolution-register.md` are the binding text; this file is the why and
the evidence.

## A-177 Possess stays 0.5 s; per-ship chase distance is content; four 06 deviations accepted (PR #253)

**Context.** UX-02 (spike S-UX-2) found that a camera move whose orientation turns faster than about 540 deg/s reads as a
whip-pan, and gave every transition a duration floor from `turn_rate_max_dps`. Possess was left out, because 01 s4.1
(01:199) fixes it at 0.5 s. The PR asked whether possess may stretch or pre-rotate (Q1), whether the chase distance may
be per ship (Q2), and whether UX-13's 450 deg/s compass slew is now a defect (Q3). It also deviated from the 06 s5.2 /
s5.4 formulas in four places.

**Evidence (PR #253, Opus review round 2 at 49752d7; all 94 camera tests pass).**

| Case | Duration | Peak orientation rate | Frames over 600 deg/s |
|---|---|---|---|
| Home after a pole crossing, with the floor | 0.781 s | 545 deg/s | 0 |
| The same at the 06 table duration (control) | 0.433 s | 983 deg/s | 9 |
| 180 deg possess, `possess_turn_floor` true | 0.781 s (cap 0.8) | 540 deg/s | 0 |
| 06 s5.2 head-up lerp at the top of a loop (control) | one frame | 177.8 deg in that frame | n/a |

Bank follow near the vertical: 0.3 deg with the (1 - w) fade, 22.2 deg without. Both features fail their test when
mutated out (review table).

**Decision.** As the B.38 row: 0.5 s stands and the stretch is a data switch that is off (`transitions.possess_turn_floor`
false, `possess_max_s` 0.8); no pre-rotation; `chase_distance_m` is already a B.1 def field, so only content values are
missing (GD-60); UX-13 has no defect and is not eased; the four deviations are accepted and 06 is corrected by UX-64.

**Owner outcome (A-177-a).** The ruling recommended "nominal 0.5 s, stretch to the floor, 0.8 s cap", gave "0.5 s fixed"
as the default if the owner said nothing, and asked for an A/B rating. The owner ran both variants for the 15 minutes of
UX-02's acceptance and approved the cameras in chat. The owner's own words were "It's good" (no discomfort, rating
<= 1). The orchestrator relayed them in comment 7482787236, which records: "The PR's default variant stands". The
answer meets UX-02's acceptance; the owner's words do not approve the stretch, and the relayed answer keeps the default.
**The default therefore applies: possess is always 0.5 s, the flag stays false, 01:199 and the 06 s5.4 Possess row are
not edited and the 01 amendment log gets no row.** This is an answered question, not a silent one. Decision 1 below
restates the Architect's standing recommendation only; both variants were comfortable on PC-mid, so nothing forces a
change before UX-59 re-checks the devices.

**Consequences.** UX-14 ports the switch and never gates input on the end of a transition (01:233). UX-11 reads the
per-ship distance with the `camera.json` fallback. GD-60's four derived values (scout 23, lancer 47, hauler 47, bomber
58 m) are equal framing by `bounding_radius`, not measurements, and are provisional until UX-59.

## A-178 `ShipState.rate_mult` carries the tow turn cap; the client reads a pilot-block `TOWING` bit (PR #252)

**Context.** C3-17 caps a towing Hauler's turn rates by `tow_turn_rate_mult` (0.6). GD-37 applied it through a new
`ShipState` field. The Opus review escalated: the field touches the canonical step that client prediction also runs
(ADR-07), and the PR's `needs net:` lines asked for wire flags bit 6 to mean TETHERED on a ship, which contradicts
04 s3.3 and B.34 A-165 (bit 6 on a Hauler means cargo or tow).

**Decision.** As the B.38 row. The field is an append and a caller-set input (default 1.0, never written by `step_ship`,
never saved); the `step_ship` signature does not change. The client learns the state from bit 7 of the pilot block's
`dock_state` byte, not from flags bit 6 and not from `TETHERED` event pairs, which a late joiner or a reconnecting client
has not seen. `PROTOCOL_VERSION` goes 3 -> 4 in NET-65; the block stays 15 B.

**Alternatives not taken.** A scaled `PilotInput` (it would stop being what the pilot commanded: input history, the A-44
stall mask and replay read it); a towing `ShipDef` variant (a second resolved table for one multiplier). Each needs the
same client bit, so neither saves the net work.

**Evidence.** `test_kinematics_rate_mult.gd` (PR #252, committed before the contract text): each axis settles at 0.6 x
the def rate; the default equals an independent reimplementation of the uncapped rate law exactly over 60 random inputs;
`step_ship` leaves the field unchanged for 0 / 0.6 / 1 / 2; first-tick rate acceleration and the flip are unaffected.
Tow acceptance: a 1 g turn at loaded cruise keeps the wreck within 3 m of the anchor (bound 10 m).

**Consequences.** NET-65 (new, net, Sonnet, 0.5 d, M4) owns the wire byte and the 04 s2.2 / s3.3 / s3.7 / s5.2 text;
NET-18 depends on it and on GD-37 and gains a towing-Hauler prediction case. Until NET-65 lands, 04 does not mention the
bit; the register row is the contract. A hook or a drop costs one ordinary reconciliation inside an RTT.

## A-179 A released wreck rests on the surface point of its radial (PR #252)

**Context.** A-104: a landing ship drops its tows "(the wrecks stay)". That was written when a tow did not move the
wreck. With GD-37's follow a wreck is in the air, or under the ground, when it is released, and the sim has no fall pass.

**Decision.** "Stay" means stay on its radial: the release puts the wreck at `Terrain.surface_point(pos)` with `vel` 0
before `WreckPaths.rest` and before `UNTETHERED`. No fall simulation in v1; ART-17 eases the view. A-104 carries a
trailing pointer.

**Evidence.** `test_salvage_tow.gd` asserts altitude 0 within 0.01 m on the flat datum after release and a displacement
bound derived from the defs; `test_tow_follow.gd` covers the release rest and the landing drop (D16).

## Erratum: 03 s13 particle caps (PR #250 ruling; no register row, no decision)

03 s13 printed "Particles (live quads; 07 caps) 1,000 / 2,000 / 4,000". 07 s6 tier scaling and `quality_tiers.json`
(`particle_quads_cap`, TA-47, B.9 A-22) say 500 / 1,000 / 2,000, and 01 s8.2 budgets 2,000 live quads. The 03 row defers
to 07 in its own label, so 07 s6 governs; the row now reads 500 / 1,000 / 2,000. No data changes.

The rest of the PR #250 ruling is scheduling and is already in `backlog.json`: ART-16 closed with its 2 ms row open
(dev box, saturated HIGH: delta p50 3.36-3.80 ms, p95 3.59-4.17 ms, 520-570 draws against 07 s5.3's about 20; report-only
under A-62 / A-97); ART-43 batches the `VfxPool` draws; ART-41 measures after it on the PC-mid device. Neither the 2,000
cap nor the 2 ms row moves on a dev-box number.

## 10 s4.1

No rule text changes. The on-PR ruling paragraph cites A-177..A-179 as further uses. The layout change A-178 needs was
not landed inside PR #252: it is NET-65 with an Opus review, which keeps the rule that a wire layout is not changed by a
PR comment alone.

## Not in this batch

- 04 s2.2 / s3.3 / s3.7 / s5.2 (the `TOWING` bit): NET-65 edits them with the code, as its acceptance says.
- 06 s5.2 / s5.4: UX-64. The Possess row stays "0.5 s (01)".
- 09 s2.3 has no rows yet for ART-41, ART-42, ART-43, NET-65, GD-60, UX-64, and its NET-18 dependency cell is behind
  `backlog.json`; `backlog.json` is authoritative (09 s1) and the mirror is left to the next 09 pass.

| Field | Value |
|---|---|
| **Affected MODULE.md files** | None in this PR. `sim/MODULE.md` ShipState line, `sim/salvage/MODULE.md` W7 / W14, `sim/docking/MODULE.md` D16 (PR #252, done); `camera/MODULE.md` K12, K13 (PR #253, done); `net/MODULE.md` (NET-65, todo). |
| **Affected docs** | R0 B.38 (new), pointer on A-104; 03 s5.2, s5.7, s13 and revision log; 10 s4.1 and revision log. |
| **Affected tasks** | Already in `backlog.json`: new NET-65, GD-60, UX-64, ART-43; edited NET-18, UX-11, UX-14, ART-17, ART-41, GD-37. None proposed here. |
| **Gate** | `python tools/validate_content.py`, `python -m pytest tools/tests`, `python tools/check_deps.py`, `python tools/gen_module_api.py --check`, `python tools/locale/check_locale.py` green. |

## Decisions for the owner

1. **A-177-a: possess duration (answered; the default variant stands).** You approved the cameras ("It's good") and
   the relayed answer (comment 7482787236) records that the PR's default variant stands, so possess is 0.5 s fixed, the
   flag is false and 01 is unchanged. Nothing is needed from you. The Architect's recommendation from the ruling stands
   as an option only: the stretch (0.5 s nominal, up to 0.8 s when the view turns more than about 115 deg) is one flag
   and one 01 amendment-log row if you ever ask for it. Default if nothing more is said: as applied now.
2. **A-177-b: GD-60 chase distances** (scout 23, lancer 47, hauler 47, bomber 58 m, provisional until UX-59).
   Recommendation: accept. Default if silent: applied.
3. **A-178: pilot-block `TOWING` bit with `PROTOCOL_VERSION` 4** (NET-65). No shipped client exists, so the bump costs
   nothing. Recommendation: accept. Default if silent: accepted.
4. **A-179: no wreck fall simulation in v1** (surface snap in the sim, eased by the view). Recommendation: accept.
   Default if silent: accepted.
5. **ART-41: run the VFX frame-time measurement once on the PC-mid machine after ART-43** (PR #250 ruling).
   Recommendation: yes. Default if silent: the row stays open and report-only until the QA-01 device pass (M6).
