// NET-28 review round 1: every state change commits with its outbox row or not at all (a trigger fails the second write),
// idempotency outlives delivery, a restart on the same database file recovers, and old matches are pruned.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { request } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { loadConfig } from "../src/config.ts";
import { pump } from "../src/forwarder.ts";
import { sha256Hex } from "../src/http.ts";
import { sweep } from "../src/matches.ts";
import { reap } from "../src/reap.ts";
import { openDb } from "../src/service.ts";
import { F, Rig, config, scenario, secret, uuid } from "./rig.ts";

const DAY = 24 * 3600;

const count = (rig: Rig, table: string): number =>
  (rig.svc.db.prepare(`SELECT COUNT(*) AS n FROM ${table}`).get() as any).n;
const status = (rig: Rig, id: string = F.match_id): string | undefined =>
  (rig.svc.db.prepare("SELECT status FROM matches WHERE match_id = ?").get(id) as any)?.status;

/** Makes every `op` on `table` fail, as a full disk would between two writes. */
function breakWrites(rig: Rig, table: string, op = "INSERT"): () => void {
  rig.svc.db.exec(`CREATE TEMP TRIGGER boom BEFORE ${op} ON ${table} BEGIN SELECT RAISE(ABORT, 'disk full'); END`);
  return () => rig.svc.db.exec("DROP TRIGGER boom");
}

async function allocated(rig: Rig): Promise<void> {
  await rig.register("gh1");
  assert.equal((await rig.allocate()).status, 200);
}

scenario("a result whose outbox write fails is not recorded, so the retry delivers it", ["gh1"], async (rig) => {
  await allocated(rig);
  const heal = breakWrites(rig, "outbox");
  assert.equal((await rig.post("result", F.result)).status, 500);
  assert.deepEqual([count(rig, "results"), status(rig)], [0, "ALLOCATED"]);
  heal();
  assert.equal((await rig.post("result", F.result)).status, 200);
  await pump(rig.svc);
  assert.deepEqual(rig.nakama.calls.map((c) => c.id), ["match_result"]);
});

scenario("crash, abort and register leave nothing half done when the write fails", ["gh1"], async (rig) => {
  await allocated(rig);
  const token = rig.processToken();
  const heal = breakWrites(rig, "outbox");
  assert.equal((await rig.post("abort", { reason: 3 }, token)).status, 500);
  assert.equal(status(rig), "ALLOCATED");
  rig.advance(15);
  assert.throws(() => sweep(rig.svc), /disk full/);
  assert.equal(status(rig), "ALLOCATED");
  const before = rig.svc.db.prepare("SELECT * FROM slots ORDER BY slot").all();
  rig.tokens.delete("gh1:0"); // the slot's process was replaced
  assert.equal((await rig.register("gh1", [0, 0])).status, 500);
  assert.deepEqual(rig.svc.db.prepare("SELECT * FROM slots ORDER BY slot").all(), before);
  assert.equal(status(rig), "ALLOCATED");
  heal();
  assert.equal((await rig.register("gh1", [0, 0])).status, 204);
  assert.deepEqual([status(rig), count(rig, "outbox")], ["CRASHED", 1]);
});

scenario("the dead-letter move is one step", ["gh1"], async (rig) => {
  await allocated(rig);
  rig.nakama.down = true;
  await rig.post("result", F.result);
  for (let i = 0; i < 4; i++) {
    await pump(rig.svc);
    rig.advance(10);
  }
  const heal = breakWrites(rig, "outbox", "DELETE");
  await assert.rejects(pump(rig.svc), /disk full/);
  assert.deepEqual([count(rig, "outbox"), count(rig, "dead_letter")], [1, 0]);
  heal();
  await pump(rig.svc);
  assert.deepEqual([count(rig, "outbox"), count(rig, "dead_letter")], [0, 1]);
});

