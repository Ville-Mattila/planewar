// NET-29 acceptance, FleetAgent against the real FleetManager over HTTP: respawn within 1 s, never 7 active matches,
// drain, crash bundle in storage, lost and hung processes, the result spool.
import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { AgentRig, until } from "./agent_rig.ts";
import { F, uuid } from "./rig.ts";

function scenario(name: string, run: (rig: AgentRig) => Promise<void>): void {
  test(name, { timeout: 60_000 }, async () => {
    const rig = new AgentRig();
    try {
      await rig.start();
      await rig.warm();
      await run(rig);
      assert.deepEqual(rig.storage.refused, []);
    } finally {
      await rig.stop();
    }
  });
}

scenario("a killed process is replaced within 1 s by a new one with a new token", async (rig) => {
  const old = rig.pool.procs.get(2)!;
  const killedAt = Date.now();
  process.kill(old.child.pid!, "SIGKILL");
  await until("a new process", () => rig.pool.procs.get(2) && rig.pool.procs.get(2) !== old, 5000);
  const next = rig.pool.procs.get(2)!;
  assert.ok(next.spawnedMs - killedAt < 1000, `spawned after ${next.spawnedMs - killedAt} ms`);
  assert.notEqual(next.hash, old.hash);
  await rig.warm();
  // An unallocated process that dies is a crash too: its journal is kept.
  await until("its bundle", () => [...rig.storage.objects.keys()].some((k) => k.startsWith("/pw-crash/crash/unallocated/")));
});

scenario("never more than 6 active matches, and never more than 7 processes", async (rig) => {
  let most = 0;
  const watch = setInterval(() => most = Math.max(most, rig.pool.procs.size), 5);
  try {
    const statuses = await Promise.all([1, 2, 3, 4, 5, 6, 7, 8].map((n) => rig.allocate(n)));
    assert.deepEqual(statuses.sort(), [200, 200, 200, 200, 200, 200, 503, 503]);
    assert.equal(rig.pool.active(), 6);
    // The agent holds the cap by itself: the spare refuses a seventh match relayed to it directly.
    const spare = [...rig.pool.procs.values()].find((p) => p.matchId === null)!;
    const seventh = { config: { ...F.relay_config, match_id: uuid(9) }, blocks: {}, process_token_hash: spare.hash };
    assert.equal(await rig.relay(spare.slot, "allocate", seventh), 409);
    assert.equal(rig.pool.active(), 6);
    // One match ends: its process exits 0, a fresh one takes the slot, and there is room for one more.
    const [done] = [...rig.pool.procs.values()].filter((p) => p.matchId !== null);
    await rig.poke(done.slot, "exit", { code: 0 });
    await rig.warm(2);
    assert.equal(most, 7);
  } finally {
    clearInterval(watch); // or a failure above would hang the run instead of ending it
  }
});

scenario("drain stops the warm processes, keeps the playing ones; undrain refills", async (rig) => {
  assert.equal(await rig.allocate(1), 200);
  assert.equal(await rig.allocate(2), 200);
  const playing = [rig.proc(1), rig.proc(2)];
  assert.equal(await rig.fmPost("/v1/hosts/gh1/drain", rig.fmCfg.adminToken, { grace_s: 2400 }), 202);
  await until("the warm ones to exit", () => rig.pool.procs.size === 2);
  assert.deepEqual([...rig.pool.procs.values()], playing);
  await new Promise((done) => setTimeout(done, 400)); // several register cycles
  assert.deepEqual([rig.pool.procs.size, rig.status(1), rig.status(2)], [2, "ALLOCATED", "ALLOCATED"]);
  assert.equal(await rig.allocate(3), 503);
  await rig.poke(playing[0].slot, "exit", { code: 0 });
  await until("its exit", () => rig.pool.procs.size === 1);
  await new Promise((done) => setTimeout(done, 400));
  assert.equal(rig.pool.procs.size, 1, "a drained slot is not refilled");
  assert.equal(await rig.fmPost("/v1/hosts/gh1/undrain", rig.fmCfg.adminToken, {}), 204);
  await rig.warm(6);
  assert.equal(rig.pool.procs.size, 7);
});

