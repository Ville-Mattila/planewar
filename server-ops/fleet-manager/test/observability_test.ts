// NET-35: every 04 s14 metric is in the scrape of a real agent and FleetManager and on a panel; no panel or rule asks for
// anything the scrape lacks; a staged failure meets each alert's condition. Match series come from
// fixtures/match_push.json, a push of the real `MatchMetrics` (test_server_metrics.gd holds the two together).
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, utimesSync, writeFileSync } from "node:fs";
import type { AddressInfo } from "node:net";
import { join } from "node:path";
import { after, before, describe, test } from "node:test";
import { parsePush } from "../src/agent/metrics.ts";
import { pump } from "../src/forwarder.ts";
import { opsMetrics, refreshCerts } from "../src/ops.ts";
import { resultHash } from "../src/requests.ts";
import { LOG_UPLOAD_STAMP, RESTORE_DRILL_STAMP } from "../src/ops_metrics.ts";
import { AgentRig, until } from "./agent_rig.ts";
import {
  ALERTS, DASHBOARD, DOC, PENDING, docMetrics, docRow, evaluate, fires, metricsOf, parseScrape, queryProblems, rules,
  targets, type Rule, type Series,
} from "./observability_lib.ts";
import { F, uuid } from "./rig.ts";

const PUSH = JSON.parse(readFileSync(new URL("./fixtures/match_push.json", import.meta.url), "utf8"));
const DAY = 86_400;
const CERT_DOMAINS = ["fleet.eu.example"];

const rig = new AgentRig();
let healthy: Series[] = [];
let slotToken = "";

const agentUrl = (path: string): string => `http://127.0.0.1:${rig.agent.port}${path}`;
const fmScrape = async (): Promise<string> =>
  (await fetch(`http://127.0.0.1:${(rig.fm!.address() as AddressInfo).port}/metrics`)).text();

async function push(body: unknown, slot = 0, token = slotToken): Promise<number> {
  const r = await fetch(agentUrl(`/slots/${slot}/metrics`), {
    method: "POST", body: typeof body === "string" ? body : JSON.stringify(body),
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
  });
  await r.body?.cancel();
  return r.status;
}

/** The fixture with the whole tick's p95 set to `ms`: the recorded value is a loaded development machine's. */
function withTick(ms: number): any {
  const body = structuredClone(PUSH);
  for (const s of body.samples) {
    if (s[0] === "pw_tick_ms" && s[1].phase === "total" && s[1].quantile === "0.95") s[2] = ms;
  }
  return body;
}

/** Both scrapes, as Prometheus would hold them. */
async function scrape(): Promise<Series[]> {
  const agent = await (await fetch(agentUrl("/metrics"))).text();
  // FleetManager reads the real disk of the machine that runs this; the control host's is healthy unless a test says so.
  return parseScrape(`${agent}\n${await fmScrape()}`)
    .map((s) => s.name === "fm_disk_used_pct" ? { ...s, value: 40 } : s);
}

function stamp(dir: string, name: string, ageS: number): void {
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, name), "");
  const at = Date.now() / 1000 - ageS;
  utimesSync(join(dir, name), at, at);
}

const opsDir = (): string => rig.fmCfg.opsDir!;
const stateDir = (): string => rig.cfg.stateDir;

before(async () => {
  rig.fmCfg.opsDir = join(rig.dir, "ops");
  rig.fmCfg.certDomains = CERT_DOMAINS;
  await rig.start();
  await rig.warm();
  rig.agent.metrics.disk = () => 40;
  for (const name of [LOG_UPLOAD_STAMP, RESTORE_DRILL_STAMP]) stamp(opsDir(), name, 3600);
  stamp(stateDir(), LOG_UPLOAD_STAMP, 3600);
  await refreshCerts(rig.svc!, async () => Math.floor(Date.now() / 1000) + 60 * DAY);
  slotToken = rig.pool.procs.get(0)!.token;
  assert.equal(await push(withTick(18)), 204);
  healthy = await scrape();
});
after(() => rig.stop());

const rule = (uid: string): Rule => rules(ALERTS).find((r) => r.uid === uid)!;
const staged = new Set<string>();

/** Quiet while healthy, quiet after a blip shorter than "for", firing once the failure has lasted it. */
function assertFires(uid: string, broken: Series[]): void {
  const r = rule(uid);
  const now = Date.now() / 1000;
  assert.ok(evaluate(r.expr, broken, now).size > 0, `${uid}: no series`);
  assert.equal(fires(r, [{ t: now - r.forS, series: healthy }, { t: now, series: healthy }]), false, `${uid} healthy`);
  assert.equal(fires(r, [{ t: now - r.forS, series: healthy }, { t: now, series: broken }]), r.forS === 0, `${uid} blip`);
  assert.equal(fires(r, [{ t: now - r.forS, series: broken }, { t: now, series: broken }]), true, `${uid} failure`);
  staged.add(uid);
}

