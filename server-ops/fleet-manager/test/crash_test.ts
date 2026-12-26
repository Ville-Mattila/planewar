// NET-41: POST /v1/crash. Run: npm test (no install).
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import {
  KEEP_DAYS, MAX_STORED, MAX_TRACKED_IPS, TAIL_MAX_BYTES, clientKey, crashDir, forgetIps, pruneCrashes, take, trackedIps,
} from "../src/crash.ts";
import { sweep } from "../src/matches.ts";
import { MAX_LINES, MAX_LINE_CHARS, scrubTail } from "../src/scrub.ts";
import { HEARTBEAT_LOST_MS, matchRow } from "../src/service.ts";
import { F, Rig, config } from "./rig.ts";

const REPORT = {
  build_id: "0.1.0+0/0a1b2c3d", platform: "windows", signal: "unclean_exit",
  log_tail: "ERROR: boom\n   at: f (res://a.gd:3)", session_kind: "offline",
};

function crashScenario(title: string, run: (rig: Rig, files: () => string[]) => Promise<void>): void {
  test(title, async () => {
    const dir = mkdtempSync(join(tmpdir(), "pw-crash-"));
    const rig = await new Rig(["gh1"], undefined, { ...config(["gh1"]), crashDir: dir }).start();
    const files = (): string[] => {
      try {
        return readdirSync(crashDir(rig.svc));
      } catch {
        return [];
      }
    };
    try {
      await run(rig, files);
    } finally {
      rig.stop();
      rmSync(dir, { recursive: true, force: true });
    }
  });
}

const send = (rig: Rig, body: unknown, from?: string) =>
  rig.call("POST", "/v1/crash", "", body, from ? { "x-forwarded-for": from } : {});

crashScenario("one report is one stored file with the five fields and no account, device or address", async (rig, files) => {
  const r = await send(rig, REPORT, "203.0.113.9");
  assert.equal(r.status, 204);
  assert.equal(files().length, 1);
  const stored = JSON.parse(readFileSync(join(crashDir(rig.svc), files()[0]), "utf8"));
  assert.deepEqual(Object.keys(stored).sort(),
    ["build_id", "log_tail", "platform", "received_at", "session_kind", "signal"]);
  assert.equal(stored.log_tail, REPORT.log_tail);
  assert.ok(!JSON.stringify(stored).includes("203.0.113.9"));
  assert.ok(!rig.logs.join("").includes("203.0.113.9"));
});

crashScenario("the 11th report from one IP within an hour is refused; another IP and the next hour are not",
  async (rig, files) => {
    for (let i = 0; i < 10; i++) assert.equal((await send(rig, REPORT, "203.0.113.9")).status, 204);
    const eleventh = await send(rig, REPORT, "203.0.113.9");
    assert.equal(eleventh.status, 429);
    assert.equal(files().length, 10);
    // A caller cannot pick its own key: only the entry Caddy appended counts.
    assert.equal((await send(rig, REPORT, "198.51.100.1, 203.0.113.9")).status, 429);
    assert.equal((await send(rig, REPORT, "203.0.113.10")).status, 204);
    rig.advance(3599);
    assert.equal((await send(rig, REPORT, "203.0.113.9")).status, 429);
    rig.advance(2);
    assert.equal((await send(rig, REPORT, "203.0.113.9")).status, 204);
  });

crashScenario("refused requests count against the limit too", async (rig, files) => {
  for (let i = 0; i < 10; i++) assert.equal((await send(rig, { nonsense: 1 })).status, 400);
  assert.equal((await send(rig, REPORT)).status, 429);
  assert.equal(files().length, 0);
});

