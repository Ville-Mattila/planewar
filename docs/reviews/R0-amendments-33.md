# R0 amendments 33: the NET-15 ruling, and two contract questions from AI-58 (PM-12; NET-15 PR #254, AI-58 PR #256)

| Field | Value |
|---|---|
| **Register id** | R0 Part B, subsection B.39 (append-only): A-180, A-181, A-182, A-183 added 2026-12-07. Parts B.1-B.38 are unchanged. No ADR is amended. **01 s9.4 is edited** (the `ServerSession` lines, amendment-log row 49). No enumeration, `deps.json` edge or named type, autoload, addon, thread or wire change. |
| **Status** | A-180 and A-181 were given on PR #254 and merged with it (2026-12-07); this batch is their record and re-rules nothing. A-182 and A-183 are ruled here: they answer the two non-blocking contract questions the PR #256 reviews left for the Architect. **This batch proposes a two-line backlog patch** (below); every patch the PR #254 ruling asked for is already in `backlog.json`. |
| **Raised by** | PM-12: the NET-15 (PR #254) Opus review, comment 7480127188, the Architect ruling, comment 7480279751, and the round-2 approval, comment 7480901703; the AI-58 (PR #256) Opus reviews, comments 7482082585 and 7482601397. |
| **Decided by** | Architect (Fable), 10 s4.1; owner defaults marked OWNER below. |
| **Size** (10 s4.1) | A-180: one superseded 01 s9.4 line and one appended function; no caller, no migration. A-181: no signature (the target is 05:106 as written); a private stopgap list. A-182: one validator rule, scheduled with AI-28. A-183: no change. This PR: four register rows; 01 s9.4 and amendment-log row 49; 04 s7 and revision log; 10 s4.1 and revision log; 09 s2.3 mirror rows. No `godot/**`, no `tools/**`, no `backlog.json`, no 03, no 05. |

Reading order: the B.39 rows in `docs/reviews/R0-resolution-register.md` are the binding text; this file is the why and
the evidence.

## A-180 `server/MODULE.md` supersedes the 01 s9.4 `ServerSession._init` line; `add_bot` stays `-> void` (PR #254)

**Context.** 01 s9.4 listed `_init(world: SimWorld, transports: Array[Transport], rules: MatchRules)` and
`add_bot(slot, difficulty) -> void`. NET-15 built `_init(sim_world, content, driver = null, defs = null)` plus
`add_transport(t)`, and returned a bool from `add_bot`. The Opus review asked which stands.

**Decision.** As the B.39 row. Two halves:

- `add_bot` went back to `-> void` in the PR. `return_value_discarded` is an error (ADR-01, `project.godot`), so a bool
  return breaks every caller written to 01 (`session.add_bot(s, d)` as a statement: NET-22, UX-39, the offline host).
  Nothing measured argued for the bool. A bad slot or unknown difficulty is a caller bug; it is logged and changes
  nothing.
- The constructor stands as built. 01:719 says the s9.4 listing is signature level and that R0 Part B supersedes it
  where they differ. The 01 form cannot be met: it predates C2-04 (the session holds the `AiDriver` so it can call
  `set_ai_hook` once, and 05 needs the driver for `set_script`), and `MatchRules` does not carry what `NetDefs` and
  `LinkLimits.from_defs` read (`ContentSet.rules`, `.match_rules`, the entity defs).

**Evidence (PR #254 at e38f3e1, review round 2).** `res://test/net/server` 57 of 57 green; the canonical scene with 8
`LocalTransport` clients: 1,270 rows, 0 MALFORMED, max packet 1,198 B, 8.85 KB/s mean.
`test_ai_runs_only_inside_step_and_add_bot_forwards_to_the_driver` asserts `spy.scheduled`, `bot_slot` and `bot_tier`
for the good call, and all three unchanged for an unknown difficulty and for an out-of-range slot. There was no caller
of either function before the PR.

**01 edit and the owner's answer.** The ruling's owner decision 1 read: "Recommendation: accept. Default if silent:
accepted; PM-12 edits 01." No explicit answer is recorded on PR #254. The edit is made on that default, under the
owner's standing delegation of 2026-12-01 (apply the Architect's stated default; bring only new directions back).
Row 49 says "OWNER default accept" in those words, as rows 46-48 do. It is one listing line and two comments; if the
owner disagrees, reverting it is a one-line change and nothing depends on it.

**04 s7.** The block is pseudocode; `server/MODULE.md` invariant S4 is the contract. Both departures are confirmed as
not contract changes and 04 s7 now points at S4:

- Events are routed after the snapshots. Channels 2 and 3 have no order between them; on channel 3 the result is
  ENTITY_META -> EVENTS -> ROSTER_REMOVE (04 s3.1, s3.6).
- The join KEYFRAME is held to the peer's first tier-C tick, at most one tier-C period (`InterestClient.c_period`, not a
  literal) after LOADED, and nothing is sent to the peer before it. The review's root cause (channel-3 traffic in that
  window) was fixed in round 2; `test_server_session_join.gd` covers join phases 0-14 with an anchored late joiner.

