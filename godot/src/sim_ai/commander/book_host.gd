class_name BookHost extends RefCounted
## What an `OpeningBook` needs from the bot that runs it (05 s7.3): the abstract side of the interpreter, so the book logic
## is tested without a world. Every action answers an `OpeningBook.Out`: DONE (the command was issued and accepted), WAIT
## (not now: funds, queue full, no unit free, no command left this think; try again), REJECT (the sim refused the site:
## REJECTED_PLACEMENT; `next_k` is the candidate to try next), FAIL (the step can never run: skip it). The base refuses
## everything with FAIL.

var next_k: int = 0   ## after a REJECT from `build`: the candidate index the next attempt starts at
## AI-55 (05 s7.3: the resolved site is canonical): the `build` whose resolved site `presence` and a paired `order move`
## read, set by `OpeningBook` before it calls them: the step's def, candidate index (`BookRun.cand_k`) and `issued`;
## `site_def` -1 = no build named (an unpaired `order`): the token's anchor. Per-call inputs, never run state: not S4
## bytes (CB3), so they stay out of `BookRun.serialize`.
var site_def: int = -1
var site_k: int = 0
var site_issued: int = 0
## AI-26: the fuel share (0..1) an undocked unit needs for `order` to pick it (a pole trip); 0: any. Per-call input, not S4.
var pick_fuel01: float = 0.0


## A friendly unit stands inside the presence radius of the site `tok` resolves to for `def_id` at `site_k` (02 AR-1).
func presence(_tok: SiteToken, _def_id: int) -> bool:
	return false


## The step's cost is covered by the team stockpile right now.
func affordable(_kind: int, _def_id: int, _n: int) -> bool:
	return false


## Places one `def_id` at the `k`-th candidate of `tok`; `issued` = how many of this step are already placed.
func build(_def_id: int, _tok: SiteToken, _k: int, _issued: int) -> int:
	return OpeningBook.Out.FAIL


## Queues `count` (1-5) units of `def_id` at the factory that makes them.
func produce(_def_id: int, _count: int) -> int:
	return OpeningBook.Out.FAIL


## Sets the auto-replenish target of `def_id` to `n`.
func replenish(_def_id: int, _n: int) -> int:
	return OpeningBook.Out.FAIL


## Orders the nearest free own unit of `classes` (def ids) to `kind` toward the site `tok` names (the resolved site of
## `site_def` when it is >= 0).
func order(_kind: int, _classes: PackedInt32Array, _tok: SiteToken) -> int:
	return OpeningBook.Out.FAIL


## `raid` step (military manager, AI-27): `target` / `with` as written in the book.
func raid(_target: StringName, _with: StringName) -> int:
	return OpeningBook.Out.FAIL


## AI-25 (05 s7.5 Power "above 1.6 stop power builds"): a `build` of power-producing `def_id` would only add surplus:
## the result of the step already exists, so the book skips it (SKIPPED_HAVE). The base never says so.
func power_full(_def_id: int) -> bool:
	return false


## A `wave`, `ping` or tagged `order` step of a campaign script (AI-34, 05 s7.10).
func script_step(_step: ScriptStep) -> int:
	return OpeningBook.Out.FAIL
