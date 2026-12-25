# Soak layer (01 ADR-11, 03 TA-34). Nightly only; nothing here runs in the PR gdUnit matrix.

| Entry | What it asserts | Job |
|---|---|---|
| `soak_match.tscn -- --config=standard\|reduced\|lite` | 30 sim-minutes of bot-vs-bot matches on the shipped offline path | `nightly.yml` `soak-match` (+ `soak-results`) |
| `soak_match.tscn -- --config=soak_a` | one match to its end (winner or the 40:00 hard end); the base of GD-24 SOAK-A | `nightly.yml` `soak-match` |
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
  tick that never returns is caught by the step's 20-minute limit (the last `SOAK_MINUTE` line says where).
- **Silent AI**: a bot that did not think during a sim-minute.
- **Errors**: any `[ERROR]` log line, script error or parse error (`soak_report.py`; Godot itself exits 0 on those).

Tick times are recorded, never gated on a hosted runner (R0 B.17 A-97).

**Replaying a nightly failure: do it on Linux.** A seed repeats exactly on one platform, but Windows and Linux drift apart
(reduced: from minute 9), which 01 (determinism scope) allows. `SOAK_START` and `SOAK_FAIL` carry the config, seed and sha.

## Caps reached

Caps are per player (`units`, `structures`) or per world (`projectiles`, `wrecks`). The run row carries `cap`, the reached
`peak` and `cap_reached`. The bots' rosters and build rules bound what they make (Normal: at most 28 units), so the
standard and reduced caps do not bind: those two configs differ mainly in the caps the world is built with and the seed.
Lite's unit cap (30) is within the Normal roster's reach but was not reached (26 in the review's local run), and Brutal
bots did not reach it either (25 units, 17 structures per player in 30 minutes), so no config claims to test a full cap.

## Configs and rows

- **A config** (`configs/<name>.json`, keys in `soak_config.gd`, all required) is one match setup. With `"stop": "minutes"` a
  match that ends early is followed by one on the next seed; `"match_end"` ends the run with the first match and fails if
  none ends within `minutes`. TA-22 adds its S-SIM-1 scenario here.
- **results.jsonl** (artifact `soak-results`): per match a `match` row (ticks, winner, end reason, `ok` / `fail`), per
  config a `run` row (tick times, per-minute p95, caps and peaks) and, when it passed, a `perf` row
  `{ts, sha, runner, scenario, row: "total", p50, p95, p99}` in ms (03 s12.1; read by `tools/perf_report.py`). Every row has
  `ts` (UTC), `sha`, `runner` and `seed`. GD-24 adds the BAL fields to the `match` row.
