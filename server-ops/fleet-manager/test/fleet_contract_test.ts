// NET-28 contract tests of the 04 s9.3 API: schemas, allocation (least loaded, 6-active cap, 503, ACK retry), JoinTokens,
// authentication, heartbeat, idempotent result, abort, report. The rest is in fleet_ops_test.ts. Run: npm test.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { pump } from "../src/forwarder.ts";
import { newLedger, uuidBytes, verifyJoinToken } from "../src/join_token.ts";
import { sweep } from "../src/matches.ts";
import { resultHash } from "../src/requests.ts";
import { schemaErrors } from "../src/schema.ts";
import { F, SCHEMA_PATH, clone, scenario, uuid } from "./rig.ts";
import { sha256Hex } from "../src/http.ts";

test("the MatchConfig schema check agrees with the GDScript parser's case table", () => {
  const schema = JSON.parse(readFileSync(SCHEMA_PATH, "utf8"));
  const cases = JSON.parse(readFileSync(
    new URL("../../../godot/test/net/server/fixtures/match_config_cases.json", import.meta.url), "utf8"));
  for (const row of cases.good) assert.deepEqual(schemaErrors({ ...cases.base, ...row.set }, schema), [], row.name);
  for (const row of cases.bad) assert.notDeepEqual(schemaErrors({ ...cases.base, ...row.set }, schema), [], row.name);
  assert.throws(() => schemaErrors(1, { type: "integer", multipleOf: 2 }), /unknown keyword/);
});

test("the result hash is the server's (fixture checked by test_fleet_payloads.gd)", () => {
  assert.equal(resultHash(F.match_id, F.result.tick, 0, F.result.players), F.result.result_hash);
  assert.equal(resultHash(F.match_id, F.result.tick, -1, F.result.players), F.result_hash_no_winner);
  assert.equal(resultHash(F.match_id, F.result.tick, 255, F.result.players), F.result_hash_no_winner);
});

scenario("allocate sends the process a MatchConfig and returns verifiable JoinTokens", ["gh1"], async (rig) => {
  await rig.register("gh1");
  const r = await rig.allocate();
  assert.equal(r.status, 200, r.text);
  assert.deepEqual(rig.relay.sent[0].body,
    { config: F.relay_config, blocks: F.allocate_request.blocks, process_token_hash: sha256Hex(rig.processToken()) });
  assert.equal(r.body.host, "gh1.eu.example");
  assert.deepEqual(r.body.enet, { ip: "192.0.2.1", port: 30000 });
  assert.equal(r.body.ws_url, "wss://gh1.eu.example/m/0");
  assert.equal(r.body.expires_at, rig.clock.ms / 1000 + 90);
  const ledger = newLedger();
  for (const p of F.allocate_request.players) {
    const v = verifyJoinToken(Buffer.from(r.body.tokens[p.user_id], "base64url"), {
      keys: rig.cfg.joinKeys, matchId: uuidBytes(F.match_id), nowS: rig.clock.ms / 1000,
      contentHash: Buffer.from("ab".repeat(32), "hex"), ledger,
    });
    assert.equal(v.result, "OK");
    assert.deepEqual([v.claims!.slot, v.claims!.team, v.claims!.inputClass, v.claims!.displayName],
      [p.slot, p.team, p.input_class, p.display_name]);
    assert.equal(v.claims!.flags, (p.chat_allowed ? 1 : 0) | (p.analytics_opt_out ? 2 : 0)); // 04 s11.1
  }
  // A retry of the same request: same seat, fresh nonces. A different request under the id is refused.
  const retry = await rig.allocate();
  assert.equal(retry.status, 200);
  assert.equal(retry.body.ws_url, r.body.ws_url);
  assert.notEqual(retry.body.tokens[F.allocate_request.players[0].user_id],
    r.body.tokens[F.allocate_request.players[0].user_id]);
  assert.equal(rig.relay.sent.length, 1);
  const other = clone(F.allocate_request);
  other.config.map_id = "anvil";
  assert.equal((await rig.allocate(other)).status, 409);
});

