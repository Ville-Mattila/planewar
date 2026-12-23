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
| Flight `predict_us` p50 / p95 | 46 / 139 us | 194-223 / 385-482 us (3 runs) | `test_prediction_perf.gd` |
| Replayed steps per tick in that flight run | 0.64 | 0.43 (48 corrections) | `test_prediction_perf.gd` |
| Auto-dock `predict_us` p50 / p95 | 85 / 104 us, 0 replayed | 386-502 / 639-899 us (3 runs), 60 replayed | `test_prediction_perf.gd` |

The `predict_us` rows were taken on a box loaded by other agents, before and now; they are not a before / after
comparison. In earlier runs, while the box was busier, p95 reached 953 us in flight and 1,752 us in auto-dock. A GitHub CI runner, same seeds and replay,
gave flight p50 76 / p95 167 us and auto-dock p50 155 / p95 188 us; the 1,000 us row is asserted only on the
pinned runner (A-97). At the corrected preset the old seeds (31, 32) made almost no corrections, so the suite now uses flight
seed 2 and auto-dock seed 3, and fails when the runs replay fewer than 90 and 30 steps (measured: about 194 and 60).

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
| The same with the old code at the new preset and metric (fair comparison; PR #333 review) | 0.470 | 0.951 |
| `dual_listener`, netem TARGET, 60 s, worst WebSocket client | 0.999 | 0.996 |

The "now" ratio counts distinct ticks; the NET-24 ratio counted packets, so a split tick could count twice.
The 0.470 is the reviewer's measurement, through a UDP proxy that imitates netem (50 ms +-15, 3 % loss, 1 % early) on
another machine. So the gain comes from the channel mode, not from the shorter RTT or the new metric.

The 0.9 threshold assumes a runner that holds 30 Hz. On an overloaded box the reviewer's runs took 73-74 s for 60 s of
ticks and scored 0.884 (a failure) and 0.938. The failure line therefore reports the achieved server tick rate and says
"slow runner" below 29 ticks/s. The nightly runs took 60.0 s.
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