## A-181 `ServerSession.add_bot` forwards to `AiDriver.add_bot`; the tier table is `sim_ai` + `content`'s (PR #254)

**Context.** C2-04, 03:525 and 05:89 say `add_bot` forwards to `AiDriver.add_bot`. `AiDriver` has only
`schedule_bot(slot, tier: int)`, so the PR mapped difficulty to tier with a server constant.

**Correction of the ruling's text.** The ruling said "file created by AI-26, tier rows by AI-28". AI-58 (PR #256)
created `bot_profiles.json` after the ruling was written; the B.39 row says so and marks it. Nothing is re-ruled.

**Decision.** As the B.39 row. The target is 05:106, `AiDriver.add_bot(slot: int, profile_id: StringName) -> void`, and
`difficulty` is that profile id. The three docs are right and are not edited (the acceptance says so for 03:525 and
05:89); the function is simply not built. The table from difficulty to tier belongs to `sim_ai` and `content`
(`bot_profiles.json`). The server's list is private (`_BOT_TIERS`), a stopgap of four frozen tier names, and NET-22
deletes it.

**Consequences.** AI-28 builds `AiDriver.add_bot`; NET-22 depends on AI-28, forwards, deletes the list and schema-checks
`MatchConfig` bot difficulty. Both texts are in `backlog.json` already. `server/MODULE.md` Open items name both.

## A-182 The `bot_profiles` tier row is authoritative; `perception.<tier>` mirrors it and the validator checks (PR #256)

**Context.** AI-58 moved the AI-22 fixture values into a `perception` block of `bot_profiles.json`: rows `team`, `easy`,
`normal`, `hard`, `brutal`, each with `vision`, `ghost_memory_s`, `reaction_delay_s`. B.1 lists the same three names as
fields of the profile row (`BotProfileDef`), and AI-28 will add those rows. `bot_profiles` is `[]` today, so nothing
conflicts yet.

**Decision.** As the B.39 row. B.1 already names the home (the profile row) and A-6 already hangs the promise mirror on
it, so the row wins. The four tier rows of the block stay as a mirror, because they are shipped, read by
`PerceptionParams` / `AiSession.make`, required by the schema, and deletion is not available in v1. `validate_content.py`
gains the equality rule when AI-28 adds the rows. `perception.team` has no profile row and is unaffected.

