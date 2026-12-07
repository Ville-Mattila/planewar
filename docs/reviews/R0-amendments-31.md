# R0 amendments 31: the C-06 re-rule after the AI-56 re-measure, and two rulings given on task PRs (PM-10; AI-56 PR #244, GD-42 PR #242, TA-54 PR #243)

| Field | Value |
|---|---|
| **Register id** | R0 Part B, subsection B.37 (append-only): A-173, A-174, A-175, A-176 added 2026-12-07. Parts B.1-B.36 are unchanged except trailing pointers on B.21 A-109 and A-110 (A-175), B.25 A-128 and B.27 A-139 (A-174), and one corrected clause in B.36 A-172. No ADR is amended; no enumeration, signature, `deps.json` edge or named type, autoload, addon or thread change. |
| **Status** | A-173 (PR #243, d. 2026-12-01) and A-175 (PR #242, d. 2026-12-01) were given on the task PRs and merged with them; this batch is their record. **A-174 is decided here and needs a backlog patch** (one new task, one edited) that the owner approves before it lands. |
| **Raised by** | PM-10: the AI-56 (PR #244) Opus review's contract question, comment 7317832542; the GD-42 (PR #242) amended Architect ruling, comment 7316833379; the TA-54 (PR #243) Architect ruling, comment 7317482424; the AI-57 (PR #246) review nit on the A-172 wording. |
| **Decided by** | Architect (Fable), 10 s4.1 and s4.3; owner defaults marked OWNER in the rows. |
| **Size** (10 s4.1) | A-173: appends (`read_slope_faces`, P11), an acceptance restated. A-174: a test-rig setup and two backlog edits; no shipped value, key or rule. A-175: one ratified clause replaced (A-109 / 03 s6.1), one bound dropped (A-110). This PR: three register rows, four pointers, one corrected clause; 02 s10.4 / s18.3, 03 s6.1, 10 s4.1 and the revision logs of 02, 03, 06, 09, 10; the 09 / 06 mirror of `backlog.json` bb2ba94. No `godot/**`, no `tools/**`, no `backlog.json`. |

Reading order: the B.37 rows in `docs/reviews/R0-resolution-register.md` are the binding text; this file is the why, the
probe figures and the backlog patch.

## A-174 C-06 measures the autopilot's retreat; hold the Bomber, withdraw the spread lever

**Context.** A-139 (amendments 21) read GD-26's "one Flak 0 / 50 release, two Flak 49 / 50 die" as Flak lethality: "the
straight-line intercept at `spread_deg` 0.5 hits every salvo, 30 DPS, 300 HP in 10 s of a 12.4 s run", and gave GD-34 a
`flak_gun.spread_deg` sweep (0.8-1.6, owner default 1.2 deg) as the lever. GD-58 then split the deaths (all after the
abort), AI-53 Q3 traced them to the old no-pad LOITER, and AI-56 fixed the LOITER and re-measured (PR #244, CI and the
reviewer's Windows run agree):

| Leg (50 seeds, 600 m pinned) | released | killed inbound | killed after abort | alive at 140 s | aborted |
|---|---|---|---|---|---|
| one Flak | 0 | 0 | 3 | 47 | 50 |
| two Flak | 0 | 0 | 0 | 50 | 50 |

Both A-128 floors are 0. The PR and its review attribute the aborts to `AttackRun.abort_on_hit` and ask for a re-rule.

**What was measured for this ruling.** A scratch probe on the shipped rig (`C06Rig`), shipped data, 50 seeds per leg,
Godot 4.7.2 headless on the Windows dev box. The file was deleted after the run and is not a CI record; GD-59 reproduces
every figure before a floor moves.

| Probe | one Flak | two Flak |
|---|---|---|
| P1 shipped rules: step the abort came from, `hp01` at the abort, distance to the Refinery | all 50 runs start in RUN_IN (R2), 0 abort from ROUTE (R1); `hp01` 0.400 in 50 / 50; 1,099-1,107 m; tick 617-620 | all 50 start in R2; `hp01` 0.400 in 50 / 50; 1,436-1,467 m; tick 433-448 |
| P2 `attack_run.abort_hp01` pinned to 0 | 0 released, 0 dead, 50 alive | 0 released, 0 dead, 50 alive |
| P3 `abort_hp01` and the `rtb.hp01` floor pinned to 0 | 50 released, 0 dead; 8 shells spent, 240 damage (`hp01` 0.20) in every seed; release at tick 750-752 | 0 released, 50 killed inbound at tick 535-546; 12 shells spent in every seed |

**Findings.**

1. `abort_on_hit` is not the rule. It acts in R1 only (`attack_run.gd` ROUTE branch). The rig starts the Bomber 2,200 m
   out, inside `ip_dist_m` 2,500 and on the nose, so the 05 s2.5 continue rule puts every run straight into R2. The abort
   is 05 s6.3's "Abort (to R4): HP < 50 % during R2" (`attack_run.abort_hp01` 0.5): six hits, `hp01` 0.40.
2. Behind it stands a second rule. With the R2 abort lifted, the 05 s6 common RTB rule (`rtb.hp01` 0.4) replaces the
   ATTACK order with RETURN (P2: nobody releases, nobody dies).
3. Neither A-139 number was lethality. An autopilot Bomber cannot "die before release" at 600 m except after it has
   turned away, and it cannot release once it has taken 150 damage. A spread sweep moves how early the retreat comes, not
   which half of the band is met.
4. With the Bomber held on its run the 02 band is met by the shipped data (P3): 100 % release against one Flak, 100 %
   killed inbound against two.
5. 02 s10.4's arithmetic is not what the sim does: the row assumes 12.4 s under fire and about 6 hits of 12 shells; the
   probe shows 8 shells from one Flak before the release, all hits. The outcomes of both rows hold. The one-Flak margin is
   one salvo (60 HP) with no seed variance. Two Flak need 10 hits; if two fire about 16 shells before the release (2 x 8,
   an inference, not measured: the leg ends at the kill), a spread near "~50 % hits" puts that leg at risk. The owner
   default of 1.2 deg was derived from the "~50 % hits" sentence, so it is withdrawn with the lever.

**Decision.**

- A-139's cause clause is withdrawn. Its setup stands and gains one pin: on the pinned 600 m legs the rig also sets the
  Bomber's `attack_run.abort_hp01` and `rtb.hp01` to 0. Ground: 02 s18.3 says "Bomber *held* at 600 m" and the 02 s10.4
  rows are damage against 300 HP with no retreat; A-138 already ruled that C-06 is that anchor's test and that its 600 m
  is a scenario setup pinning brain parameters. This is the same kind of pin, not a third position.
- Nothing shipped changes: no def value, no key, no brain rule. Both hull rules stay canonical in play (05 s6, s6.3).
  The shipped behaviour stays under test as a control (the PR #244 split with the hull rules as shipped).
- The `spread_deg` lever, its release from the +-15 % latitude and the owner default 1.2 deg are withdrawn. C-06 becomes
  a gate on GD-34's other changes instead of its target.
- A new task, GD-59, makes the rig change and restores the floors; GD-34's C-06 clause is replaced. Patch below.

**Alternatives not taken.** (a) Lower or delete `abort_hp01` / `rtb.hp01` in shipped data: it makes the autopilot fly a
half-dead Bomber into a Flak to satisfy a scenario, against P1 and 05's "never stupid". (b) Redefine the band over
aborted runs ("turns back in >= x %"): it would test 05 s6.3, which SC tests own, and leave 02 s10.4's lethality anchor
untested; A-139 also declined to amend the band. (c) Keep the sweep: finding 3. (d) Count deaths after the abort as
"dies before release": GD-58 separated them on purpose.

**Design note for the owner (no change proposed).** In play a lone known Flak is flown under (Deck band, A-138). Where
the Bomber is inside a Flak's band (mixed defence with an Autocannon, an unseen Flak), the autopilot turns back at half
hull, about six shells in: an unescorted autopilot Bomber does not bomb through a Flak, a human pilot can. That is 05
s6.3 as written and is what makes the Flak a deterrent rather than a kill; it is listed as decision 3.

**Backlog patch (for the orchestrator; needs the owner's approval; this PR does not touch `backlog.json`).** How to apply
the GD-34 op: `acceptance_append_replace` **overwrites** GD-34's whole `acceptance_append` field with the string given
(the amendments 20 / 21 meaning; it is not concatenated, so the A-139 lever text is gone afterwards); `note_replace`
overwrites GD-34's `note` the same way; `depends_on_add` appends. GD-34's `acceptance` field is not touched.

```json
[
  {"op": "add", "task": {"id": "GD-59", "title": "test/sim: C-06 holds the Bomber on its run (the rig pins attack_run.abort_hp01 and rtb.hp01 to 0 on the pinned 600 m legs) and restores the 60 / 80 floors (R0 B.37 A-174)", "lane": "test", "tier": "Sonnet", "size_days": 0.5, "depends_on": ["AI-56"], "milestone": "M3", "acceptance": "C06Rig builds the Bomber brain of the pinned 600 m legs from a copy of the ap_bomber record with attack_run.abort_hp01 0 and rtb.hp01 0, set on the driver with set_brain after Ai14Kit.make_driver (rtb.hp01 is copied into LandingPilot's private table when the brain is built, so a built brain cannot be pinned; test side only: no godot/src change, no private member access, no shipped def change; if that cannot be done write BLOCKED); the C-06c shipped-band leg keeps the shipped record; preconditions as today plus: no pinned-leg run sets AttackRun.F_ABORTED and every one starts in RUN_IN; a 10-seed control per Flak count with the 600 m bands pinned and the hull rules as shipped asserts every run aborts in R2 with hp01 < abort_hp01 and none releases, pinned under measured.shipped_hull_rules; the PR opens with the CI split of both held legs (released / killed inbound / neither), shells spent and hp01 at release, next to the A-174 probe (one Flak 50 / 0 / 0, 8 shells, hp01 0.20; two Flak 0 / 50 / 0, 12 shells); band met in CI: one_flak_survive_min 60, two_flak_die_min 80, band_open removed, measured, _doc and split_doc current, and the 02 s18.3 C-06 row carries the CI figures and the two 02 s10.4 Flak rows have their arithmetic ('12.4 s under fire', '~50 % hits') rewritten from them with the outcomes unchanged (docs, Architect ack in A-174; GD-59 owns that wording); band missed in CI: floors by the A-128 rule, band_open GD-34, numbers in the PR body; determinism and second-Flak-never-helps tests stay green; the C tests stay inside the hosted time the owner accepted (report the delta); Opus review", "docs": ["docs/reviews/R0-amendments-31.md A-174", "R0 B.27 A-138 A-139", "02 s18.3", "02 s10.4", "05 s6.3", "godot/test/sim/balance/c06_rig.gd"], "status": "todo"}},
  {"op": "edit", "id": "GD-34", "depends_on_add": ["GD-59"], "acceptance_append_replace": "; R0 B.37 A-174 (replaces the B.27 A-139 lever text): C-06 is closed by GD-59 with the Bomber held on its run; GD-34 does not sweep flak_gun.spread_deg for C-06, the 1.2 deg default is withdrawn and spread_deg is back inside the +-15 % anchor latitude; C-06 at floors 60 / 80 is a gate on every Flak or Bomber number GD-34 moves for a BAL band (flak_gun spread_deg / salvo / reload_s, flak_shell fuse_delay_s, Bomber hp / v_cruise): re-run it and quote both legs' split, shells spent and hp01 at release in the PR (the one-Flak leg passes with one salvo of margin; the two-Flak leg needs 10 hits before the release point); flak damage 30, blast_radius_m 25, speed_mps 300 and range_m 1,500 do not move (01-fixed, 02 s4.1); GD-59 owns the wording of the two 02 s10.4 Flak rows: edit them only if a Flak or Bomber number moved, with the re-measured shells and damage and without changing their outcomes; re-check BAL-12 and the Flak columns of 02 s10.1 only if a Flak number moved; if GD-59 closed with a floor below 60 / 80, GD-34 owns the band by A-139's lever order read with A-174's cause, or files the design change as a contract question; C-08 is not GD-34's (AI-46, A-140)", "note_replace": "R0 B.25 A-128: owns the C-06 band only if GD-59 closes with a floor below 60 / 80. R0 B.37 A-174: the C-06 legs measured the autopilot's hull abort (05 s6.3, abort_hp01 0.5 in R2), not Flak lethality; held Bomber probe meets the band with shipped data; the spread lever of A-139 is withdrawn; C-06 is a gate, GD-59 restores the floors."}
]
```

GD-59 is Sonnet because the rig, the band file and the split already exist (GD-26, GD-58) and the ruling fixes the
setup; Opus reviews it (a balance rig, 10 s3). If the owner declines the pins (decision 1), GD-59 is not created and C-06
stays at floors 0 / 0 with `band_open` until the band is re-worded.

## A-175 The structure body is one footprint column (GD-42, PR #242)

**Context.** A-110 defined a puck with the lower bound `-(r + 0.5) <= alt`, while A-109, A-146 and 03 s6.1 kept "below
the pad plane the sphere-sphere test applies". Read literally the puck removes every below-deck RAM (an enemy flies
through a foundation); the sphere reaches `r` beyond the footprint and rams a ship in the open air beside it.

**Decision** (the amended ruling comment on PR #242; the first ruling comment there is superseded). RAM iff pad-frame
offset `<= radius[o]` and `alt <= height_m + r`, every team, no lower face. Below the deck this is the 07 s4.2
`Foundation`; terrain is a heightfield (ADR-04), so there is no air under a footprint and terrain collision is the
floor. The owner's intent, stated 2026-12-01 and relayed by the orchestrator: "a ship should be able to fly below
structures, as long as it doesn't hit the structures themselves and there really is a gap big enough to fly through."
The pad-friendly block (A-109 half-space, A-146, A-158) and A-87 are unchanged; projectile test 8 keeps the sphere.

**Evidence.** Landed in PR #242: `sim/MODULE.md` Collision line carries the ruled text; the four named tests of the row
exist in `godot/test/unit/sim/test_collision.gd` (checked here); one compare fewer per candidate than the puck.

**What this PR adds for it.** The register row and the pointers on A-109 and A-110; 03 s6.1 (the one sentence and the
closing GD-42 clause), which the `sim` lane could not edit. Older amendment files that say "footprint puck" are not
edited; read "column".

**Residual.** `radius[o]` is the footprint half-diagonal, so the circle over-reaches a rectangular footprint at mid-edge
(about 15 m for the Core, about 18 m on the Shipyard's short side). An oriented-rectangle body is a contract change
(half-extents and yaw into `Collision`). Decision 4.

## A-173 TA-54: baked slopes, the restated acceptance, TA-76 (PR #243)

**Context and decision** are the ruling comment on PR #243, which carried the full row text; the register row condenses
it. In short: the "<= 0.2 s" in TA-54's row was an estimate made in amendments 04 and the measurements contradict it
(TA-20 s3; the review's 2.92 s baked against 7.59 s sampled, cradle, both masks, loaded dev box), so the acceptance is
the structural claim (no texel sampled, bytes identical) with the times reported through `PerfGate`; `read_faces` keeps
its signature and `read_slope_faces` is appended; P11 is ratified; region labels are TA-76, measure-first behind TA-42.

**Evidence.** Landed in PR #243: `sim/pathing/MODULE.md` has `read_slope_faces` and P11 (checked here); 03 s8.3 has the
`pslope.u8` row and the pairing sentence; `backlog.json` already carries the restated TA-54 acceptance and TA-76.

**What this PR adds for it.** The register row only. The 0.2 s figure now lives in TA-76 as a figure to confirm or
re-price at PM-01 from the pinned-runner number; it is not a budget row.

## A-176 The DOCK hook when auto-dock is off (UX-07, PR #249)

**Context.** 06 s3.6 sends the DOCK bit only if `profile.auto_dock`, and UX-07 implements that. A-108 / A-164 made DOCK
also the wreck hook of a possessed ship with a free tow slot. Pointer defaults to RAW with auto-dock off, so a default
keyboard / mouse pilot could never hook. The PR #249 ruling accepted the strip for that PR, created UX-63 and left one
question for this batch: 06 s3.6 ends "The server ignores DOCK from Raw players in ranked (04)"; does that exempt the hook?

**Decision.** The bit is sent when `profile.auto_dock` or while a hook is available (`AssistContext.hook_available`,
UX-63). The hook is the pilot's own press reaching a sim action, not an assist under P-4.

**The server sentence.** Checked here: 04 contains no rule that drops DOCK for any player; its only DOCK texts are the
`buttons` bit, the A-44 decay (DOCK cleared on a reused input), the auto-dock prediction and the `TETHERED` events. The
`INPUT` message carries no assist tier and no backlog task builds a filter. The sentence in 06 cites a rule that was
never written. In v1 the ranked lock is the client's `AssistProfile` only, so there is nothing to exempt and the hook
works in every queue. This resolves the two docs by what 04 and R0 say; no server rule is invented. If a server-side lock
is built with the ranked ladder (V11-07), it skips `Assist.auto_dock` for the player and leaves the bit alone, as
`AssistStep` already does for a claimed or spent press (A-164).

**Residual.** With a hook available and auto-dock off, a held DOCK whose hook fails in step 10 is an auto-dock request
on the following ticks if a free pad is within 150 m. Harmless outside ranked; in ranked it is what the later
server-side skip closes. No ranked queue exists yet.

**Patch for the orchestrator (append; UX-63 already asks for "the sentence" in 06 s3.6):**

```json
[
  {"op": "edit", "id": "UX-63", "acceptance_append": "; R0 B.37 A-176: the 06 s3.6 Auto-dock row reads 'DOCK bit is sent if profile.auto_dock, or while a wreck hook is available (a possessed ship with a free tow slot and a free wreck within salvage_hook_m; R0 A-108, not an assist)' and its last sentence 'The server ignores DOCK from Raw players in ranked (04)' is replaced by 'In ranked the client profile forces the tier default; the server does not filter DOCK in v1 (R0 A-176)'"}
]
```

## A-172 wording (AI-57 review nit, PR #246)

The row said `DartParams` keeps the `v_cruise` fallback "for an autopilot with no `guidance` block". The code tests the
key (`dart_params.gd`: `g.has("hold_orbit_speed_mps")`), so the fallback also applies when the key is absent inside a
block, which is the old-save / fixture case AI-57's comments name. The clause is corrected in place with a dated note.
The decision does not change: the schema still requires the key in shipped content.

## 10 s4.1

No rule text changes. The on-PR ruling paragraph now cites A-173 and A-175 as further uses, and the revision log records
their limits: the commit-order waiver of PR #243 is not precedent; a defaulted parameter is a signature change; A-175
replaced a ratified clause on a relayed owner intent, which decision 2 asks the owner to confirm.

## Mirror of `backlog.json` bb2ba94 (orchestrator add-on)

09 s2.3 and the 06 backlog table: UX-02 depends on TA-23, TA-24, UX-10 (TA-25 edge removed; constants provisional until
UX-59); 09 gains rows for NET-64, UX-59, UX-60 and (after the PR #249 ruling) UX-61, UX-62, UX-63, copied from `backlog.json`
and placed in milestone / id order; NET-08's row points at NET-64; the NET-08 and GD-34 dependency cells catch up. Not an R0
row: no contract changes.

**Not in this batch.** The C-08 hit rate (31 % against 02 s11.2's 12-18 % goal, flagged since AI-46) has no owning task.
05 s6.4 says the Bomber aborts in R1 "under fighter attack" while `abort_on_hit` acts on any damage in R1; no test
depends on the difference and nobody has asked, so it is noted and not ruled. 05 s6.3's sentence on what C-06 pins is
updated when GD-59 lands.

| Field | Value |
|---|---|
| **Affected MODULE.md files** | None in this PR. `sim/MODULE.md` Collision (PR #242, done); `sim/pathing/MODULE.md` (PR #243, done). |
| **Affected docs** | R0 B.37 (new), pointers on A-109, A-110, A-128, A-139, the A-172 clause; 02 s10.4, s18.3 C-06 / C-08 and revision log; 03 s6.1 and revision log; 10 s4.1 and revision log; 09 s2.3 (UX-02, NET-08, GD-34 rows; NET-64, UX-59, UX-60 added) and revision log; 06 backlog table (UX-02) and revision log. |
| **Affected tasks** | New GD-59 (proposed). GD-34: `acceptance_append` replaced (`acceptance_append_replace`), `depends_on` += GD-59, `note` replaced. UX-63: one `acceptance_append` (A-176). UX-61, UX-62, UX-63, TA-54, TA-76, GD-42, UX-02, NET-64, UX-59, UX-60: already in `backlog.json`. |
| **Gate** | `python tools/validate_content.py`, `python -m pytest tools/tests`, `python tools/check_deps.py`, `python tools/gen_module_api.py --check`, `python tools/locale/check_locale.py` green. |

## Decisions for the owner

1. **A-174: "held" in C-06 means the scenario pins the Bomber's two hull rules off, as it pins the bands; GD-59 is
   created and GD-34's C-06 clause is replaced (patch above).** Alternative: re-word the 02 band to describe the retreat.
   Recommendation: accept; the shipped data then meets the band as 02 s10.4 intends. Default if silent: accepted, the
   patch lands.
2. **A-174: the `flak_gun.spread_deg` default of 1.2 deg (A-139) is withdrawn; the spread stays 0.5** unless GD-34 moves
   it for a BAL band with C-06 green. Recommendation: accept. Default if silent: withdrawn.
3. **The autopilot Bomber turns back at half hull inside a Flak's band (05 s6.3, s6); no change.** Alternative: a lower
   `abort_hp01` for the Bomber, a content change with its own measurement. Recommendation: no change before the M3
   playtest. Default if silent: no change.
4. **A-175: confirm the footprint column as the ruling of your 2026-12-01 intent, and decide the oriented-rectangle
   follow-up** (sim, Opus, 0.5 d, M4). Recommendation: confirm; do not create the task until a playtest shows the
   mid-edge over-reach matters. Default if silent: confirmed; not created.
5. **A-176: UX-63 is scheduled; no server-side DOCK filter in v1; a later one skips auto-dock and keeps the bit.**
   Alternative: Raw pilots hook only by a TOW order. Recommendation: accept. Default if silent: accepted.
6. **A-173 needs nothing further**: its three defaults (restated acceptance, TA-76 measure-first, the one
   `export_presets.cfg` edit) were applied on 2026-12-01.
