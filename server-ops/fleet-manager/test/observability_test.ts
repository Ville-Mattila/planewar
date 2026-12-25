// NET-35: every 04 s14 metric is in the scrape of a real agent and FleetManager and on a panel; no panel or rule asks for
// anything the scrape lacks; a staged failure meets each alert's condition. Match series come from
// fixtures/match_push.json, a push of the real `MatchMetrics` (test_server_metrics.gd holds the two together).
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, utimesSync, writeFileSync } from "node:fs";
import type { AddressInfo } from "node:net";
import { join } from "node:path";
import { after, before, describe, test } from "node:test";
import { startAgent } from "../src/agent/agent.ts";
import { parsePush } from "../src/agent/metrics.ts";
import { pump } from "../src/forwarder.ts";
import { opsMetrics, refreshCerts } from "../src/ops.ts";
import { resultHash } from "../src/requests.ts";
import { LOG_UPLOAD_STAMP, RESTORE_DRILL_STAMP } from "../src/ops_metrics.ts";
import { AgentRig, fileJournal, until } from "./agent_rig.ts";
import {
  ALERTS, DASHBOARD, DOC, docMetrics, docRow, evaluate, fires, metricsOf, parseScrape, queryProblems, rules,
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

async function crashReport(): Promise<number> {
  const r = await fetch(`http://127.0.0.1:${(rig.fm!.address() as AddressInfo).port}/v1/crash`, {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ build_id: "0.1.0+0/0a1b2c3d", platform: "windows", signal: "unclean_exit",
      log_tail: "ERROR: boom", session_kind: "offline" }),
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
  rig.fmCfg.crashDir = join(rig.dir, "crash");
  await rig.start();
  await rig.warm();
  rig.agent.metrics.disk = () => 40;
  for (const name of [LOG_UPLOAD_STAMP, RESTORE_DRILL_STAMP]) stamp(opsDir(), name, 3600);
  stamp(stateDir(), LOG_UPLOAD_STAMP, 3600);
  await refreshCerts(rig.svc!, async () => Math.floor(Date.now() / 1000) + 60 * DAY);
  slotToken = rig.pool.procs.get(0)!.token;
  assert.equal(await push(withTick(18)), 204);
  assert.equal(await crashReport(), 204);
  healthy = await scrape();
});
after(() => rig.stop());

const rule = (uid: string): Rule => rules(ALERTS).find((r) => r.uid === uid)!;
const staged = new Set<string>();

/** The rules NET-44 switches on: their stamps are written by jobs it builds. */
const PAUSED = ["pw-log-upload-control", "pw-log-upload-game", "pw-restore-drill"];
/** The rule as it behaves once switched on. */
const live = (uid: string): Rule => ({ ...rule(uid), paused: PAUSED.includes(uid) ? false : rule(uid).paused });

/** Quiet again at the first evaluation after the failure is gone. */
function assertClears(uid: string, broken: Series[], restored: Series[]): void {
  const r = live(uid);
  const now = Date.now() / 1000;
  const lasted = [{ t: now - r.forS - 10, series: broken }, { t: now - 10, series: broken }];
  assert.equal(fires(r, lasted), true, `${uid} was not firing`);
  assert.equal(fires(r, [...lasted, { t: now, series: restored }]), false, `${uid} did not clear`);
}

