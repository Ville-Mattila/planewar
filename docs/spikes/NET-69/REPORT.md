# NET-69 REPORT: channel 2 unsequenced, presets at half the stated RTT

| | |
|---|---|
| **Task** | NET-69 (the former NET-45 step 0); R0 B.40 A-192, A-193 |
| **Branch** | `task/NET-69-channel2-unsequenced` |
| **Author / tier** | net-engineer / Opus |
| **Date** | 2026-12-23 |

## 1. Scope

The re-measurement A-193 asks for, after `CHANNEL_MODE[CH_SNAPSHOT]` became `UNRELIABLE` and `FaultModel.preset` /
`tools/netem.sh` put half the stated round trip on each direction. "Before" columns are the runs of NET-18 (#318) and
NET-24 (#324). Every "before" TARGET run was at about 200-225 ms RTT, not 100 ms, and is labelled so.

## 2. Harness

`tools/gdunit_headless.sh -a res://test/net/<suite>`; the nightly job `dual_listener under netem TARGET` by
`workflow_dispatch` (run 51304436343; before: run 51283360268). Latencies are configured values; a 30 Hz poll rounds each
direction up to a tick, so the clients measure 134 ms at TARGET and 200 ms at 150 ms RTT.

## 3. Measurements

Prediction (LocalTransport, dev box; error rows are deterministic per seed):

| Row | Before | Now | Suite |
|---|---|---|---|
| Link of the TARGET rows | ~200 ms RTT, 3 % loss | 100 ms RTT, 3 % loss | |
| Reconcile error p95, Dart full stick | 0.230 m | 0.200 m | `test_prediction.gd` |
| Truth error p95 (first prediction) | 0.204 m | 0.162 m | `test_prediction.gd` |
| Corrections in 600 ticks | 60 | 58 | `test_prediction.gd` |
| Hard snaps | 0 | 0 | `test_prediction.gd` |
| Render displacement CV, 60 fps | 0.21 % | 0.11 % | `test_prediction_render.gd` |
| Flight `predict_us` p50 / p95 | 46 / 139 us | 55-73 / 79-241 us (3 runs) | `test_prediction_perf.gd` |
| Replayed steps per tick in that flight run | 0.64 | 0.01 (1 correction) | `test_prediction_perf.gd` |
| Auto-dock `predict_us` p50 / p95 | 85 / 104 us | 125-155 / 177-286 us (3 runs), 0 replayed | `test_prediction_perf.gd` |

The `predict_us` rows were taken on a box loaded by other agents, before and now; they are not a before / after
comparison. At this seed the flight row now contains almost no replay.

| 150 ms RTT, Dart full stick, 600 ticks | Reconcile p95 | Truth p95 | Corrections | Hard snaps |
|---|---|---|---|---|
| Clean link (as in NET-18, re-run) | 0.163 m | 0.003 m | 2 | 0 |
| 3 % loss each direction (04 s5.3) | 0.207 m | 0.185 m | 43 | 0 |

Client clock (CS4, `test_client_session.gd`): under TARGET, from 2 s after the first snapshot the estimate stays within
0.040 ticks of the expected lag, 1 resync. The old test expected 3 ticks of lag; at 50 ms one way the lag is 1 tick after
the step's own poll, and the bound is now 0.5 tick instead of 1.

Channel 2 (share of ticks on which a client decodes a snapshot, target >= 0.9):

| Run | Before | Now |
|---|---|---|
| LocalTransport TARGET, SNAPSHOT + TEAM_STATE + 2 PROJECTILE_BATCH per tick, 600 ticks, 3 seeds | 0.26-0.28 (sequenced, ~200 ms RTT) | 0.962-0.968 |
| `dual_listener`, netem TARGET, 60 s, worst ENet client | 0.504 (~225 ms RTT) | 0.951 |
| `dual_listener`, netem TARGET, 60 s, worst WebSocket client | 0.999 | 0.996 |

The "now" ratio counts distinct ticks; the NET-24 ratio counted packets, so a split tick could count twice.
In the new `dual_listener` run: 8.2-13.2 KB/s per client including headers (cap 30), largest unreliable packet 1,076 B,
ENet RTT 126 ms, server tick p95 11.8 ms on a GitHub runner (not the pinned one).

## 4. Pass / fail per criterion

| Criterion | Result | Evidence |
|---|---|---|
| Reconciliation error p95 < 1 m at 150 ms RTT (04 s5.3, with 3 % loss) | PASS (0.207 m) | section 3 |
| prediction_test p95 < 1 m at TARGET, no hard snap | PASS (0.200 m, 0) | section 3 |
| Displacement variance < 10 % at 60 fps | PASS (0.11 %) | section 3 |
| Client CS4: converges within 2 s under TARGET | PASS | section 3 |
| Decoded-snapshot ratio >= 0.9 at TARGET | PASS (0.951 worst) | section 3 |
| <= 30 KB/s per client, no packet over 1,200 B | PASS | section 3 |

S-NET-1 itself (real browsers, 5 minutes per preset, BAD) stays with NET-45.
