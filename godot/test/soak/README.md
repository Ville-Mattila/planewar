# Soak layer (01 ADR-11, 03 TA-34). Nightly only; nothing here runs in the PR gdUnit matrix.

| Entry | What it asserts | Job |
|---|---|---|
| `soak_match.tscn -- --config=standard\|reduced\|lite` | 30 sim-minutes of bot-vs-bot matches on the shipped offline path | `nightly.yml` `soak-match` (+ `soak-results`) |
| `soak_match.tscn -- --config=soak_a .. soak_f, soak_f_commander_only [--first=I --count=N]` | the 02 s18.1 balance matches (GD-24), one BAL row per match | `nightly.yml` `soak-match` shards (+ `soak-results`) |
| `test_*.gd` | AI-26 pole Outpost (vanguard, bulwark), AI-27 raids and sieges | `nightly.yml` `soak-gdunit` |
| `soak_pr.tscn` | S-CI-1 stub world, real time, slope of per-minute p95 < 2 %/min, 10 minutes | `ci.yml`, every PR |

```sh
"$GODOT_BIN" --headless --path godot --fixed-fps 30 res://test/soak/soak_match.tscn -- --config=lite --ticks=3600 | tee soak.log
python tools/soak_report.py soak.log --min-minutes 2 --out results.jsonl
```

## What fails a run

- **Not the match it names**: unknown caps profile, difficulty or mode; the world's caps differ from the profile's; a slot
  whose bot is not registered.
- **NaN** or infinity in an entity, projectile or team power figure.
- **Stall**: the tick counter does not advance, one tick takes over `stall_tick_ms`, or no unit moves for a sim-minute. A
  tick that never returns is caught by the step's 25-minute limit (the last `SOAK_MINUTE` line says where).
- **Silent AI**: a bot that did not think during a sim-minute (not checked once `commands_until_s` silenced them).
- **Errors**: any `[ERROR]` log line, engine `ERROR:` line, script error or parse error (`soak_report.py`; Godot itself
  exits 0 on those).
- **Balance run incomplete**: fewer `match` rows than planned, a match that neither ended nor ran its length, a `match`
  row without all of BAL-01..34 or with an unexplained null, or (commander_only) a bot that possessed a unit.

Tick times are recorded, never gated on a hosted runner (R0 B.17 A-97).

**Replaying a nightly failure: do it on Linux.** A seed repeats exactly on one platform, but Windows and Linux drift apart
(reduced: from minute 9), which 01 (determinism scope) allows. `SOAK_START` and `SOAK_FAIL` carry the config, seed and sha.

## Caps reached

Caps are per player (`units`, `structures`) or per world (`projectiles`, `wrecks`). The run row carries `cap`, the reached
`peak` and `cap_reached`. **No config reaches a cap.** Hosted run of 2026-12-25 (TA-34), peak per player: units 25 of 80 (standard),
25 of 40 (reduced), 21 of 30 (lite), 35 of 80 (`soak_a`, 40 minutes); structures 27 of 60, 33 of 40, 21 of 30, 36 of 60.
Brutal bots on lite did not reach it either (25 units, 17 structures, local run). So standard and reduced differ mainly in
the caps the world is built with and in the seed; no config claims to test a full cap.

## Configs and rows

- **A config** (`configs/<name>.json`, keys in `soak_config.gd`) is one match setup. With `"stop": "minutes"` a
  match that ends early is followed by one on the next seed; `"match_end"` ends the run with the first match and fails if
  none ends within `minutes`. TA-22 adds its S-SIM-1 scenario here.
- **Balance configs** set `matches` > 0: that many matches, each at most `minutes` long (with `"stop": "match_end"` each
  must end). Match `i` uses seed `seed + i`, map `maps[i mod n]` and ladder rung `ladder[i mod n]` (sides swap every
  round); `doctrines` may be `"random"` (from the seed) or `"matrix"` (3 x 3 per side). `--first` / `--count` shard them.
- **results.jsonl** (artifact `soak-results`): per match a `match` row (ticks, winner, end reason, `ok` / `fail`), per
  config a `run` row (tick times, per-minute p95, caps and peaks) and, when it passed, a `perf` row
  `{ts, sha, runner, scenario, row: "total", p50, p95, p99}` in ms (03 s12.1; read by `tools/perf_report.py`). Every row has
  `ts` (UTC), `sha`, `runner` and `seed`. The `match` row carries the BalanceProbe's `bal`, `bal_null` and `slots`
  (slot, team, doctrine, tier); the `run` row carries the probe's cost `probe_us`.
- `match` numbers are run-wide across shards; `run` and `perf` rows carry their shard's first seed and match number.
  `soak_report.py` writes `ok: false` on a match row that followed an engine or script error line, and on its run row.

## Balance configs (02 s18.1) and what a night adds

| Config | Match | Matches per night | Shards |
|---|---|---|---|
| `soak_a` | 4v4 `pvp_team`, 8 Normal, to the end (hard end 40:00), 3 maps | 6 | 6 x 1 |
| `soak_b` | 1v1 `pvp_1v1` slots 0 / 2, Normal mirror, to the end | 6 | 2 x 3 |
| `soak_c` | 1v1 Hard, 3 x 3 Doctrine matrix, cradle | 0 (weekly, GD-25; `--count=9` is one matrix) | none |
| `soak_d` | 1v1 ladder Easy-Normal, Normal-Hard, Hard-Brutal | 3 | 1 |
| `soak_e` | 2v2 `pvp_2v2`, 4 Hard, to the end | 3 | 2 + 1 |
| `soak_f` | 4v4, 8 Normal, no command after 10:00, 20 minutes, cradle | 2 | 1 |
| `soak_f_commander_only` | 1v1 Normal (commander only) vs Easy, to the end | 2 | 1 |