crashScenario("identity fields, oversized tails and free text are refused and nothing is stored", async (rig, files) => {
  const bad = [
    { ...REPORT, user_id: "u" }, { ...REPORT, device_id: "d" }, { ...REPORT, build_id: "me@example.com" },
    { ...REPORT, platform: "Windows PC" }, { ...REPORT, log_tail: "x".repeat(TAIL_MAX_BYTES + 1) },
    { ...REPORT, log_tail: "ä".repeat(TAIL_MAX_BYTES / 2 + 1) }, { build_id: "0.1.0" },
  ];
  for (const body of bad) assert.equal((await send(rig, body)).status, 400);
  assert.equal(files().length, 0);
  assert.equal((await send(rig, { ...REPORT, log_tail: "x\n".repeat(TAIL_MAX_BYTES / 2) })).status, 204);
});

crashScenario("the web export can post: preflight and CORS headers, and preflights are free", async (rig) => {
  for (let i = 0; i < 12; i++) {
    const pre = await fetch(`${rig.base}/v1/crash`, { method: "OPTIONS" });
    assert.equal(pre.status, 204);
    assert.equal(pre.headers.get("access-control-allow-origin"), "*");
    assert.equal(pre.headers.get("access-control-allow-headers"), "content-type");
  }
  assert.equal((await send(rig, REPORT)).status, 204);
  assert.equal((await rig.call("GET", "/v1/crash", "")).status, 405);
  assert.match((await rig.call("GET", "/metrics", "")).text,
    /^fm_crash_reports_total\{platform="windows",build="0\.1\.0\+0\/0a1b2c3d"\} 1$/m);
});

crashScenario("reports are pruned after 30 days", async (rig, files) => {
  await send(rig, REPORT);
  rig.advance(KEEP_DAYS * 86400 - 1);
  pruneCrashes(rig.svc);
  assert.equal(files().length, 1);
  rig.advance(3601);
  pruneCrashes(rig.svc);
  assert.equal(files().length, 0);
});

