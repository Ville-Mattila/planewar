# Soak layer (01 ADR-11, 03 TA-34). Nightly only; nothing here runs in the PR gdUnit matrix.

| Entry | What it asserts | Job in `nightly.yml` |
|---|---|---|
| `soak_match.tscn -- --config=standard\|reduced\|lite` | 30 sim-minutes of bot-vs-bot matches on the shipped offline path: no NaN, no stall, no script error; tick p50/p95/p99/max recorded, never gated on a hosted runner (R0 B.17 A-97) | `soak-match` (+ `soak-results`) |
| `test_*.gd` | AI-26 pole Outpost (vanguard, bulwark), AI-27 raids and sieges | `soak-gdunit` |
| `soak_pr.tscn` | S-CI-1 stub slope of per-minute p95 < 2 %/min | `soak-30` |

```sh
"$GODOT_BIN" --headless --path godot --fixed-fps 30 res://test/soak/soak_match.tscn -- --config=lite --ticks=3600 | tee soak.log
python tools/soak_report.py soak.log --min-minutes 2 --out results.jsonl
```

- **A config** (`configs/<name>.json`, keys in `soak_config.gd`, all required) is one match setup. A match that ends before the
  minutes are up is followed by one on the next seed. TA-22 adds its S-SIM-1 scenario here.
- **Stall**: the tick counter does not advance, one tick takes over `stall_tick_ms`, or no unit moves for a sim-minute. A
  tick that never returns is caught by the job timeout (the last `SOAK_MINUTE` line says where).
- **results.jsonl** (artifact `soak-results`): one `match` row per match (seed, ticks, winner, end reason, caps) and one
  `run` row per config (tick times, per-minute p95, peaks, runner, sha). GD-24 adds the BAL fields to the `match` row.
