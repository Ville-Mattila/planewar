# R0 amendments 29: `sim/MODULE.md` at the cap; the `SimView` block moves to `sim/view/MODULE.md` (PM-08; GD-57 PR #220 Opus review)

| Field | Value |
|---|---|
| **Register id** | R0 Part B, subsection B.35 (append-only): A-170 added 2026-12-01. Parts B.1-B.34 are unchanged. No ADR is amended; no enumeration, signature, invariant, `deps.json` edge or named type, autoload, addon or thread change. |
| **Status** | Decided by the Architect 2026-12-01. The tool directive (decision 1 below) is an OWNER item and carries its default until the owner rules. |
| **Raised by** | PM-08: the "Contract questions for the Architect" of the GD-57 (PR #220) Opus review, comment 7271420426. |
| **Decided by** | Architect (Fable), 10 s4.1 and s4.3. |
| **Size** (10 s4.1) | Relocation of 53 contract lines, verbatim; one register row; one 10 s4 clause and revision-log row; one directive in `tools/gen_module_api.py` with two tests in `tools/tests/test_gen_module_api.py`. No `godot/src/**/*.gd`, no `godot/test/**`, no schema, no def, no `backlog.json`. |

Reading order: the B.35 row in `docs/reviews/R0-resolution-register.md` is the binding text; this file is the why.

## A-170 The `SimView` block moves to `godot/src/sim/view/MODULE.md`

**Context.** GD-57 appended `SimView.team_owed` by merging it into an existing line; `sim/MODULE.md` was 300 / 300 before and
after. B.9 A-21 and B.10 A-47 already rule that the register and the signatures are never compressed and that the file is
relieved by moving a subsystem's API into `godot/src/sim/<subsystem>/MODULE.md`. Seventeen subsystems have done so. What is left
in the parent is the API of the files that sit in `godot/src/sim/` itself.

**Evidence.** Line counts on `main` at 4f3ebfc: "Public API" 188 lines, of which `SimView` + `LocalSimView` + `TeamStateView` +
`PlayerStateView` are 53; "Enumerations" 18; tick order and motion rules 20; "Invariants" 20; "Test entry points" 13. Recent
`SimView` appends were merged into existing lines of that block for want of room (A-152 `barrel_elevation`, GD-46
`boost_cooldown01`, GD-41 `wreck_ore`, A-169 `team_owed`). How the tools find the text:

- `tools/gen_module_api.py` treats every `MODULE.md` under `godot/src/` as a module and compares its "Public API" fences with
  the `.gd` files under that file's directory, minus directories that have their own `MODULE.md`. A nested file therefore
  could not document a file of its parent directory: the nested file reported GMA-1 and the parent GMA-4.
- `check_deps.py` D10 reads "Test entry points" of `godot/src/<module>/MODULE.md` only (top level); the parent's section is
  untouched, so D10 sees what it saw before.
- `godot/test/unit/net/test_protocol.gd` and `godot/test/unit/sim/test_enums.gd` read the "Enumerations" bullets of
  `res://src/sim/MODULE.md`. No test reads its "Public API" block.

**Decision.**

1. The 53 lines move verbatim into the "Public API" fence of a new `godot/src/sim/view/MODULE.md`; `sim/MODULE.md` keeps a
   one-line pointer at the same place and names `sim/view/` in its subsystem list. Parent 248 / 300, new file 93 / 300.
2. The four `.gd` files stay where they are. The new file carries `# owns: godot/src/sim/sim_view.gd, ...` in its fence;
   `gen_module_api.py --check` compares those files with the nested file and drops them from the parent's comparison. A
   claim that is not a `.gd` file directly in a parent module directory is GMA-5 and cedes nothing.
3. The "Enumerations" block does not move (A-21 stands: its bullet format is parsed; moving it would change two contract
   tests). The tick order and S1-S18 do not move either: 40 files under `godot/src` and `godot/test` cite `sim/MODULE.md` by name,
   mostly for a step or an S-rule.
4. Older Part B rows and amendment files that say a `SimView`, `TeamStateView` or `PlayerStateView` signature is in
   `sim/MODULE.md` are read as `sim/view/MODULE.md`; they are not edited (append-only register).

**Alternatives not taken.** (a) Move the four files into `godot/src/sim/view/` so the A-21 form applies without a tool
change: it edits `godot/src/**` for a documentation limit (corrected 2026-12-01, PM-09, on TA-74's finding in PR #237: this
sentence first said the move would also edit "every `res://src/sim/*_view.gd` path"; there are none under `godot/`, the four
classes resolve by `class_name`. The real cost is a `git mv` of 4 `.gd` and 4 `.uid` files plus the path comments that name
them. The decision and owner item 1 stand: the directive is built and tested, and the move stays the owner's alternative). (b) Move only prose
(tick order, motion rules): 17 lines, and the next accessor still lands in the full block. (c) Raise the ADR-14 cap: an ADR
amendment for one file, and the cap exists so a task agent can read a contract whole.

**Consequences.** A `SimView` append now edits `sim/view/MODULE.md` (same reviewer tier, same 10 s4.1 size); 10 s4.3's row
for the `sim/MODULE.md` enum block is unchanged. The parent has 52 lines of headroom; the next relief, if one is ever needed,
is the same directive for `EntityStore` / `ProjectileStore` (12 lines) or `Kinematics` and its two state classes (12 lines).
`CLAUDE.md` names no path that moved.

| Field | Value |
|---|---|
| **Affected MODULE.md files** | `godot/src/sim/MODULE.md` (Public API: 53 lines replaced by a pointer; subsystem list), `godot/src/sim/view/MODULE.md` (new). |
| **Affected docs** | R0 Part B.35 (new, append-only); 10 s4 and revision log. |
| **Affected tools** | `tools/gen_module_api.py` (`# owns:`), `tools/tests/test_gen_module_api.py` (`test_nested_contract_owns_parent_files`, `test_owns_rejects_files_outside_a_parent_module_directory`). |
| **Affected tasks** | None changes acceptance. Open tasks whose acceptance says "append to `SimView` in `sim/MODULE.md`" append in `sim/view/MODULE.md`; the orchestrator says so in their briefs. No backlog patch. |
| **Gate** | `python tools/gen_module_api.py --check` (43 modules), `python tools/check_deps.py`, `python -m pytest tools/tests`, `test_enums.gd`, `test_protocol.gd`, `test_simview_contract.gd` green. A `float` -> `int` edit of `hp01` in the new file was tried and reverted: GMA-3 at `sim/view/MODULE.md:26`. |

## Decisions for the owner

1. **The `# owns:` directive in `gen_module_api.py`** (a tools-lane edit made by the Architect, 33 added lines and two tests, because
   the split cannot be checked without it). Alternative: revert the tool commit and move the four files into
   `godot/src/sim/view/` in a sim-lane task (0.25 d, Sonnet). Recommendation: keep the directive. Default if silent: keep.
2. **Parent at 248, not the 240 the task aimed for.** Alternative: also move the store or kinematics block now. Recommendation:
   stop here; the accessor list was the block that grew. Default: stop here.