describe("04 s14 coverage", () => {
  test("every match and fleet metric is scraped with its labels and is on a panel", () => {
    const wanted = docMetrics(DOC);
    assert.equal(wanted.length, 20, "04 s14 gained or lost a metric: the scrape and the dashboard must follow");
    const queried = new Set(targets(DASHBOARD).flatMap((t) => metricsOf(t.expr)));
    for (const { name, labels } of wanted) {
      // fm_allocation_latency_ms is exported as its sum and count.
      const names = [name, `${name}_sum`, `${name}_count`].filter((n) => healthy.some((s) => s.name === n));
      assert.ok(names.length > 0, `${name} is not scraped`);
      for (const n of names) assert.ok(queried.has(n), `${n} is on no panel`);
      for (const [key, values] of Object.entries(labels)) {
        for (const n of names) assert.ok(healthy.some((s) => s.name === n && key in s.labels), `${n} lacks ${key}`);
        for (const v of values) assert.ok(healthy.some((s) => s.name === name && s.labels[key] === v), `${name} ${key}=${v}`);
      }
    }
  });

  test("the Nakama, crash and client telemetry rows have panels", () => {
    const queried = new Set(targets(DASHBOARD).flatMap((t) => metricsOf(t.expr)));
    for (const n of ["nakama_sessions", "nakama_matchmaker_tickets", "nakama_latency_sum", "fm_crash_reports_total"]) {
      assert.ok(queried.has(n), `${n} is on no panel`);
    }
    const note = DASHBOARD.panels.filter((p: any) => p.type === "text").map((p: any) => p.options.content).join(" ");
    const fields = [...docRow(DOC, "Client telemetry").matchAll(/`([a-z0-9_/]+)`/g)].map((m) => m[1]);
    assert.ok(fields.length >= 9, `fields read from 04 s14: ${fields}`);
    for (const f of fields) for (const part of f.split("/")) assert.ok(note.includes(part), `telemetry ${part} on no panel`);
  });
});

describe("dashboard and rules against the scrape", () => {
  test("no panel asks for a metric or label the scrape does not produce", () => {
    for (const t of targets(DASHBOARD)) assert.deepEqual(queryProblems(t.expr, t.legend, healthy), [], t.panel);
    for (const name of Object.keys(PENDING)) {
      assert.ok(!healthy.some((s) => s.name === name), `${name} is produced now: take it out of PENDING`);
    }
    const ids = DASHBOARD.panels.map((p: any) => p.id);
    assert.equal(new Set(ids).size, ids.length);
  });

  test("no rule asks for a metric or label the scrape does not produce", () => {
    for (const r of rules(ALERTS)) {
      assert.deepEqual(queryProblems(r.expr, "", healthy), [], r.uid);
      assert.ok(!metricsOf(r.expr).some((n) => n in PENDING || n.startsWith("nakama_")), r.uid);
      assert.ok(evaluate(r.expr, healthy, Date.now() / 1000).size > 0, `${r.uid} has no series when healthy`);
    }
  });

  test("the check refuses unknown names, labels and values", () => {
    for (const expr of ["pw_tick_msec", 'pw_tick_ms{phases="sim"}', 'pw_tick_ms{phase="render"}',
      "sum by (player) (pw_clients)", "up"]) {
      assert.notDeepEqual(queryProblems(expr, "", healthy), [], expr);
    }
    assert.notDeepEqual(queryProblems("pw_clients", "{{name}}", healthy), []);
    assert.throws(() => evaluate("rate(pw_clients[1m])", healthy, 0));
  });

  test("every alert of 04 s14 has its rules", () => {
    const listed = docRow(DOC, "Alerts").split("; ");
    const by: [RegExp, string[]][] = [
      [/^warm processes = 0 for 30 s/, ["pw-no-warm"]],
      [/^p95 tick > 25 ms for 2 min/, ["pw-slow-tick"]],
      [/^result dead-letter > 0 for 10 min/, ["pw-dead-letter"]],
      [/^host down/, ["pw-host-down"]],
      [/^certificate expiry < 7 d/, ["pw-cert"]],
      [/^disk > 80 %/, ["pw-disk-game", "pw-disk-control"]],
      [/^daily log upload failed/, ["pw-log-upload-game", "pw-log-upload-control"]],
      [/^last successful restore drill > 35 days ago/, ["pw-restore-drill"]],
    ];
    assert.equal(listed.length, by.length, "04 s14 gained or lost an alert");
    for (const [i, [text]] of by.entries()) assert.match(listed[i], text);
    assert.deepEqual(rules(ALERTS).map((r) => r.uid).sort(), by.flatMap(([, uids]) => uids).sort());
    for (const [uid, forS, limit] of [["pw-no-warm", 30, 1], ["pw-slow-tick", 120, 25], ["pw-dead-letter", 600, 0]] as const) {
      assert.deepEqual([rule(uid).forS, rule(uid).threshold], [forS, limit], uid);
    }
    assert.equal(rule("pw-cert").threshold, 7 * DAY);
    assert.equal(rule("pw-restore-drill").threshold, 35 * DAY);
  });
});

