// NET-41: POST /v1/crash. Run: npm test (no install).
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { KEEP_DAYS, TAIL_MAX_BYTES, clientKey, crashDir, pruneCrashes, scrubTail } from "../src/crash.ts";
import { Rig, config, secret } from "./rig.ts";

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

test("the stored tail is scrubbed again on the server", () => {
  const key = secret();
  const dirty = [
    "C:\\Users\\Jane Doe\\AppData\\x.gd", "/home/jane/.local", "mail jane@example.com", `token=${key}`,
    "id 0a1b2c3d-0000-4000-8000-000000000000", "peer 203.0.113.9:30001", "peer [2001:db8:1:2::9]", `raw ${key}`,
  ].join("\n");
  const clean = scrubTail(dirty);
  for (const secretPart of ["Jane Doe", "jane", key, "0a1b2c3d-0000", "203.0.113.9", "2001:db8"]) {
    assert.ok(!clean.includes(secretPart), secretPart);
  }
  const plain = "ERROR: x\n at: MatchView._process (res://src/app/match_view.gd:12) after 00:12:33, 4.7.2";
  assert.equal(scrubTail(plain), plain);
});

test("the rate limit key is the address, IPv6 by /64, and a public peer's X-Forwarded-For is ignored", () => {
  assert.equal(clientKey("::ffff:127.0.0.1", "203.0.113.9"), "203.0.113.9");
  assert.equal(clientKey("172.18.0.2", "1.2.3.4, 203.0.113.9"), "203.0.113.9");
  assert.equal(clientKey("198.51.100.7", "203.0.113.9"), "198.51.100.7");
  assert.equal(clientKey("::1", "2001:db8:1:2:3:4:5:6"), clientKey("::1", "2001:0db8:0001:0002::1"));
  assert.notEqual(clientKey("::1", "2001:db8:1:3::1"), clientKey("::1", "2001:db8:1:2::1"));
});