scenario("a crashed match's journal and partial replay reach storage under crash/<match_id>/", async (rig) => {
  rig.storage.down = true;
  assert.equal(await rig.allocate(1), 200);
  const p = rig.proc(1);
  await rig.poke(p.slot, "exit", { code: 1 });
  await until("a failed upload", () => rig.logs.some((l) => l.event === "crash_upload_failed"));
  assert.equal(rig.agent.bundles.pending().length, 1, "kept while storage is away");
  await until("FleetManager to mark it", () => rig.status(1) === "CRASHED");
  rig.storage.down = false;
  await until("the upload", () => rig.agent.bundles.pending().length === 0);
  const log = rig.storage.objects.get(`/pw-crash/crash/${uuid(1)}/journal.log`)!;
  assert.match(log, new RegExp(`allocated ${uuid(1)} keys=blocks,config\n`));
  assert.match(log, /last words/);
  assert.ok(!log.includes(p.token) && log.includes("token=[redacted]"), "the process token is redacted");
  // The match never finished its replay: it is the `.part` file, and it left the replay directory with the bundle.
  assert.equal(rig.storage.objects.get(`/pw-crash/crash/${uuid(1)}/replay.pwr.part`), `replay of ${uuid(1)}`);
  assert.ok(!existsSync(p.replayDir));
});

scenario("a hung process of a lost match is ended and bundled; one that still answers is left", async (rig) => {
  assert.equal(await rig.allocate(1), 200);
  assert.equal(await rig.allocate(2), 200);
  const hung = rig.proc(1);
  const cutOff = rig.proc(2);
  await rig.poke(hung.slot, "hang");
  rig.sweep(16); // no heartbeats: both matches are CRASHED
  assert.deepEqual([rig.status(1), rig.status(2)], ["CRASHED", "CRASHED"]);
  await until("the hung one to be ended", () => rig.pool.procs.get(hung.slot) !== hung);
  await until("its bundle", () => rig.storage.objects.has(`/pw-crash/crash/${uuid(1)}/journal.log`));
  await new Promise((done) => setTimeout(done, 500));
  assert.equal(rig.pool.procs.get(cutOff.slot), cutOff);
});

scenario("a kill names its process: late ones hit nothing, and a gone process answers 2xx", async (rig) => {
  const p = rig.pool.procs.get(0)!;
  assert.equal(await rig.relay(0, "kill", { process_token_hash: "cd".repeat(32) }), 204);
  assert.equal(rig.pool.procs.get(0), p);
  const offer = { config: F.relay_config, blocks: {}, process_token_hash: "cd".repeat(32) };
  assert.equal(await rig.relay(0, "allocate", offer), 409, "an allocation meant for an earlier process");
  assert.equal(await rig.relay(0, "kill", { process_token_hash: p.hash }, "x".repeat(64)), 401);
  assert.equal(await rig.relay(0, "kill", { process_token_hash: p.hash }), 204);
  assert.ok(p.child.signalCode !== null || p.child.exitCode !== null, "gone when the answer arrives");
  assert.equal(await rig.relay(0, "kill", { process_token_hash: p.hash }), 204);
  await rig.warm();
  assert.equal(rig.agent.bundles.pending().length + rig.storage.objects.size, 0, "a requested kill is no crash");
});

scenario("an admin abort ends the process through the relay", async (rig) => {
  assert.equal(await rig.allocate(1), 200);
  const p = rig.proc(1);
  assert.equal(await rig.fmPost(`/v1/matches/${uuid(1)}/abort`, rig.fmCfg.adminToken, { reason: 4 }), 204);
  await until("the kill", () => rig.pool.procs.get(p.slot) !== p);
  await rig.warm();
});

scenario("a refused config leaves the process warm", async (rig) => {
  const offer = { config: { ...F.relay_config, map_id: "anvil" }, blocks: {}, process_token_hash: rig.pool.procs.get(3)!.hash };
  const { process_token_hash, ...unnamed } = offer;
  assert.equal(await rig.relay(3, "allocate", unnamed), 400, "an offer must name its process");
  assert.equal(await rig.relay(3, "allocate", offer), 422);
  assert.deepEqual([rig.pool.active(), rig.pool.warm()], [0, 7]);
});