scenario("allocate refuses bad requests without touching a process", ["gh1"], async (rig) => {
  await rig.register("gh1");
  const bad: [string, (b: any) => void][] = [
    ["quick match with a doctrine", (b) => b.players[0].doctrine = 1],
    ["player without user_id", (b) => delete b.players[0].user_id],
    ["user_id not a uuid", (b) => b.players[0].user_id = "nope"],
    ["repeated user_id", (b) => b.players[1].user_id = b.players[0].user_id.toUpperCase()],
    ["repeated slot", (b) => b.players[1].slot = 0],
    ["slot outside the match", (b) => b.players[0].slot = 1],
    ["team outside team_count", (b) => b.players[0].team = 2],
    ["admin role", (b) => b.players[0].role = "admin"],
    ["unknown config key", (b) => b.config.surprise = 1],
    ["players inside config", (b) => b.config.players = []],
    ["foreign match_id in config", (b) => b.config.match_id = uuid(9)],
    ["debug commands", (b) => b.config.debug_commands = true],
    ["tiny_test", (b) => b.config.map_id = "tiny_test"],
    ["no players", (b) => b.players = []],
    ["unknown request key", (b) => b.extra = true],
  ];
  for (const [name, edit] of bad) {
    const body = clone(F.allocate_request);
    edit(body);
    assert.equal((await rig.allocate(body)).status, 400, name);
  }
  assert.equal(rig.relay.sent.length, 0);
});

scenario("allocation picks the least-loaded host", ["gh1", "gh2", "gh3"], async (rig) => {
  await rig.register("gh1", [5, 5, 0, 0, 0, 0, 0]);
  await rig.register("gh2", [5, 0, 0, 0, 0, 0, 0]);
  await rig.register("gh3", [2, 3, 6, 0, 0, 0, 0]);
  const hosts: string[] = [];
  for (let n = 1; n <= 3; n++) {
    assert.equal((await rig.allocate(rig.request(n))).status, 200);
    hosts.push(rig.relay.sent[n - 1].host);
  }
  // gh2 has 1 active; then gh1 and gh2 tie at 2 (name breaks the tie); then gh2 alone is at 2.
  assert.deepEqual(hosts, ["gh2", "gh1", "gh2"]);
});

scenario("a host with 6 active matches is refused although its spare is warm; 503", ["gh1"], async (rig) => {
  await rig.register("gh1", [1, 2, 3, 4, 5, 6, 0]);
  const r = await rig.allocate();
  assert.equal(r.status, 503);
  assert.deepEqual(r.body, { retry_after_ms: 2000 });
  assert.equal(rig.relay.sent.length, 0);
  // ENDED still counts; once that process exits, the next one is allocatable.
  await rig.register("gh1", [1, 2, 3, 4, 5, 7, 0]);
  assert.equal((await rig.allocate()).status, 200);
});

scenario("the cap counts allocations the agent has not reported yet", ["gh1"], async (rig) => {
  await rig.register("gh1");
  const all = await Promise.all([1, 2, 3, 4, 5, 6, 7].map((n) => rig.allocate(rig.request(n))));
  assert.deepEqual(all.map((r) => r.status).sort(), [200, 200, 200, 200, 200, 200, 503]);
  assert.equal(new Set(rig.relay.sent.map((s) => s.slot)).size, 6);
});