The `opening_book` block has the same duplication in two keys (PR #265 review item 1): `cmds_per_think` [2, 3, 5, 8] is
B.1's `max_commands_per_think` 2/3/5/8 by tier, and `lock_s` 60 is B.1's `human_order_lock_s`. Both come under the same
rule: the profile row wins and the validator checks equality once the tier rows exist; `BookParams` keeps reading the
block.

**Alternatives not taken.** Delete the tier rows of the block (a removal of shipped schema keys, and a re-wire of a
tested reader for no behaviour change); make the block authoritative (contradicts B.1 and A-6).

**Evidence.** `tools/schemas/bot_profiles.schema.json`: `perception` requires all five rows; `tools/validate_content.py`
`check_profiles` already mirrors the row against its promise; `test_perception.gd` asserts `reaction_delay_s` against
`bot_promises.json`. The shipped `ghost_memory_s` (10 / 30 / 60 / 90) and `reaction_delay_s` (6 / 2 / 0.5 / 0) equal
B.1's; `vision` is own for `easy` and team for the rest (05 s7.8), which B.1 types but does not tabulate.

## A-183 `ContentSet.bot_blocks` stays an untyped `Dictionary` in v1 (PR #256)

**Context.** `ContentSet.bot_blocks` maps a block name (`perception`, `threat`, `opening_book`) to the raw JSON object.
The reviewer asked whether `content` should type it like the defs beside it.

**Decision.** As the B.39 row: acceptable, with three conditions (closed block list; read at session build only; no
further per-profile data in a block). Condition 3 names what is already there as exceptions, each an A-182 mirror: the
four tier rows of `perception`, `opening_book.cmds_per_think` and `opening_book.lock_s`. The typed objects exist in `sim_ai`, built once by
`from_dict`; `content` sits below `sim_ai` (01 s9.2) and cannot name them, so a `content` def would be a second copy.

**Evidence.** `ai_session.gd` reads the field through one helper (`_block`), at `make()` only; every failure path sets
`AiSession.last_error` (`test_ai58_nulls.gd`); `test_bot_blocks.gd` covers the loader (three blocks carried, a missing
file gives an empty dictionary, a non-object block is dropped, `ContentDB` adopts the field). Raw dictionaries already
in `content/MODULE.md`: `Def.raw`, `StructureDef.tower`, `ContentSet.slots_by_player_count`.

## Proposed backlog patch (the owner approves, the orchestrator applies; the Architect does not edit `backlog.json`)

Both are appended to the task's existing `acceptance_append` (AI-28) or added as one (AI-26). No new id, no size, tier
or dependency change.

- **AI-28** `acceptance_append` +=
  `; R0 A-182 (PM-12): the bot_profiles tier row is authoritative for vision / ghost_memory_s / reaction_delay_s / max_commands_per_think / human_order_lock_s; tools/validate_content.py check_profiles rejects a file whose perception.<tier> row differs from the bot_profiles row of the same id on any of the first three, whose opening_book.cmds_per_think[i] differs from max_commands_per_think of the row of tier i (order easy, normal, hard, brutal), or whose opening_book.lock_s differs from human_order_lock_s of any tier row, and names both paths (one failing fixture per key under tools/tests); perception.team and adjutant_* rows are not checked; PerceptionParams and BookParams keep reading the blocks`
- **AI-26** `acceptance_append`:
  `; R0 A-183 (PM-12): rosters are BotProfileDef.rosters on the bot_profiles rows (R0 B.1, A-5), typed by content; no new top-level block in bot_profiles.json and no new ContentSet.bot_blocks key`

AI-28's lane is `sim_ai+content` and its own acceptance already has it extend the validator ("validator rejects a
profile whose cadence/rate differs from its promise"), so the A-182 rule needs no extra lane grant beyond that one.

## 09 s2.3 (orchestrator item folded into this PR)

Rows added from `backlog.json` at 8db16e7 for AI-58, ART-41, ART-42, ART-43, CONTENT-10, GD-60, GD-61, UX-64, UX-65,
UX-66 and NET-65; the NET-18 and NET-22 dependency cells brought up to date. **The mirror is further behind than those
eleven rows:** `backlog.json` has 503 tasks, the table now 356 rows (147 tasks have none) and 16 older dependency cells
lag. The heading now gives the real counts and says the table lags; the note under it cites the 09 header Maintenance
row (the table is regenerated from `backlog.json`) and leaves the Authority row alone. The owner has asked for the
regeneration by script; it is DOC-08, which starts after this PR merges and replaces the heading count and the note.

## Not in this batch

- 03:525, 05:89, 05:106: unchanged, as the acceptance says. They name the right target.
- `sim_ai/MODULE.md` (`AiDriver.add_bot`): AI-28. `server/MODULE.md` (delete `_BOT_TIERS`): NET-22.
- `tools/validate_content.py` (the A-182 rule, five keys): AI-28, with the tier rows it checks.

| Field | Value |
|---|---|
| **Affected MODULE.md files** | None in this PR. `server/MODULE.md` ServerSession block, S2, S4, Open items (PR #254, done); `content/MODULE.md` `bot_blocks` (PR #256, done); `sim_ai/MODULE.md` (AI-28, todo). |
| **Affected docs** | R0 B.39 (new); 01 s9.4 and amendment-log row 49; 04 s7 and revision log; 09 s2.3 and revision log; 10 s4.1 and revision log. |
| **Affected tasks** | Already in `backlog.json`: AI-28 (A-181 append), NET-22 (A-181 append, depends on AI-28). Proposed here: AI-28 (A-182 append), AI-26 (A-183 append). |
| **Gate** | `python tools/validate_content.py`, `python -m pytest tools/tests`, `python tools/check_deps.py`, `python tools/gen_module_api.py --check`, `python tools/locale/check_locale.py` green. |

## Decisions for the owner

1. **A-180: `server/MODULE.md`'s `_init` + `add_transport` supersede 01 s9.4; 01 edited (row 49).** Recommendation:
   accept. Default if silent: accepted, and already applied in this PR on the ruling's stated default; say no and the
   01 lines are reverted (the code and `server/MODULE.md` would then need a `contract/` change, which is not
   recommended).
2. **A-181: `AiDriver.add_bot` (05:106) is the target; the tier table lives in `bot_profiles.json`; the server's private
   list goes with NET-22.** Recommendation: accept. Default if silent: accepted.
3. **A-182: the profile row wins and the validator enforces the `perception.<tier>` mirror (AI-28 append).**
   Recommendation: accept. Default if silent: accepted; the orchestrator applies the AI-28 text.
4. **A-183: `ContentSet.bot_blocks` stays untyped under the three conditions (AI-26 append).** Recommendation: accept.
   Default if silent: accepted; the orchestrator applies the AI-26 text.
5. **Regenerate 09 s2.3 from `backlog.json` by script (answered).** The owner asked for it; it is filed as DOC-08 and
   starts after this PR merges. Nothing more is needed. `00-master-plan.md` and the 10 header also print "339 tasks".