scenario("a spooled result is delivered before the next register, and only once", async (rig) => {
  assert.equal(await rig.allocate(1), 200);
  const spool = join(rig.cfg.stateDir, "spool");
  mkdirSync(spool, { recursive: true });
  const p = rig.proc(1);
  const result = { ...F.result, replay_object: "" };
  // The result hash covers the match id: the fixture's is for F.match_id, so this one is refused and set aside.
  writeFileSync(join(spool, `${uuid(1)}.json`), JSON.stringify(result));
  await until("the bad one set aside", () => existsSync(join(spool, "rejected", `${uuid(1)}.json`)));
  await rig.poke(p.slot, "exit", { code: 0 });
  await rig.warm();

  const request = { ...F.allocate_request, match_id: F.match_id };
  assert.equal(await rig.fmPost("/v1/allocate", rig.fmCfg.nakamaSecret, request, { "x-nakama-request-id": "r" }), 200);
  const good = [...rig.pool.procs.values()].find((q) => q.matchId === F.match_id)!;
  writeFileSync(join(spool, `${F.match_id}.json`), JSON.stringify(F.result));
  await rig.poke(good.slot, "exit", { code: 0 });
  await until("delivery", () => !existsSync(join(spool, `${F.match_id}.json`)));
  const row = rig.svc!.db.prepare("SELECT status FROM matches WHERE match_id = ?").get(F.match_id) as any;
  assert.equal(row.status, "ENDED");
  assert.equal(rig.logs.filter((l) => l.event === "spool_replayed" && l.match_id === F.match_id).length, 1);
});

scenario("a spooled result is delivered while its process still runs, and counted once", async (rig) => {
  const request = { ...F.allocate_request, match_id: F.match_id };
  assert.equal(await rig.fmPost("/v1/allocate", rig.fmCfg.nakamaSecret, request, { "x-nakama-request-id": "r" }), 200);
  const p = [...rig.pool.procs.values()].find((q) => q.matchId === F.match_id)!;
  const path = join(rig.cfg.stateDir, "spool", `${F.match_id}.json`);
  writeFileSync(`${path}.tmp`, "{"); // half written
  await new Promise((done) => setTimeout(done, 5 * rig.cfg.registerMs));
  assert.ok(existsSync(`${path}.tmp`), "a half-written file is neither sent nor moved");
  assert.ok(!existsSync(join(rig.cfg.stateDir, "spool", "rejected")));
  writeFileSync(path, JSON.stringify(F.result));
  await until("delivery", () => !existsSync(path));
  assert.equal(rig.pool.procs.get(p.slot), p, "the process is still running");
  assert.equal(await rig.fmPost(`/v1/matches/${F.match_id}/result`, p.token, F.result), 200); // its own POST
  const count = (sql: string): number => (rig.svc!.db.prepare(sql).get(F.match_id) as any).n;
  assert.equal(count("SELECT COUNT(*) AS n FROM results WHERE match_id = ?"), 1);
  assert.equal(count("SELECT COUNT(*) AS n FROM outbox WHERE key = 'result:' || ?"), 1);
});

scenario("match processes get their own token and ports, and none of the agent's secrets", async (rig) => {
  process.env.FA_AGENT_SECRET = "must-not-be-inherited";
  const old = rig.pool.procs.get(1)!;
  process.kill(old.child.pid!, "SIGKILL"); // the replacement is spawned with the variable set
  await until("a new process", () => rig.pool.procs.get(1)?.ready && rig.pool.procs.get(1) !== old);
  delete process.env.FA_AGENT_SECRET;
  const env = await rig.poke(1, "env");
  const p = rig.pool.procs.get(1)!;
  assert.deepEqual([env.PW_PROCESS_TOKEN, env.PW_CONTROL_PORT, env.PW_HOST, env.PW_FM_URL],
    [p.token, String(rig.cfg.controlPortBase + 1), "gh1", rig.cfg.fmUrl]);
  assert.equal(env.PW_JOIN_KEY_CURRENT, rig.cfg.childEnv.PW_JOIN_KEY_CURRENT);
  const text = JSON.stringify(env);
  for (const s of ["must-not-be-inherited", rig.cfg.agentSecret, rig.storage.cfg.secretKey]) assert.ok(!text.includes(s));
  assert.equal(env.PW_REPLAY_UPLOAD_TOKEN, rig.cfg.childEnv.PW_REPLAY_UPLOAD_TOKEN);
});
