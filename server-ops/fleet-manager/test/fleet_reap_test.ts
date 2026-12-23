// NET-28 review round 2: every source of an unusable process gets its slot back once the relay is back. Each test loses
// the kill first (relay down), then lets it through and respawns, and counts all 7 warm slots again.
import assert from "node:assert/strict";
import { reap } from "../src/reap.ts";
import { pump } from "../src/forwarder.ts";
import { sweep } from "../src/matches.ts";
import { F, Rig, scenario, secret, uuid } from "./rig.ts";

const status = (rig: Rig, id: string): string | undefined =>
  (rig.svc.db.prepare("SELECT status FROM matches WHERE match_id = ?").get(id) as any)?.status;

/** The relay comes back: the next due kills go through, the agent respawns, all 7 slots are warm. */
async function recovers(rig: Rig): Promise<void> {
  rig.relay.unreachable = false;
  rig.advance(60);
  await rig.register("gh1");
  await reap(rig.svc);
  await rig.respawn("gh1");
  assert.equal(await rig.warm(), 7);
}

scenario("failed ACKs with the relay down: one slot per call, and all come back", ["gh1"], async (rig) => {
  await rig.register("gh1");
  rig.relay.unreachable = true;
  for (let n = 1; n <= 8; n++) {
    rig.relay.answers = ["failed", "failed"];
    assert.equal((await rig.allocate(rig.request(n))).status, 503);
    assert.equal(rig.relay.sent.length, Math.min(n, 7), `call ${n} spends one slot`);
  }
  assert.equal(await rig.warm(), 0);
  rig.advance(3600);
  await rig.register("gh1");
  await reap(rig.svc);
  assert.equal(await rig.warm(), 0, "a register that still lists the processes changes nothing");
  await recovers(rig);
  rig.relay.answers = [];
  assert.equal((await rig.allocate()).status, 200);
});

scenario("with the relay up one call spends at most two slots; a down host is left for another", ["gh1", "gh2"],
  async (rig) => {
    await rig.register("gh1");
    await rig.register("gh2");
    rig.relay.answers = ["failed", "failed", "failed"];
    assert.equal((await rig.allocate(rig.request(1))).status, 503);
    assert.equal(rig.relay.sent.length, 2);
    rig.relay.unreachable = true;
    rig.relay.answers = ["failed", "failed"];
    assert.equal((await rig.allocate(rig.request(2))).status, 503);
    assert.deepEqual(rig.relay.sent.slice(2).map((s) => s.host).sort(), ["gh1", "gh2"]);
  });

scenario("a kill is retried with doubling back-off up to a minute, until confirmed", ["gh1"], async (rig) => {
  await rig.register("gh1");
  rig.relay.unreachable = true;
  rig.relay.answers = ["failed"];
  const start = rig.clock.ms;
  await rig.allocate();
  const at = [0];
  for (let s = 1; s <= 250; s++) {
    rig.advance(1);
    const before = rig.relay.killed.length;
    await reap(rig.svc);
    if (rig.relay.killed.length > before) at.push((rig.clock.ms - start) / 1000);
  }
  assert.deepEqual(at, [0, 1, 3, 7, 15, 31, 63, 123, 183, 243]);
  rig.relay.unreachable = false;
  for (let s = 0; s < 200; s++) {
    rig.advance(1);
    await reap(rig.svc);
  }
  assert.equal(rig.relay.killed.length, at.length + 1);
});

scenario("an operator's aborts with the relay down", ["gh1"], async (rig) => {
  await rig.register("gh1");
  rig.relay.unreachable = true;
  for (let n = 1; n <= 6; n++) {
    assert.equal((await rig.allocate(rig.request(n))).status, 200);
    assert.equal((await rig.post("abort", { reason: 4 }, rig.cfg.adminToken, uuid(n))).status, 204);
  }
  rig.advance(120);
  await rig.register("gh1");
  await reap(rig.svc);
  assert.equal(await rig.warm(), 1);
  await recovers(rig);
});

scenario("a restart orphan with the relay down", ["gh1"], async (rig) => {
  await rig.register("gh1");
  assert.equal((await rig.allocate()).status, 200);
  rig.svc.db.prepare("UPDATE matches SET status = 'ALLOCATING'").run(); // as a service that died before the ACK left it
  rig.relay.unreachable = true;
  await reap(rig.svc);
  assert.equal(status(rig, F.match_id), "ORPHANED");
  await recovers(rig);
  assert.equal(status(rig, F.match_id), "FAILED");
});