scenario("a match_aborted withdrawn while in flight stays withdrawn", ["gh1"], async (rig) => {
  await allocated(rig);
  const token = rig.processToken();
  rig.advance(15);
  sweep(rig.svc);
  rig.nakama.down = true;
  for (let i = 0; i < 4; i++) {
    await pump(rig.svc);
    rig.advance(10);
  }
  rig.nakama.during = async () => {
    rig.nakama.during = null;
    assert.equal((await rig.post("result", F.result, token)).status, 200);
  };
  await pump(rig.svc); // the fifth attempt of match_aborted, overtaken by the result
  assert.equal(count(rig, "dead_letter"), 0);
  rig.nakama.down = false;
  rig.advance(100);
  rig.nakama.calls = [];
  await pump(rig.svc);
  assert.deepEqual(rig.nakama.calls.map((c) => c.id), ["match_result"]);
});

scenario("a delivered report is not sent again, and the cap of 100 holds while delivering", ["gh1"], async (rig) => {
  await allocated(rig);
  for (let i = 0; i < 3; i++) {
    assert.equal((await rig.post("report", F.report)).status, 204);
    await pump(rig.svc);
  }
  assert.equal(rig.nakama.calls.length, 1);
  for (let tick = 1; tick < 100; tick++) {
    assert.equal((await rig.post("report", { ...F.report, tick })).status, 204);
    if (tick % 10 === 0) await pump(rig.svc);
  }
  assert.equal((await rig.post("report", { ...F.report, tick: 5000 })).status, 429);
  assert.equal((await rig.post("report", F.report)).status, 204);
});

