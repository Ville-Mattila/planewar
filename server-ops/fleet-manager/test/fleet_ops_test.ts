// NET-28, the operational half of the contract: dead-letter forwarding, metrics, restart, logging, configuration and
// the outbound HTTP clients. Run: npm test (no install).
import { test } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { loadConfig } from "../src/config.ts";
import { pump } from "../src/forwarder.ts";
import { sha256Hex } from "../src/http.ts";
import { sweep } from "../src/matches.ts";
import { httpNakama, httpRelay } from "../src/outbound.ts";
import { openDb } from "../src/service.ts";
import { F, Rig, config, scenario, secret, uuid } from "./rig.ts";

scenario("forwarding: 5 attempts with backoff, dead letter, every minute for 7 days", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  rig.nakama.down = true;
  await rig.post("result", F.result);
  const at: number[] = [];
  const start = rig.clock.ms;
  for (let s = 0; s <= 15; s++) {
    const before = rig.nakama.calls.length;
    await pump(rig.svc);
    if (rig.nakama.calls.length > before) at.push((rig.clock.ms - start) / 1000);
    rig.advance(1);
  }
  assert.deepEqual(at, [0, 1, 3, 7, 15]);
  const rows = (t: string) => (rig.svc.db.prepare(`SELECT COUNT(*) AS n FROM ${t}`).get() as any).n;
  assert.deepEqual([rows("outbox"), rows("dead_letter")], [0, 1]);
  const metrics = await rig.call("GET", "/metrics", "");
  assert.match(metrics.text, /^fm_dead_letter 1$/m);
  rig.advance(60);
  await pump(rig.svc);
  assert.equal(rig.nakama.calls.length, 6);
  rig.nakama.down = false;
  rig.advance(60);
  await pump(rig.svc);
  assert.deepEqual([rig.nakama.calls.length, rows("dead_letter")], [7, 0]);
  rig.nakama.down = true;
  rig.svc.db.prepare("INSERT INTO dead_letter VALUES ('old', 'match_result', '{}', 9, 0, ?, 0)").run(rig.clock.ms);
  rig.advance(7 * 24 * 3600);
  await pump(rig.svc);
  rig.advance(60);
  await pump(rig.svc);
  assert.equal(rig.nakama.calls.length, 8); // one last try, then kept and left alone
  assert.equal(rows("dead_letter"), 1);
});

scenario("metrics are loopback only and never proxied", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  const r = await rig.call("GET", "/metrics", "");
  assert.equal(r.status, 200);
  for (const line of ["fm_warm 6", "fm_playing 0", 'fm_allocations_total{result="ok"} 1', "fm_results_pending 0",
    "fm_hosts_up 1", "fm_allocation_latency_ms_count 1"]) {
    assert.ok(r.text.split("\n").includes(line), line);
  }
  assert.equal((await rig.call("GET", "/metrics", "", undefined, { "x-forwarded-for": "203.0.113.9" })).status, 403);
});

test("state survives a restart; live matches get a fresh heartbeat window, unacked ones are void", async () => {
  const db = openDb(":memory:");
  const cfg = config(["gh1"]);
  const before = await new Rig(["gh1"], db, cfg).start();
  await before.register("gh1");
  await before.allocate();
  const token = before.processToken();
  before.stop();
  db.prepare("UPDATE matches SET last_beat_ms = 0").run();
  db.prepare("INSERT INTO matches SELECT ?, host, 6, ?, 'ALLOCATING', 1, config, request_hash, NULL, 0, 0 FROM matches")
    .run(uuid(1), "ee".repeat(32));
  const after = await new Rig(["gh1"], db, cfg, before.clock.ms + 100_000).start();
  try {
    sweep(after.svc);
    assert.equal((await after.post("heartbeat", F.heartbeat, token)).status, 204);
    assert.equal((db.prepare("SELECT status FROM matches WHERE match_id = ?").get(uuid(1)) as any).status, "FAILED");
  } finally {
    after.stop();
  }
});