scenario("an ALLOCATING row whose follow-up write failed is freed without a restart", ["gh1"], async (rig) => {
  await rig.register("gh1");
  rig.svc.db.exec("CREATE TEMP TRIGGER boom BEFORE UPDATE ON matches WHEN NEW.status = 'ALLOCATED' "
    + "BEGIN SELECT RAISE(ABORT, 'disk full'); END");
  rig.relay.unreachable = true;
  assert.equal((await rig.allocate()).status, 500);
  assert.equal(status(rig, F.match_id), "ALLOCATING");
  await reap(rig.svc);
  assert.equal(status(rig, F.match_id), "ORPHANED");
  rig.svc.db.exec("DROP TRIGGER boom");
  await recovers(rig);
  assert.equal(status(rig, F.match_id), "FAILED");
  assert.equal((await rig.allocate()).status, 200);
});

scenario("an allocation still waiting for its ACK is left alone", ["gh1"], async (rig) => {
  await rig.register("gh1");
  let release = () => {};
  rig.relay.allocate = () => new Promise((done) => release = () => done("ack"));
  const pending = rig.allocate();
  while (status(rig, F.match_id) !== "ALLOCATING") await new Promise((r) => setTimeout(r, 5));
  await reap(rig.svc);
  assert.equal(rig.relay.killed.length, 0);
  release();
  assert.equal((await pending).status, 200);
});

scenario("a process still listed 900 s after its result is killed, not before", ["gh1"], async (rig) => {
  await rig.register("gh1");
  assert.equal((await rig.allocate()).status, 200);
  assert.equal((await rig.post("result", F.result)).status, 200);
  rig.relay.unreachable = true;
  rig.advance(899);
  await reap(rig.svc);
  assert.equal(rig.relay.killed.length, 0);
  rig.advance(1);
  await reap(rig.svc);
  assert.equal(rig.relay.killed.length, 1);
  await recovers(rig);
});

/** The match is still being played: nothing was killed, and its result is stored and forwarded exactly once. */
async function stillRunning(rig: Rig): Promise<void> {
  await pump(rig.svc); // the match_aborted of the lost contact goes out first
  await reap(rig.svc);
  assert.equal(rig.relay.killed.length, 0);
  assert.equal((await rig.post("result", F.result)).status, 200);
  assert.equal((await rig.post("result", F.result)).status, 200);
  await pump(rig.svc);
  await pump(rig.svc);
  assert.equal(rig.nakama.calls.filter((c) => c.id === "match_result").length, 1);
  assert.equal(status(rig, F.match_id), "ENDED");
}

/** Allocates, loses contact through `lose`, then lets `later` seconds of registers and beats pass. */
function lost(name: string, lose: (rig: Rig) => Promise<void>, later = 1200): void {
  scenario(`contact lost, not killed: ${name}`, ["gh1"], async (rig) => {
    await rig.register("gh1");
    assert.equal((await rig.allocate()).status, 200);
    await lose(rig);
    assert.equal(status(rig, F.match_id), "CRASHED");
    for (let s = 0; s < later; s += 100) {
      rig.advance(100);
      await rig.register("gh1", [5]);
      assert.equal((await rig.post("heartbeat", F.heartbeat)).status, 409);
      sweep(rig.svc);
      await reap(rig.svc);
    }
    await stillRunning(rig);
  });
}

lost("a 16 s heartbeat gap", async (rig) => {
  rig.advance(16);
  sweep(rig.svc);
});

lost("the clock jumps an hour", async (rig) => {
  rig.advance(3600);
  sweep(rig.svc);
});

lost("11 minutes without host traffic", async (rig) => {
  rig.advance(660);
  sweep(rig.svc);
  await reap(rig.svc);
});

// The snapshot was taken before the slot's respawn, and arrives after the new process got the match.
lost("a late register lists the slot's old process", async (rig) => {
  const current = rig.token("gh1", 0);
  rig.tokens.set("gh1:0", secret());
  await rig.register("gh1", [5]);
  rig.tokens.set("gh1:0", current);
});

scenario("a process's own abort is not followed by a kill", ["gh1"], async (rig) => {
  await rig.register("gh1");
  assert.equal((await rig.allocate()).status, 200);
  assert.equal((await rig.post("abort", { reason: 3 })).status, 204);
  rig.advance(3600);
  await rig.register("gh1", [6]);
  sweep(rig.svc);
  await stillRunning(rig);
});

scenario("a process that exited by itself after its result is not killed", ["gh1"], async (rig) => {
  await rig.register("gh1");
  assert.equal((await rig.allocate()).status, 200);
  await rig.post("result", F.result);
  rig.tokens.set("gh1:0", secret()); // exit and respawn
  await rig.register("gh1");
  rig.advance(1000);
  await reap(rig.svc);
  assert.equal(rig.relay.killed.length, 0);
});