`commander_only`: a Commander bot orders and never possesses; a `POSSESSED` event by a bot fails the run. There is no
switch in `sim_ai` that limits a bot to order defaults, so the bot measured is the shipped Normal bot.

## BalanceProbe (`balance_probe.gd`, 02 s18.5)

It reads the world after each step and the events the session drained; it writes nothing (`test_balance_probe.gd`
compares `serialize()` with and without it) and runs outside the timed part of the tick. Times are match seconds.
"Per slot" lists follow `slots`, "per team" lists the teams in slot order. A value is **null** only with a reason in
`bal_null`. **No pass bands and no expected values live here** (GD-25 aggregates, GD-34 tunes; numbers measured before
BUG-8 lands are not a baseline: towers built in a match do not fire).

| ID | `bal` value | How it is measured; null when |
|---|---|---|
| 01 | `{mode, length_s}` | match ticks; null if the run stopped before the match ended |
| 02 | per slot s | first own Dart undocked and > 20 m AGL (sampled each second); entry null if none |
| 03 | per slot s | first own `BUILD_DONE` of an Outpost; entry null if none |
| 04 | s | first `HIT` between teams, or an enemy kill without one (ram, bomb on a ship); null if none |
| 05 | s | first structure `DEATH` caused by the other team; null if none |
| 06 | s | first Bomber > 20 m AGL; null if none |
| 07 | `{first_s, by_16min}` | first Relay capture alert or Ice Extractor at a pole (abs(dir.z) > 0.95); null if stopped before 16:00 with none |
| 08 | `{exposure, hard_end}` | `CORE_EXPOSURE`, `MATCH_END` reason; `hard_end` null while the match runs; null if stopped before both |
| 09 | `{winner_team, team_of_slot}` | match winner (-1 draw); null if not ended |
| 10 | `{pair, winner}` | Doctrines of the two sides; null if not ended or not 1v1 |
| 11 | Ore by `dart, lancer, bomber, scout, hauler` | each ship `SPAWN` x the owner's Doctrine cost |
| 12 | Ore by tower type | each tower `BUILD_STARTED` x Doctrine cost (no refunds) |
| 13 | deaths by `ship_guns, rockets, towers, bombs, terrain_ram_overspeed, other` | killed ships: RAM contact or crash landing, else the tick's last `HIT` source, else a bomb impact by the killer. A ship's gun and rocket are told apart by the gun's maximum roll. **The sim applies no terrain-impact or overspeed damage today**, so that class holds rams and crash landings only |
| 14 | damage by `bombs, rockets, guns, siege_crawler, rail_lance, other` | `HIT` damage on enemy structures, cut to the HP the structure had left (no overkill); `other` includes rams and other towers |
| 15 | `{docked, crashed, no_pad}` | autopilot `LANDING`s and `ORDER_FAILED(NO_PAD)` |
| 16 | `{sortie_s, returns: {fuel, ammo, hp, other}}` | combat ships: `LAUNCHED` to `DOCKED`; a system `RETURN` head classified by the 05 s6 terms at the tick it appears; bombs spent counts as ammo for a Bomber, and for a Dart only with its gun empty too |
| 17 | per team fraction | seconds with team Ice < 40 |
| 18 | `{at_cap, peak_share}` per team | seconds with Ore >= cap; highest Ore / cap seen |
| 19 | `{"10", "20"}`: Ore per player, per team | team pool / members; a mark is null if not reached; the field is null before 10:00 |
| 20 | `{below_1, below_half}` per team | seconds with supply / demand below 1.0 / 0.5 |
| 21 | `{"5", "10", "20"}`: per slot Ore/min | **gross** income (before the storage cap): Harvester unloads, Core trickle, salvage, in the 60 s before the mark, so it moves in whole loads (60, 360, 660); null before 5:00 |
| 22 | `{salvage_ore, income_ore}` | `SALVAGE_DELIVERED` values; all gross income |
| 23 | `{behind_team, won}` | structure value at 15:00 (judge), behind by >= 30 % of the leader's; null if none, or not ended |
| 24 | `{first_team, won}` | the team of BAL-05; null if none or not ended |
| 25 | `{deck, low, high, fade}` ship-seconds | airborne combat ships each second: Fade at or above the soft ceiling, else Deck < 150 m AGL, Low < 400 m, else High |
| 26 | `{died_s, alive_age_s, alive_at_end}` | Harvester age at death, and the ages of the living (censored: a median of `died_s` alone reads far too low) |
| 27 | `{tiers, winner}` | 1v1 between two tiers; else null |
| 28 | fraction | seconds in which any player is at the unit cap |
| 29 | `{absorbed, dealt}` damage | dome charge lost on ticks with an absorbed projectile (a dome collapsing that tick is skipped; an absorbed siege shell counts); enemy bomb + rocket damage applied to structures inside a working dome's radius; null when neither happened |
| 30 | `{salvaged, expired, open_at_end}` | ship wrecks that fell within 1,500 m of any finished Refinery ("friendly" is read as friendly to whoever could tow it) |
| 31 | bool | a Core killed before 10:00; null if stopped earlier without one |
| 32 | per side s | **computed, not flown**: Core-to-Core great circle at the match start / that side's Dart `v_cruise`; null unless 1v1 |
| 33 | share | largest player's part of a 4-player team's Ore spent by 5:00; null without such a team |
| 34 | `{won}` | did the Normal bot beat Easy; null outside `commander_only` or if not ended |

No BAL field needs a human; 02 s18.4 telemetry (possession uplift, pad time, onboarding) is not the probe's (GD-35).