test("a restart on the same file kills the unacked process and waits for a real register", async () => {
  const dir = mkdtempSync(join(tmpdir(), "fm-"));
  const path = join(dir, "fm.sqlite");
  const cfg = config(["gh1"]);
  const db = openDb(path);
  const before = await new Rig(["gh1"], db, cfg).start();
  await before.register("gh1");
  let release = () => {};
  before.relay.allocate = () => new Promise((done) => release = () => done("failed"));
  const pending = before.allocate().catch(() => null); // never ACKed: the service dies here
  while (status(before) !== "ALLOCATING") await new Promise((r) => setTimeout(r, 5));
  before.stop();
  const again = openDb(path);
  const after = await new Rig(["gh1"], again, cfg, before.clock.ms + 3 * DAY * 1000).start();
  try {
    after.tokens = before.tokens;
    assert.equal((await after.allocate(after.request(1))).status, 503); // silent for three days: not "up"
    after.relay.unreachable = true;
    await reap(after.svc);
    assert.equal(status(after), "ORPHANED");
    after.relay.unreachable = false;
    after.advance(1); // the back-off
    await reap(after.svc);
    assert.deepEqual(after.relay.killed.at(-1), { host: "gh1", slot: 0 });
    assert.equal(status(after), "FAILED");
    assert.deepEqual(after.relay.wrong, []);
    after.tokens.set("gh1:0", secret()); // the agent respawned the killed slot
    await after.register("gh1");
    assert.equal((await after.allocate()).status, 200);
    assert.equal(after.relay.sent[0].slot, 0);
  } finally {
    after.stop();
    release();
    await pending;
    db.close();
    again.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

scenario("an orphan whose process has already gone needs no kill", ["gh1"], async (rig) => {
  await allocated(rig);
  rig.svc.db.prepare("UPDATE matches SET status = 'ORPHANED'").run();
  rig.tokens.set("gh1:0", secret());
  await rig.register("gh1");
  assert.equal(status(rig), "FAILED");
});

scenario("a silent agent loses its matches after 60 s although the process still beats", ["gh1"], async (rig) => {
  await allocated(rig);
  for (let s = 5; s <= 55; s += 5) {
    rig.advance(5);
    assert.equal((await rig.post("heartbeat", F.heartbeat)).status, 204);
    sweep(rig.svc);
  }
  assert.equal(status(rig), "ALLOCATED");
  rig.advance(5);
  await rig.post("heartbeat", F.heartbeat);
  sweep(rig.svc);
  assert.equal(status(rig), "CRASHED");
});

scenario("finished matches, results and report keys go after 14 days; live and gave-up rows stay", ["gh1"],
  async (rig) => {
    await allocated(rig);
    await rig.post("report", F.report);
    await rig.post("result", F.result);
    await pump(rig.svc);
    rig.svc.db.prepare("INSERT INTO dead_letter VALUES ('old', 'match_result', '{}', 9, 0, 0, 1)").run();
    rig.advance(14 * DAY - 1);
    await rig.register("gh1");
    assert.equal((await rig.allocate(rig.request(1))).status, 200);
    sweep(rig.svc);
    assert.deepEqual([count(rig, "matches"), count(rig, "results"), count(rig, "report_keys")], [2, 1, 1]);
    rig.advance(2);
    await rig.post("heartbeat", F.heartbeat, rig.processToken(), uuid(1));
    await rig.register("gh1", [0, 1]);
    sweep(rig.svc);
    assert.deepEqual([count(rig, "matches"), count(rig, "results"), count(rig, "report_keys")], [1, 0, 0]);
    assert.equal(count(rig, "dead_letter"), 1);
  });

scenario("a chunked body without Content-Length is limited too", ["gh1"], async (rig) => {
  const answer = await new Promise<number>((done, fail) => {
    const req = request(`${rig.base}/v1/agents/gh1/register`, {
      method: "POST",
      headers: { authorization: `Bearer ${rig.cfg.hosts.get("gh1")!.agentSecret}`, "content-type": "application/json" },
    }, (res) => done(res.statusCode!));
    req.on("error", fail);
    for (let i = 0; i < 70; i++) req.write("x".repeat(1024));
    req.end();
  });
  assert.equal(answer, 413);
});

scenario("an empty bearer is refused even if an agent registered the hash of nothing", ["gh1"], async (rig) => {
  rig.tokens.set("gh1:0", "");
  await allocated(rig);
  assert.equal((await rig.call("POST", `/v1/matches/${F.match_id}/heartbeat`, "", F.heartbeat)).status, 401);
  assert.equal(sha256Hex("").length, 64);
});

test("the retention is a configured number of days, 14 by default", () => {
  const env: Record<string, string> = {
    FM_HOSTS: JSON.stringify([{ name: "gh1", region: "eu-central", domain: "d", ip: "i", relay_url: "http://r" }]),
    FM_AGENT_SECRET_GH1: secret(), FM_NAKAMA_SECRET: secret(), FM_ADMIN_TOKEN: secret(), FM_DB_PATH: ":memory:",
    FM_NAKAMA_URL: "http://n", FM_NAKAMA_HTTP_KEY: secret(), PW_JOIN_KEY_CURRENT: secret(),
  };
  assert.equal(loadConfig(env).retentionDays, 14);
  assert.equal(loadConfig({ ...env, FM_RETENTION_DAYS: "3" }).retentionDays, 3);
  assert.throws(() => loadConfig({ ...env, FM_RETENTION_DAYS: "0" }), /FM_RETENTION_DAYS/);
  assert.equal(loadConfig(env).endedKillAfterS, 900);
  assert.equal(loadConfig({ ...env, FM_ENDED_KILL_AFTER_S: "1200" }).endedKillAfterS, 1200);
  assert.throws(() => loadConfig({ ...env, FM_ENDED_KILL_AFTER_S: "600" }), /FM_ENDED_KILL_AFTER_S/);
});

test("a register from just before the restart does not count: allocation waits for a new one", async () => {
  const db = openDb(":memory:");
  const cfg = config(["gh1"]);
  const before = await new Rig(["gh1"], db, cfg).start();
  await before.register("gh1");
  before.stop();
  const after = await new Rig(["gh1"], db, cfg, before.clock.ms + 1000).start();
  try {
    after.tokens = before.tokens;
    assert.equal((await after.allocate()).status, 503);
    await after.register("gh1");
    assert.equal((await after.allocate()).status, 200);
  } finally {
    after.stop();
  }
});