scenario("503 with no host, a silent host, a draining host or a foreign region", ["gh1"], async (rig) => {
  assert.equal((await rig.allocate()).status, 503);
  await rig.register("gh1");
  assert.equal((await rig.allocate({ ...clone(F.allocate_request), region: "us-east" })).status, 503);
  rig.advance(31);
  assert.equal((await rig.allocate()).status, 503);
  await rig.register("gh1");
  assert.equal((await rig.call("POST", "/v1/hosts/gh1/drain", rig.cfg.adminToken, { grace_s: 2400 })).status, 202);
  assert.equal((await rig.allocate()).status, 503);
  const fleet = await rig.call("GET", "/v1/fleet", rig.cfg.adminToken);
  assert.deepEqual([fleet.body.hosts[0].draining, fleet.body.hosts[0].warm], [true, 7]);
  assert.equal((await rig.call("POST", "/v1/hosts/gh1/undrain", rig.cfg.adminToken)).status, 204);
  assert.equal((await rig.allocate()).status, 200);
});

scenario("a silent process is killed and another is tried; the second failure fails", ["gh1"], async (rig) => {
  await rig.register("gh1");
  rig.relay.answers = ["failed"];
  assert.equal((await rig.allocate()).status, 200);
  assert.deepEqual(rig.relay.sent.map((s) => s.slot), [0, 1]);
  assert.deepEqual(rig.relay.killed, [{ host: "gh1", slot: 0 }]);
  rig.relay.answers = ["failed", "failed"];
  assert.equal((await rig.allocate(rig.request(1))).status, 503);
  assert.deepEqual(rig.relay.sent.slice(2).map((s) => s.slot), [2, 3]);
  await rig.register("gh1"); // suspects stay out while the same process holds the slot
  assert.equal((await rig.allocate(rig.request(2))).status, 200);
  assert.equal(rig.relay.sent[4].slot, 4);
  rig.relay.answers = ["refused"];
  assert.equal((await rig.allocate(rig.request(3))).status, 400);
  assert.equal(rig.relay.killed.length, 3);
});

scenario("every endpoint refuses a wrong or missing credential", ["gh1", "gh2"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  const { nakamaSecret, adminToken, hosts } = rig.cfg;
  const own = rig.processToken();
  const match = `/v1/matches/${F.match_id}`;
  const cases: [string, string, string[]][] = [
    ["POST", "/v1/allocate", [adminToken, own]],
    ["POST", "/v1/agents/gh1/register", [adminToken, nakamaSecret, hosts.get("gh2")!.agentSecret]],
    ["POST", "/v1/agents/nohost/register", [hosts.get("gh1")!.agentSecret]],
    ["POST", `${match}/heartbeat`, [adminToken, nakamaSecret, rig.token("gh1", 1)]],
    ["POST", `${match}/result`, [adminToken, rig.token("gh1", 1), hosts.get("gh2")!.agentSecret]],
    ["POST", `${match}/abort`, [nakamaSecret, rig.token("gh1", 1)]],
    ["POST", `${match}/report`, [adminToken, rig.token("gh1", 1)]],
    ["POST", `/v1/matches/${uuid(5)}/heartbeat`, [own]],
    ["POST", "/v1/hosts/gh1/drain", [nakamaSecret, own]],
    ["POST", "/v1/hosts/gh1/undrain", [nakamaSecret]],
    ["GET", "/v1/fleet", [own]],
  ];
  for (const [method, path, wrong] of cases) {
    for (const token of ["", "x", ...wrong]) {
      const r = await rig.call(method, path, token, method === "POST" ? {} : undefined, { "x-nakama-request-id": "1" });
      assert.equal(r.status, 401, `${method} ${path}`);
    }
  }
  // Nakama also has to name its request; unauthenticated bodies are never parsed.
  assert.equal((await rig.call("POST", "/v1/allocate", nakamaSecret, F.allocate_request)).status, 401);
  assert.equal((await rig.call("POST", "/v1/allocate", "x", "{not json")).status, 401);
  assert.equal((await rig.call("GET", "/v1/nothing", adminToken)).status, 404);
  assert.equal((await rig.call("GET", "/v1/allocate", nakamaSecret)).status, 405);
});

