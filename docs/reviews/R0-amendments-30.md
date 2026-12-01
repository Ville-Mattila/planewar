# R0 amendments 30: two rulings given on task PRs in the 1 Dec run (PM-09; AI-52 PR #229, CONTENT-8 PR #234)

| Field | Value |
|---|---|
| **Register id** | R0 Part B, subsection B.36 (append-only): A-171, A-172 added 2026-12-01. Parts B.1-B.35 are unchanged except two key counts (B.1 `autopilots.json` and the B.17 A-93 row say `guidance` has 9 keys and point at A-172). No ADR is amended; no enumeration, signature, `deps.json` edge or named type, autoload, addon or thread change. |
| **Status** | Both rulings were given and merged before this file: A-171 on PR #229 (2b12c90), A-172 on PR #234 (b528e2d). This batch is the record. A-172's required key was confirmed by the owner 2026-12-01; A-171's uncovered case and the 10 s4.1 clause carry their defaults until the owner rules. |
| **Raised by** | PM-09: the AI-52 (PR #229) Opus review item 1, ruling comment 7302326782; the AI-53 (PR #226) Architect ruling F1, implemented by CONTENT-8 (PR #234), ack comment 7303062479 and Opus review comment 7303302341 finding 6. |
| **Decided by** | Architect (Fable), 10 s4.1 and s4.3; owner for the required key. |
| **Size** (10 s4.1) | A-171: invariant text (`commander` OB1), no Public API. A-172: one required def key, a Change. This PR: two register rows, two key-count pointers, one schema `description` string, one 10 s4.1 clause and revision-log row, one 05 revision-log row and one clause in 05 s7.3. No `godot/src/**`, no `godot/test/**`, no def value, no `backlog.json`. |

Reading order: the B.36 rows in `docs/reviews/R0-resolution-register.md` are the binding text; this file is the why. The ids
differ from the ones the PR #229 comment names: it reserved "A-170 / B.35" before PM-08 took them for the `SimView` split, so
the AI-52 row is A-171 and the batch is B.36. The row text is otherwise the comment's.

## A-171 A costed command accepted earlier in the same think

**Context.** A-169 made `affordable` = `stockpile(team) - team_owed(team)`. `CommanderHost` reads both once in `bind_think`;
`OpeningBook.think` goes on after a DONE step, up to `cmds_per_think` (2 / 3 / 5 / 8 by tier). An ACCEPTED `build` or `produce`
waits in the intake (`sim/world/command_intake.gd`) until step 1 of the next tick, so `team_owed` does not contain it in the
think that issued it, and a second costed step closed DONE against the same Ore.

**Decision.** The host deducts: after a `build` or `produce` the sink answers ACCEPTED, `CommanderHost` subtracts
`_cost_ore[def] * n` and `_cost_ice[def] * n` (n = 1 for `build`, the submitted count for `produce`) from the think's cached
amounts. Limits, binding:

1. One think only. `bind_think` overwrites the cache; nothing is carried over, serialized, or read back from the sim.
2. Only on ACCEPTED and only for `build` / `produce`. A refused command and `order` / `raid` / `set_replenish` deduct nothing.
3. The price is the one `bind_doctrine` bound and `affordable` has just compared. No new def key, no float literal.
4. Private state only: no change to `BookHost`, `CommanderHost` public symbols, `SimView`, `sim/**` or `deps.json`.
5. `ore>=X` / `ice>=X` stay on-hand amounts.

**Why this is not the sum A-169 forbids.** A-169 keeps `sim_ai` from re-deriving what the sim owes for sites and queue items,
because `SimView` cannot tell a QUEUED site from an ASSEMBLING one and `production_queue` carries no queuer. A command still
in the intake is neither: the sim has no state for it, so there is nothing of the sim's to duplicate.

**Alternatives not taken.** (b) One costed command per think: `cmds_per_think` is tier data and CB2's difficulty lever; a cap
of 1 changes every tier's opening pace and the SC-40 / SC-41 timings with no measurement behind it. (c) A reservation at
intake, or `team_owed` counting pending commands: a `sim` change to a B.5 accessor GD-57 had just shipped, for a window only
the issuer can see.

**Not closed, by decision.** A command another slot submits on the same tick (a second Commander bot of the team whose
stagger coincides, or a human teammate). The shared host is rebound per slot, so limit 1 drops the deduction. That is the
pre-A-169 behaviour for one tick; the sim charges at B7 / P2, so no Ore is spent twice, and the next think reads `team_owed`.

**Evidence.** Landed in PR #229: `sim_ai/commander/MODULE.md` OB1 carries the ruled text;
`godot/test/unit/sim_ai/commander/test_affordable_owed_book.gd` holds the cases the ruling asked for (same-think PENDING on
a real `SimWorld`, two-of-three, no carry-over after `bind_think`, a refused `build`, an Ice-decided `produce` with n > 1).

## A-172 `guidance.hold_orbit_speed_mps` is required when the block is present

**Context.** AI-53 fixed a 63 m error of the HOLD / GUARD orbit by flying it at a per-class speed and appended the key as
optional (absent = the ship's `v_cruise`). B.17 A-93 says every `guidance` key is required when the block is present; an
optional key lets an `ap_dart` lose it in an edit and reopen the error with every check green.

**Decision (OWNER, confirmed 2026-12-01).** `guidance` has 9 keys: the 8 of A-93 plus `hold_orbit_speed_mps` (number, > 0,
<= 400). All 9 are required when the block is present; `additionalProperties: false` stays; where the block itself is
required is unchanged (A-93). Values are unchanged data: Dart 70, Lancer 80, Bomber 70, Scout 80. The key's home is
`autopilots.json`; `order_rules.json` keeps `hold_orbit_radius_m` (one home per number, A-86). `DartParams` keeps the
`v_cruise` fallback for an autopilot with no `guidance` block.

**Evidence.** PR #234: every schema-validated `guidance` block (4 shipped, 4 canonical fixture, `ai13` 1, `ai14` 4, the 05
s4.4 example) already carried the key, so no value and no `content_hash` input changed; negative case
`ap_dart_missing_hold_orbit_speed` fails on the old schema. Checked here: the schema's `guidance` has 9 properties, 9 required.

**What this PR adds for it.** B.1 and the A-93 row say 9 keys (review finding 6); the schema `description` cites "R0 B.36
A-172" instead of "the next amendments batch". Left to **AI-57** (filed, sim_ai, Haiku, 0.1 d): the "optional" comments in
`sim_ai/brains/MODULE.md`, `dart_params.gd` and `test_ai53_contract.gd`, the stale last sentence of the 05 s4.4 paragraph and
the 05 s3.2 MOVE row. Older amendment files that say "8 keys" are not edited; the row says read 9.

## 10 s4.1: a ruling given on the task's own PR

Both rulings were posted as an Architect comment on the PR that raised the question, landed in that PR, and reserved a
register row for this batch. 10 s4.1 only described the `contract/<lane>-<short>` branch. The clause added after the 4.1
table states the path that was used and its limits (narrowed in the PR #240 review): invariant text that tightens or
clarifies (A-171 tightens OB1: fewer steps are due); a weakened invariant or a new required def key only once the owner has
confirmed it in the comment's thread (A-172); contract tests in an earlier commit of the same PR (ADR-14, as the #229 ruling
required); every other Change item (signature, `deps.json` edge, allowlist entry, tier-value table) still takes the
`contract/` branch. The clause grants the Architect nothing the 4.1 table gives the owner.

## Correction to `R0-amendments-29.md` (TA-74, PR #237)

"Alternatives not taken (a)" of amendments 29 said that moving the four view files would edit every
`res://src/sim/*_view.gd` path. TA-74 counted 0 such references under `godot/` (checked here: none in `godot/src`,
`godot/test` or `tools`; the classes resolve by `class_name`). The sentence is corrected in place with a dated note. The
cost of the alternative is a `git mv` of 4 `.gd` and 4 `.uid` files plus path comments; A-170 and its register row do not change.

**Not in this batch.** The A-139 cause-clause correction from the GD-58 ack waits for AI-56's re-measure.

| Field | Value |
|---|---|
| **Affected MODULE.md files** | None in this PR. `sim_ai/commander/MODULE.md` OB1 (PR #229, done); `sim_ai/brains/MODULE.md` comment (AI-57). |
| **Affected docs** | R0 B.36 (new), B.1 and B.17 A-93 key counts; 10 s4.1 and revision log; 05 s7.3 (`affordable` grammar entry) and revision log; `R0-amendments-29.md` (one sentence corrected). |
| **Affected tools** | `tools/schemas/autopilots.schema.json` (one `description` string; no keyword changes). |
| **Affected tasks** | None changes acceptance or size. AI-57 cites "R0 A-172", which now exists. No backlog patch. |
| **Gate** | `python tools/validate_content.py`, `python -m pytest tools/tests`, `python tools/check_deps.py`, `python tools/gen_module_api.py --check`, `python tools/locale/check_locale.py` green. |

## Decisions for the owner

1. **A-171: same-tick commands of another slot of the team stay uncovered in v1.** Alternative: a sim-side reservation at
   intake (about 0.5 d in `sim`, a B.5 change). Recommendation: accept. Default if silent: accepted; reopened only by an M3
   playtest finding.
2. **10 s4.1 clause: an Architect ruling may land in the task's own PR** when it is invariant text that tightens or
   clarifies, or a weakened invariant or new required def key the owner has confirmed in the thread; contract tests in an
   earlier commit; every other Change item keeps the `contract/` branch; the row enters R0 in the next PM batch. Alternative: every Change opens a `contract/` branch first, as 4.1
   read before. Recommendation: keep the clause; it is what PR #229 and #234 did. Default if silent: keep.
3. **A-172 needs nothing further**; recorded as confirmed 2026-12-01.