describe("the push intake", () => {
  test("takes only the process in the slot, and only the table", async () => {
    assert.equal(await push(PUSH, 0, "wrong"), 401);
    assert.equal(await push(PUSH, 1), 401, "another process's slot");
    assert.equal(await push(PUSH, 0, rig.cfg.agentSecret), 401);
    for (const sample of [["pw_tick_ms", { phase: "sim" }, 1], ["pw_player_name", {}, 1], ["pw_clients", { name: "a" }, 1],
      ["pw_rtt_ms", { slot: "Alice" }, 1], ["pw_commands_total", { kind: "10.0.0.1", result: "x" }, 1],
      ["pw_clients", {}, "1"], ["pw_clients", {}, null]]) {
      assert.equal(await push({ match_id: "", samples: [sample] }), 400, JSON.stringify(sample));
    }
    assert.equal(await push({ match_id: "Alice", samples: [] }), 400);
    assert.equal(await push({ match_id: "", samples: [["pw_clients", {}, 1], ["pw_clients", {}, 2]] }), 400);
    assert.equal(await push("{"), 400);
    assert.equal(await push(`"${"x".repeat(70_000)}"`), 400);
    assert.ok(parsePush(PUSH), "the real push");
  });

  test("the scrape is refused through a proxy, and a silent or ended process leaves it", async () => {
    const proxied = await fetch(agentUrl("/metrics"), { headers: { "x-forwarded-for": "203.0.113.9" } });
    assert.equal(proxied.status, 403);
    assert.equal(await push(withTick(18)), 204);
    assert.ok((await scrape()).some((s) => s.name === "pw_clients"));
    rig.agent.metrics.now = () => Date.now() + 16_000;
    assert.ok(!(await scrape()).some((s) => s.name === "pw_clients"), "stale");
    rig.agent.metrics.now = Date.now;
  });

  test("a spawned process is told where to push", async () => {
    const env = await rig.poke(2, "env");
    assert.equal(env.PW_METRICS_URL, `http://127.0.0.1:${rig.agent.port}/slots/2/metrics`);
  });
});

// In this order: the later failures take the pool and the agent down.
describe("staged failures", () => {
  test("slow tick: a match process pushes a p95 of 60 ms", async () => {
    assert.equal(await push(withTick(60)), 204);
    assertFires("pw-slow-tick", await scrape());
    assert.equal(await push(withTick(18)), 204);
  });

  test("disks fill up", async () => {
    rig.agent.metrics.disk = () => 91;
    assertFires("pw-disk-game", await scrape());
    rig.agent.metrics.disk = () => 40;
    assertFires("pw-disk-control", parseScrape(opsMetrics(rig.svc!, () => 91).join("\n")));
  });

  test("certificate with 3 days left, and one that cannot be read", async () => {
    await refreshCerts(rig.svc!, async () => Math.floor(Date.now() / 1000) + 3 * DAY);
    assertFires("pw-cert", await scrape());
    await refreshCerts(rig.svc!, async () => null);
    assertFires("pw-cert", await scrape()); // the last date it saw is kept
  });

  test("log uploads and the restore drill stop", async () => {
    stamp(stateDir(), LOG_UPLOAD_STAMP, 2 * DAY);
    stamp(opsDir(), LOG_UPLOAD_STAMP, 2 * DAY);
    stamp(opsDir(), RESTORE_DRILL_STAMP, 36 * DAY);
    const broken = await scrape();
    for (const uid of ["pw-log-upload-game", "pw-log-upload-control", "pw-restore-drill"]) assertFires(uid, broken);
  });

  test("Nakama refuses a result until it is a dead letter", async () => {
    rig.nakama.down = true;
    assert.equal(await rig.allocate(1), 200);
    const body = { ...F.result, replay_object: "", result_hash: resultHash(uuid(1), F.result.tick, F.result.winner_team, F.result.players) };
    assert.equal(await rig.fmPost(`/v1/matches/${uuid(1)}/result`, rig.cfg.agentSecret, body), 200);
    await until("a dead letter", async () => {
      rig.clockOffsetMs += 20_000;
      await pump(rig.svc!);
      return /^fm_dead_letter [1-9]/m.test(await fmScrape());
    });
    assertFires("pw-dead-letter", await scrape());
    rig.clockOffsetMs = 0;
  });

  test("the host is drained: no warm process is left", async () => {
    assert.equal(await rig.fmPost("/v1/hosts/gh1/drain", rig.fmCfg.adminToken, { grace_s: 2400 }), 202);
    await until("no warm process", async () => (await rig.fmGet("/v1/health")).warm_total === 0);
    assertFires("pw-no-warm", await scrape());
  });

  test("the agent stops: the host is down", async () => {
    await rig.agent.stop();
    rig.clockOffsetMs += 61_000;
    assertFires("pw-host-down", parseScrape(await fmScrape()));
  });

  test("every rule has had its failure", () => {
    assert.deepEqual([...staged].sort(), rules(ALERTS).map((r) => r.uid).sort());
  });
});