scenario("bodies are limited in size and must be a JSON object", ["gh1"], async (rig) => {
  const token = rig.cfg.hosts.get("gh1")!.agentSecret;
  const path = "/v1/agents/gh1/register";
  assert.equal((await rig.call("POST", path, token, `{"a":"${"x".repeat(70_000)}"}`)).status, 413);
  assert.equal((await rig.call("POST", path, token, "{not json")).status, 400);
  assert.equal((await rig.call("POST", path, token, "[1]")).status, 400);
  assert.equal((await rig.call("POST", path, token, "{}", { "content-type": "text/plain" })).status, 415);
  assert.equal((await rig.call("POST", path, token, { version: "1", content_hash: "zz", pool: [] })).status, 400);
});

scenario("heartbeat: 204, drain flag, and a match with 3 missed beats is crashed", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  assert.equal((await rig.post("heartbeat", F.heartbeat)).status, 204);
  assert.equal((await rig.post("heartbeat", { ...F.heartbeat, phase: 9 })).status, 400);
  const health = await rig.call("GET", "/v1/health", "");
  assert.deepEqual(health.body, { ok: true, warm_total: 6, playing_total: 1 });
  await rig.call("POST", "/v1/hosts/gh1/drain", rig.cfg.adminToken, {});
  assert.deepEqual((await rig.post("heartbeat", F.heartbeat)).body, { drain_requested: true });
  rig.advance(14);
  sweep(rig.svc);
  assert.equal((await rig.post("heartbeat", F.heartbeat)).status, 200, "14 s of silence is not 3 missed beats");
});

scenario("a lost heartbeat or a replaced process crashes the match and tells Nakama", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate(rig.request(1));
  rig.advance(15);
  sweep(rig.svc);
  assert.equal((await rig.post("heartbeat", F.heartbeat, rig.processToken(), uuid(1))).status, 409);
  await rig.register("gh1");
  await rig.allocate(rig.request(2));
  rig.tokens.delete(`gh1:${rig.relay.sent[1].slot}`); // the agent respawned that slot
  await rig.register("gh1");
  await pump(rig.svc);
  assert.deepEqual(rig.nakama.calls.map((c) => [c.id, c.body.match_id]),
    [["match_aborted", uuid(1)], ["match_aborted", uuid(2)]]);
});

scenario("result is forwarded once however often it is posted", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  const first = await rig.post("result", F.result);
  assert.deepEqual([first.status, first.body], [200, { accepted: true }]);
  await pump(rig.svc);
  const second = await rig.post("result", F.result);
  assert.deepEqual([second.status, second.body], [200, { accepted: true }]);
  await pump(rig.svc);
  assert.equal(rig.nakama.calls.length, 1);
  assert.equal(rig.nakama.calls[0].id, "match_result");
  assert.deepEqual(rig.nakama.calls[0].body,
    { match_id: F.match_id, map_id: "cradle", ended_at: rig.clock.ms / 1000, ...F.result });
  assert.equal((await rig.post("heartbeat", F.heartbeat)).status, 204);
});

scenario("a result cannot claim what was not allocated", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  const bad: [string, (b: any) => void][] = [
    ["wrong hash", (b) => b.result_hash = "0".repeat(64)],
    ["edited score", (b) => b.players[0].score_pilot++],
    ["another user", (b) => b.players[0].user_id = uuid(7)],
    ["user on a bot slot", (b) => b.players[3].user_id = b.players[0].user_id],
    ["other mode", (b) => b.mode = "pvp_1v1"],
    ["players out of order", (b) => b.players.reverse()],
    ["missing field", (b) => delete b.players[0].sorties],
    ["structure_value per team", (b) => b.structure_value = [1]],
    ["foreign replay", (b) => b.replay_object = `replays/2026/10/09/${uuid(7)}.pwr`],
  ];
  for (const [name, edit] of bad) {
    const body = clone(F.result);
    edit(body);
    assert.equal((await rig.post("result", body)).status, 400, name);
  }
  assert.equal((await rig.post("result", F.result)).status, 200);
});

