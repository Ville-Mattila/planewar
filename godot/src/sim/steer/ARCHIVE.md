# sim/steer - ARCHIVE.md

Prose moved verbatim out of `MODULE.md` (GD-55 round 2) to keep it at <= 300 lines (ADR-14); nothing here was reworded.

## 1. Assist (AI-08): contract impact and wiring

(no hysteresis): the probe runs every tick. **Contract impact:** 05 s2.4 says "hold velocity"; a stateless hold with zero
integrators carries no angle-of-attack trim and sags under gravity (a 15 s cradle stall hit terrain in 7-14 % of starts
per class, still 1 % with the A-69 lift alone), so the hold gets the 05 s5.3 / A-69 lift (v_cmd.radial = v_r + lift) and
the steady nose lead fed forward from the lift law (`trim_lead`, no new def key): 0 contacts (`test_long_bridge_*`).
`TerrainProbe.drop_free_lift` (append) is A-69 for every lift caller; the worst sample is the ballistic one (`probe`
unchanged). `SimWorld` step 4 calls `AssistStep.run` (one line, A-73): every possessed entity under LINK_BRIDGE, ships
with a `BridgeParams` entry (not DOCKED / LANDED) fly `link_bridge`, ground units get `link_bridge_ground`, structures keep
the decayed input. PULL_UP is the AI-38 best-climb law (05's nose-to-up killed the speed_scaled lift). `BridgeParams` comes from the
class's autopilot def; **needs content (AI-19):** `autopilots.json` with the `flight`, probe and `safety_*` keys (fixture
`test/sim/ai/ai08_autopilots.json`); until then every table entry is null and step 4 leaves the decayed input in place.

## 2. Performance: the 05 s10 act row (AI-05 / AI-38)

05 s10 "act" row: one `track_velocity` or `track_thrust_vector` per AI ship per tick, no allocation (Vector3 / float locals,
writes into the caller's `PilotInput`); budget 6 us per ship. Measured by `test_perf_cost_per_call` (best of 6 batches, owner's
desktop, 4.7.2, shared with other jobs): track_velocity 5.7-7.8 us/call, track_thrust_vector 2.0-2.5 us/call. AI-38 same-session
A/B (interleaved, laptop): track_velocity 4.14-4.65 -> 4.90-4.96 us (+0.8; cap / floor skipped when inert, cached constants);
`pull_up` / `pull_up_loss` 7.4-7.6 us (pull-ups only); `FlightGains.from_dict` 9.4 ms per class and builder (load). At the top of
that range the act row is over budget; the 05 s10 governor's rung 2 (act at 15 Hz for far ships) halves it. A Dart think in
`test_perf_think_and_act` (probe + test guidance) costs about 51 us against the 25 us row: the guidance, not this module.