test("a starting server prunes what expired while it was down", async () => {
  const dir = mkdtempSync(join(tmpdir(), "pw-crash-"));
  try {
    mkdirSync(join(dir, "client"));
    const old = join(dir, "client", `${1_800_000_000_000 - (KEEP_DAYS + 1) * 86_400_000}-${"a".repeat(16)}.json`);
    writeFileSync(old, "{}");
    const rig = await new Rig(["gh1"], undefined, { ...config(["gh1"]), crashDir: dir }).start();
    rig.stop();
    assert.ok(!existsSync(old));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

const FIXTURES = JSON.parse(readFileSync(
  new URL("../../../godot/test/fixtures/crash_scrub.json", import.meta.url), "utf8")).cases;

test("the shared scrub fixtures", () => {
  assert.ok(FIXTURES.length > 30);
  for (const c of FIXTURES) assert.equal(scrubTail(c.in, c.names ?? []), c.out, JSON.stringify(c.in));
});

crashScenario("a dirty tail is scrubbed on its way into the stored file", async (rig, files) => {
  const log_tail = "ERROR: boom\njoin_token=abc\nat: C:\\Users\\O'Brien\\AppData\\x\nmail a@b.fi\npeer 203.0.113.9";
  assert.equal((await send(rig, { ...REPORT, log_tail })).status, 204);
  const stored = readFileSync(join(crashDir(rig.svc), files()[0]), "utf8");
  assert.ok(stored.includes("ERROR: boom"));
  for (const part of ["abc", "Brien", "a@b.fi", "203.0.113.9"]) assert.ok(!stored.includes(part), part);
});

// Each 16 KB piece that made the old patterns backtrack, as one line and as the most lines the caps let through.
const HOSTILE = ["a-", "a", "a.", "eyJ", "eyJeyJ", "+", "@", ":", "1.", "users/", "/home/", "\n", "\\", "a1", "::a",
  "x@y."];
const hostile = HOSTILE.flatMap((piece) => [
  piece.repeat(Math.floor(TAIL_MAX_BYTES / piece.length)),
  `${piece.repeat(Math.floor(MAX_LINE_CHARS / piece.length))}\n`.repeat(32),
]);

test("hostile tails are scrubbed in bounded time", () => {
  for (const text of hostile) {
    const started = performance.now();
    scrubTail(text);
    assert.ok(performance.now() - started < 100, `${Math.round(performance.now() - started)} ms: ${text.slice(0, 20)}`);
  }
  assert.equal(scrubTail("x\n".repeat(9000)).split("\n").length, MAX_LINES);
});

crashScenario("a match stays alive while hostile reports pour in", async (rig) => {
  // timing: runaway guards only (R0 B.17 A-97). The service runs on real time, so both the status below and the last
  // assert hold the heartbeats to FleetManager's own 15 s limit; a tighter wall-clock bound fails on a loaded machine.
  const origin = performance.now();
  const start = rig.clock.ms;
  rig.svc.now = () => start + (performance.now() - origin);
  await rig.register("gh1");
  await rig.allocate();
  let slowest = 0;
  const beat = async (): Promise<void> => {
    const sent = performance.now();
    assert.equal((await rig.post("heartbeat", F.heartbeat)).status, 204);
    slowest = Math.max(slowest, performance.now() - sent);
  };
  await beat();
  let done = false;
  const reports = Array.from({ length: 80 }, (_, i) =>
    send(rig, { ...REPORT, log_tail: hostile[i % hostile.length] }, `2001:db8:${i % 8}:100::1`));
  const flood = Promise.all(reports).then((all) => {
    done = true;
    return all;
  });
  while (!done) {
    await beat();
    sweep(rig.svc);
    await new Promise((next) => setTimeout(next, 20));
  }
  assert.ok((await flood).every((r) => r.status === 204));
  await beat();
  sweep(rig.svc);
  assert.equal(matchRow(rig.svc, F.match_id)!.status, "ALLOCATED");
  assert.ok(slowest < HEARTBEAT_LOST_MS, `slowest heartbeat ${Math.round(slowest)} ms`);
});

test("a full store drops the oldest report", async () => {
  const dir = mkdtempSync(join(tmpdir(), "pw-crash-"));
  mkdirSync(join(dir, "client"));
  const name = (i: number): string => `${1_800_000_000_000 - MAX_STORED + i}-${"b".repeat(16)}.json`;
  for (let i = 0; i < MAX_STORED; i++) writeFileSync(join(dir, "client", name(i)), "{}");
  const rig = await new Rig(["gh1"], undefined, { ...config(["gh1"]), crashDir: dir }).start();
  try {
    assert.equal((await send(rig, REPORT)).status, 204);
    const left = readdirSync(join(dir, "client"));
    assert.equal(left.length, MAX_STORED);
    assert.ok(!left.includes(name(0)));
    assert.ok(left.includes(name(1)));
  } finally {
    rig.stop();
    rmSync(dir, { recursive: true, force: true });
  }
});

crashScenario("the address table is capped and forgets after an hour", async (rig) => {
  for (let i = 0; i < MAX_TRACKED_IPS; i++) assert.ok(take(rig.svc, `ip${i}`));
  assert.equal(take(rig.svc, "one-more"), false);
  assert.ok(take(rig.svc, "ip0"), "a tracked address still counts");
  assert.equal(trackedIps(rig.svc), MAX_TRACKED_IPS);
  rig.advance(3600);
  forgetIps(rig.svc);
  assert.equal(trackedIps(rig.svc), 0);
});

test("the rate limit key is the address, IPv6 by /56, and a public peer's X-Forwarded-For is ignored", () => {
  assert.equal(clientKey("::ffff:127.0.0.1", "203.0.113.9"), "203.0.113.9");
  assert.equal(clientKey("172.18.0.2", "1.2.3.4, 203.0.113.9"), "203.0.113.9");
  assert.equal(clientKey("198.51.100.7", "203.0.113.9"), "198.51.100.7");
  assert.equal(clientKey("::1", "2001:db8:1:2:3:4:5:6"), clientKey("::1", "2001:0db8:0001:00ff::1"));
  assert.notEqual(clientKey("::1", "2001:db8:1:100::1"), clientKey("::1", "2001:db8:1:2::1"));
});