/** Quiet while healthy, quiet after a blip shorter than "for", firing once the failure has lasted it. */
function assertFires(uid: string, broken: Series[]): void {
  const r = live(uid);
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
    const ids = DASHBOARD.panels.map((p: any) => p.id);
    assert.equal(new Set(ids).size, ids.length);
  });

  test("no rule asks for a metric or label the scrape does not produce", () => {
    for (const r of rules(ALERTS)) {
      assert.deepEqual(queryProblems(r.expr, "", healthy), [], r.uid);
      assert.ok(!metricsOf(r.expr).some((n) => n.startsWith("nakama_")), r.uid);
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
  });

  test("each rule has its limit, duration and no-data state, and only the three of NET-44 are paused", () => {
    const want: Record<string, [string, number, number, string]> = {
      "pw-no-warm": ["lt", 1, 30, "Alerting"],
      "pw-slow-tick": ["gt", 25, 120, "OK"],
      "pw-dead-letter": ["gt", 0, 600, "OK"],
      "pw-host-down": ["lt", 1, 60, "Alerting"],
      "pw-cert": ["lt", 7 * DAY, 3600, "OK"],
      "pw-disk-game": ["gt", 80, 300, "OK"],
      "pw-disk-control": ["gt", 80, 300, "OK"],
      "pw-log-upload-game": ["gt", 26 * 3600, 300, "OK"],
      "pw-log-upload-control": ["gt", 26 * 3600, 300, "OK"],
      "pw-restore-drill": ["gt", 35 * DAY, 3600, "OK"],
    };
    assert.deepEqual(Object.fromEntries(rules(ALERTS).map((r) => [r.uid, [r.op, r.threshold, r.forS, r.noData]])), want);
    assert.deepEqual(rules(ALERTS).filter((r) => r.paused).map((r) => r.uid).sort(), PAUSED);
    // A silent FleetManager is itself the failure these two watch for.
    const now = Date.now() / 1000;
    for (const r of rules(ALERTS)) {
      const silent = [{ t: now - r.forS, series: [] }, { t: now, series: [] }];
      assert.equal(fires(r, silent), ["pw-no-warm", "pw-host-down"].includes(r.uid), r.uid);
    }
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

  test("a push of more than 600 samples is refused", async () => {
    const samples = (n: number) => Array.from({ length: n }, (_, i) =>
      ["pw_commands_total", { kind: "k", result: [...String(i)].map((d) => "abcdefghij"[Number(d)]).join("") }, 1]);
    assert.ok(parsePush({ match_id: "", samples: samples(600) }));
    assert.equal(parsePush({ match_id: "", samples: samples(601) }), null);
    assert.equal(await push({ match_id: "", samples: samples(601) }), 400);
  });

  test("a new process in the slot does not inherit its predecessor's series", async () => {
    const before = rig.pool.procs.get(3)!;
    assert.equal(await push(PUSH, 3, before.token), 204);
    const of3 = async (): Promise<boolean> =>
      (await scrape()).some((s) => s.name === "pw_clients" && s.labels.process === "3");
    assert.ok(await of3());
    await rig.poke(3, "exit", { code: 1 });
    await until("a new process in slot 3", async () => {
      const now = rig.pool.procs.get(3);
      return now !== undefined && now.tag !== before.tag && now.ready;
    }, 30_000);
    assert.ok(!(await of3()), "the old process's series are still there");
    await until("the pool is warm again", async () => (await rig.fmGet("/v1/health")).warm_total === 7);
  });

  test("an unset FM_CERT_DOMAINS is said once", async () => {
    const said: string[] = [];
    const svc = { ...rig.svc!, cfg: { ...rig.svc!.cfg, certDomains: [] }, log: (event: string) => void said.push(event) };
    await refreshCerts(svc, async () => 0);
    await refreshCerts(svc, async () => 0);
    assert.deepEqual(said, ["cert_domains_unset"]);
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
    const broken = await scrape();
    assertFires("pw-slow-tick", broken);
    assert.equal(await push(withTick(18)), 204);
    assertClears("pw-slow-tick", broken, await scrape());
  });

  test("disks fill up", async () => {
    rig.agent.metrics.disk = () => 81;
    const game = await scrape();
    assertFires("pw-disk-game", game);
    rig.agent.metrics.disk = () => 80;
    assertClears("pw-disk-game", game, await scrape());
    rig.agent.metrics.disk = () => 40;
    const control = parseScrape(opsMetrics(rig.svc!, () => 81).join("\n"));
    assertFires("pw-disk-control", control);
    assertClears("pw-disk-control", control, parseScrape(opsMetrics(rig.svc!, () => 80).join("\n")));
  });

  test("certificate with 3 days left, and one that cannot be read", async () => {
    const inDays = (d: number) => async () => Math.floor(Date.now() / 1000) + d * DAY;
    await refreshCerts(rig.svc!, inDays(3));
    const broken = await scrape();
    assertFires("pw-cert", broken);
    await refreshCerts(rig.svc!, async () => null);
    assertFires("pw-cert", await scrape()); // the last date it saw is kept
    await refreshCerts(rig.svc!, inDays(60));
    assertClears("pw-cert", broken, await scrape());

    rig.fmCfg.certDomains = [...CERT_DOMAINS, "never.example"];
    await refreshCerts(rig.svc!, async (d) => d === "never.example" ? null : inDays(60)());
    const unread = await scrape();
    assert.equal(unread.find((s) => s.name === "fm_cert_expiry_timestamp_seconds"
      && s.labels.domain === "never.example")?.value, 0);
    assertFires("pw-cert", unread);
    await refreshCerts(rig.svc!, inDays(60));
    assertClears("pw-cert", unread, await scrape());
    rig.fmCfg.certDomains = CERT_DOMAINS;
  });

  test("log uploads and the restore drill stop", async () => {
    stamp(stateDir(), LOG_UPLOAD_STAMP, 27 * 3600);
    stamp(opsDir(), LOG_UPLOAD_STAMP, 27 * 3600);
    stamp(opsDir(), RESTORE_DRILL_STAMP, 36 * DAY);
    const broken = await scrape();
    for (const uid of PAUSED) assertFires(uid, broken);
    stamp(stateDir(), LOG_UPLOAD_STAMP, 3600);
    for (const name of [LOG_UPLOAD_STAMP, RESTORE_DRILL_STAMP]) stamp(opsDir(), name, 3600);
    const restored = await scrape();
    for (const uid of PAUSED) assertClears(uid, broken, restored);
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
    const broken = await scrape();
    assertFires("pw-dead-letter", broken);
    rig.svc!.db.exec("DELETE FROM dead_letter"); // the operator has dealt with it
    rig.nakama.down = false;
    rig.clockOffsetMs = 0;
    assertClears("pw-dead-letter", broken, await scrape());
  });

  test("the host is drained: no warm process is left", async () => {
    assert.equal(await rig.fmPost("/v1/hosts/gh1/drain", rig.fmCfg.adminToken, { grace_s: 2400 }), 202);
    await until("no warm process", async () => (await rig.fmGet("/v1/health")).warm_total === 0);
    const broken = await scrape();
    assertFires("pw-no-warm", broken);
    assert.equal(await rig.fmPost("/v1/hosts/gh1/undrain", rig.fmCfg.adminToken, {}), 204);
    await until("a warm process again", async () => (await rig.fmGet("/v1/health")).warm_total > 0, 30_000);
    assertClears("pw-no-warm", broken, await scrape());
  });

  test("the agent stops: the host is down", async () => {
    await rig.agent.stop();
    rig.clockOffsetMs += 61_000;
    const broken = parseScrape(await fmScrape());
    assertFires("pw-host-down", broken);
    rig.agent = await startAgent(rig.cfg, fileJournal(rig.dir), () => {});
    await until("the host is registered again", async () => /^fm_host_up\{host="gh1"\} 1$/m.test(await fmScrape()));
    assertClears("pw-host-down", broken, parseScrape(await fmScrape()));
  });

  test("every rule has had its failure", () => {
    assert.deepEqual([...staged].sort(), rules(ALERTS).map((r) => r.uid).sort());
  });
});
