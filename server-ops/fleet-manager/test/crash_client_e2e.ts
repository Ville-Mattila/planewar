// NET-41 acceptance, end to end on localhost: a real Godot client is killed mid-session, the next launch posts the
// report to a FleetManager started here, then the 11th report from that address is refused. Not part of `npm test` (CI's
// node job has no Godot): PW_E2E_GODOT=<godot 4.7.2 console binary> npm run test:e2e. The project must be imported.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { crashDir } from "../src/crash.ts";
import { Rig, config } from "./rig.ts";

const GODOT = process.env.PW_E2E_GODOT ?? "";
const PROJECT = fileURLToPath(new URL("../../../godot", import.meta.url));

function probe(mode: string, url: string, dir: string): Promise<{ code: number; out: string }> {
  const args = ["--headless", "--path", PROJECT, "-s", "res://test/unit/app/crash_probe.gd", "--",
    `--mode=${mode}`, `--url=${url}`, `--dir=${dir}`];
  return new Promise((done) => {
    execFile(GODOT, args, { timeout: 120_000 }, (error, stdout, stderr) =>
      done({ code: error ? Number(error.code ?? 1) : 0, out: stdout + stderr }));
  });
}

test("a killed client leaves one stored report; the 11th from one address is refused", { skip: GODOT === "" }, async () => {
  const stored = mkdtempSync(join(tmpdir(), "pw-crash-e2e-"));
  const rig = await new Rig(["gh1"], undefined, { ...config(["gh1"]), crashDir: stored }).start();
  const url = `${rig.base}/v1/crash`;
  const dir = `user://e2e_crash_${process.pid}`;
  let userDir = "";
  const files = (): string[] => {
    try {
      return readdirSync(crashDir(rig.svc));
    } catch {
      return [];
    }
  };
  try {
    userDir = /probe: dir=(.+)/.exec((await probe("quit", url, dir)).out)![1].trim();
    assert.match((await probe("send", url, dir)).out, /nothing pending/); // a clean exit is not a crash
    await probe("crash", url, dir);
    assert.equal(files().length, 0);
    const sent = await probe("send", url, dir);
    assert.match(sent.out, /sent=true/);
    assert.match((await probe("send", url, dir)).out, /nothing pending/);
    assert.equal(files().length, 1);
    const text = readFileSync(join(crashDir(rig.svc), files()[0]), "utf8");
    const report = JSON.parse(text);
    assert.deepEqual(Object.keys(report).sort(),
      ["build_id", "log_tail", "platform", "received_at", "session_kind", "signal"]);
    assert.match(report.log_tail, /probe: forced crash/);
    assert.doesNotMatch(text, /probe-person|probe@example/);
    assert.match(report.log_tail, /<line removed>/);
    console.log(text);
    for (let i = 2; i <= 10; i++) assert.equal((await rig.call("POST", "/v1/crash", "", reportBody(report))).status, 204);
    await probe("crash", url, dir);
    assert.match((await probe("send", url, dir)).out, /sent=false/); // the 11th
    assert.equal(files().length, 10);
  } finally {
    rig.stop();
    rmSync(stored, { recursive: true, force: true });
    if (userDir.endsWith(dir.slice("user://".length))) rmSync(userDir, { recursive: true, force: true });
  }
});

function reportBody(stored: Record<string, string>): Record<string, string> {
  const { received_at: _, ...body } = stored;
  return body;
}