scenario("a result spooled after a crash is still accepted from the host's agent", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  rig.advance(61);
  sweep(rig.svc);
  assert.equal((await rig.post("result", F.result, rig.cfg.hosts.get("gh1")!.agentSecret)).status, 200);
  await pump(rig.svc);
  assert.deepEqual(rig.nakama.calls.map((c) => c.id), ["match_result"]); // the unsent match_aborted is withdrawn
});

scenario("abort: the process's is followed by its result, an operator's voids the match", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  assert.equal((await rig.post("abort", { reason: 3 })).status, 204);
  assert.equal((await rig.post("abort", { reason: 3 })).status, 204);
  assert.equal((await rig.post("result", F.result)).status, 200);
  await rig.allocate(rig.request(1));
  assert.equal((await rig.post("abort", { reason: 0 }, rig.cfg.adminToken, uuid(1))).status, 204);
  assert.equal(rig.relay.killed.length, 1);
  assert.equal((await rig.post("result", F.result, rig.processToken(), uuid(1))).status, 409);
  assert.equal((await rig.post("abort", { reason: 0 }, rig.cfg.adminToken, uuid(8))).status, 404);
  await pump(rig.svc);
  const aborted = rig.nakama.calls.filter((c) => c.id === "match_aborted").map((c) => c.body);
  assert.deepEqual(aborted, [{ match_id: F.match_id, reason: 3 }, { match_id: uuid(1), reason: 4 }]);
});

scenario("report is queued once, with msg ids as strings", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  assert.equal((await rig.post("report", F.report)).status, 204);
  assert.equal((await rig.post("report", F.report)).status, 204);
  assert.equal((await rig.post("report", { ...F.report, reported_user_id: uuid(7) })).status, 400);
  assert.equal((await rig.post("report", { ...F.report, reporter_user_id: "" })).status, 400);
  assert.equal((await rig.post("report", { ...F.report, chat_msg_ids: [2 ** 60] })).status, 400);
  await pump(rig.svc);
  assert.equal(rig.nakama.calls.length, 1);
  const { report_id, ...sent } = rig.nakama.calls[0].body;
  assert.equal(rig.nakama.calls[0].id, "report_submit");
  assert.match(report_id, /^[0-9a-f]{32}$/);
  assert.deepEqual(sent, { match_id: F.match_id, ...F.report, chat_msg_ids: ["13835058055282163713", "42"] });
});

scenario("register answers 204, or tells the agent of a drain and of processes whose match was given up", ["gh1"],
  async (rig) => {
    await rig.register("gh1");
    await rig.allocate();
    await rig.allocate(rig.request(1));
    assert.equal((await rig.register("gh1", [1, 1, 0])).status, 204);
    rig.advance(16);
    sweep(rig.svc); // both crash: no heartbeats
    const hash = (slot: number) => sha256Hex(rig.token("gh1", slot));
    const lost = await rig.register("gh1", [1, 1, 0]);
    assert.deepEqual([lost.status, lost.body], [200, { drain_requested: false, lost: [hash(0), hash(1)] }]);
    await rig.call("POST", "/v1/hosts/gh1/drain", rig.cfg.adminToken, {});
    const both = await rig.register("gh1", [0, 1]); // slot 0 holds the same token: still listed
    assert.deepEqual(Object.keys(both.body), Object.keys(F.register_answer));
    assert.equal(both.body.drain_requested, true);
    rig.tokens.clear(); // new processes: nothing lost any more
    assert.deepEqual((await rig.register("gh1", [0, 0])).body, { drain_requested: true, lost: [] });
  });

scenario("a process that aborted its own match is listed as lost until it exits", ["gh1"], async (rig) => {
  await rig.register("gh1");
  await rig.allocate();
  await rig.post("abort", { reason: 3 });
  assert.deepEqual((await rig.register("gh1", [1])).body.lost, [sha256Hex(rig.token("gh1", 0))]);
});