scenario("no secret, token or name reaches the log", ["gh1"], async (rig) => {
  await rig.register("gh1");
  rig.relay.answers = ["failed"];
  const r = await rig.allocate();
  await rig.post("result", { ...F.result, result_hash: "0".repeat(64) });
  await rig.post("abort", { reason: 3 });
  const text = rig.logs.join("\n");
  assert.ok(rig.logs.length > 0);
  const secrets = [rig.cfg.nakamaSecret, rig.cfg.adminToken, rig.cfg.hosts.get("gh1")!.agentSecret, rig.processToken(),
    sha256Hex(rig.processToken()), rig.cfg.joinKeys.current.toString("hex"), "Väinö",
    ...Object.values(r.body.tokens as Record<string, string>)];
  for (const s of secrets) assert.ok(!text.includes(s));
});

test("configuration comes from the environment and errors never echo a value", () => {
  const env: Record<string, string> = {
    FM_HOSTS: JSON.stringify([{ name: "gh1", region: "eu-central", domain: "gh1.eu.example", ip: "192.0.2.1",
      relay_url: "http://10.0.0.2:32900/" }]),
    FM_AGENT_SECRET_GH1: secret(), FM_NAKAMA_SECRET: secret(), FM_ADMIN_TOKEN: secret(), FM_DB_PATH: ":memory:",
    FM_NAKAMA_URL: "http://nakama:7350", FM_NAKAMA_HTTP_KEY: secret(), PW_JOIN_KEY_CURRENT: secret(),
  };
  const c = loadConfig(env);
  assert.deepEqual([c.bind, c.port, c.hosts.get("gh1")!.maxActive, c.hosts.get("gh1")!.relayUrl, c.allowTinyTest],
    ["127.0.0.1", 8080, 6, "http://10.0.0.2:32900", false]);
  for (const name of Object.keys(env)) {
    assert.throws(() => loadConfig({ ...env, [name]: "" }), new RegExp(name), name);
  }
  for (const name of ["FM_AGENT_SECRET_GH1", "FM_NAKAMA_SECRET", "FM_ADMIN_TOKEN", "PW_JOIN_KEY_CURRENT"]) {
    assert.throws(() => loadConfig({ ...env, [name]: "zq-short" }), (e: Error) => !e.message.includes("zq-short"), name);
  }
  assert.throws(() => loadConfig({ ...env, FM_HOSTS: env.FM_HOSTS.replace("}]", ',"max_active":7}]') }), /max_active/);
});

test("the HTTP relay and Nakama clients speak to a local stand-in", async () => {
  const seen: { url: string; auth: string; body: string }[] = [];
  let status = 200;
  const server = createServer((req, res) => {
    let body = "";
    req.on("data", (d) => body += d);
    req.on("end", () => {
      seen.push({ url: req.url!, auth: req.headers.authorization ?? "", body });
      res.writeHead(status).end();
    });
  });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const host = { ...config(["gh1"]).hosts.get("gh1")!, relayUrl: base };
  assert.equal(await httpRelay().allocate(host, 3, { config: {} }), "ack");
  status = 400;
  assert.equal(await httpRelay().allocate(host, 3, {}), "refused");
  status = 500;
  assert.equal(await httpRelay().allocate(host, 3, {}), "failed");
  status = 200;
  await httpRelay().kill(host, 3, "cd".repeat(32));
  assert.equal(await httpNakama(base, "k y").rpc("match_result", '{"a":1}'), true);
  assert.deepEqual(seen.map((s) => s.url),
    ["/slots/3/allocate", "/slots/3/allocate", "/slots/3/allocate", "/slots/3/kill",
      "/v2/rpc/match_result?unwrap&http_key=k%20y"]);
  assert.equal(seen[0].auth, `Bearer ${host.agentSecret}`);
  assert.equal(seen[4].body, '{"a":1}');
  server.close();
  server.closeAllConnections();
  assert.equal(await httpNakama(base, "k").rpc("match_result", "{}"), false);
  assert.equal(await httpRelay().allocate(host, 0, {}), "failed");
});
