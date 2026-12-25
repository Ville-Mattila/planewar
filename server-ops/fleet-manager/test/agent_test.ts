// NET-29 parts that need no FleetManager: configuration, the signature, the journal commands, the register loop and
// boot failures.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { loadAgentConfig } from "../src/agent/config.ts";
import { systemdJournal } from "../src/agent/journal.ts";
import { authorization, objectPath } from "../src/agent/s3.ts";
import { AgentRig, FAKE, tempDir, until } from "./agent_rig.ts";
import { secret } from "./rig.ts";

// The two header-signed examples of AWS's "Signature Version 4" documentation for S3.
test("S3 signatures match AWS's published examples", () => {
  const cfg = { region: "us-east-1", accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY" };
  const sha = (s: string) => createHash("sha256").update(s).digest("hex");
  const host = "examplebucket.s3.amazonaws.com";
  const amz = "20130524T000000Z";
  const get = authorization("GET", "/test.txt",
    { host, range: "bytes=0-9", "x-amz-content-sha256": sha(""), "x-amz-date": amz }, sha(""), cfg);
  assert.ok(get.endsWith("Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41"), get);
  const body = sha("Welcome to Amazon S3.");
  const put = authorization("PUT", objectPath("test$file.text", "").slice(0, -1), {
    date: "Fri, 24 May 2013 00:00:00 GMT", host, "x-amz-content-sha256": body, "x-amz-date": amz,
    "x-amz-storage-class": "REDUCED_REDUNDANCY",
  }, body, cfg);
  assert.ok(put.endsWith("Signature=98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd"), put);
});

const env = () => ({
  FA_HOST: "gh1", FA_AGENT_SECRET: secret(), FA_FM_URL: "https://fleet.example/", FA_CONTENT_HASH: "ab".repeat(32),
  FA_SERVER_CMD: '["godot","--headless"]', FA_VERSION: "1.2.3", PW_JOIN_KEY_CURRENT: secret(),
  FA_S3_ENDPOINT: "https://s3.example", FA_S3_REGION: "eu", FA_S3_BUCKET: "pw", FA_S3_ACCESS_KEY: "a",
  FA_S3_SECRET_KEY: secret(),
});

test("configuration: defaults, and errors that name the variable without its value", () => {
  const cfg = loadAgentConfig(env());
  assert.deepEqual([cfg.maxActive, cfg.port, cfg.controlPortBase, cfg.registerMs, cfg.fmUrl, cfg.lostKillAfterMs],
    [6, 32900, 32000, 5000, "https://fleet.example", 3_000_000]);
  assert.deepEqual(Object.keys(cfg.childEnv), ["PW_JOIN_KEY_CURRENT"]);
  for (const name of Object.keys(env())) {
    assert.throws(() => loadAgentConfig({ ...env(), [name]: "" }), new RegExp(name), name);
  }
  for (const [name, value] of [["FA_MAX_ACTIVE", "7"], ["FA_AGENT_SECRET", "short-value"], ["FA_SERVER_CMD", "godot"],
    ["FA_CONTENT_HASH", "XY".repeat(32)], ["FA_HOST", "GH 1"]]) {
    assert.throws(() => loadAgentConfig({ ...env(), [name]: value }),
      (e: Error) => e.message.includes(name) && !e.message.includes(value), name);
  }
});

test("URLs must be https, or http on loopback, as the match process requires", () => {
  for (const good of ["https://fleet.example", "http://127.0.0.1:8080", "http://localhost/base"]) {
    assert.doesNotThrow(() => loadAgentConfig({ ...env(), FA_FM_URL: good, PW_REPLAY_UPLOAD_URL: good }), good);
  }
  for (const bad of ["http://fleet.example", "http://10.0.0.2:8080", "fleet.example", "https://",
    "http://localhost.example", "http://127.0.0.1.example"]) {
    for (const name of ["FA_FM_URL", "PW_REPLAY_UPLOAD_URL"]) {
      assert.throws(() => loadAgentConfig({ ...env(), [name]: bad }), new RegExp(`^Error: ${name} must be https`), bad);
    }
  }
});

test("--role agent with a bad environment exits 2", () => {
  const server = fileURLToPath(new URL("../src/server.ts", import.meta.url));
  const r = spawnSync(process.execPath, ["--experimental-strip-types", "--no-warnings", server, "--role", "agent"],
    { env: { SystemRoot: process.env.SystemRoot ?? "" }, encoding: "utf8" });
  assert.equal(r.status, 2);
  assert.match(r.stderr, /fleet-agent: FA_HOST is not set/);
});

test("journald: systemd-cat names each process, journalctl reads its last lines", async () => {
  const journal = systemdJournal();
  assert.deepEqual(journal.wrap("pw-x", ["godot", "--role", "server"]),
    { argv: ["systemd-cat", "--identifier=pw-x", "--", "godot", "--role", "server"] });
  const dir = tempDir("pw-journal-");
  const ctl = join(dir, "ctl.mjs");
  writeFileSync(ctl, "console.log(process.argv.slice(2).join(' '))");
  const out = await systemdJournal(["systemd-cat"], [process.execPath, ctl]).tail("pw-x", 2000);
  assert.equal(out.trim(), "--identifier=pw-x --lines=2000 --no-pager --output=short-iso");
  await assert.rejects(systemdJournal(["systemd-cat"], [process.execPath, join(dir, "none.mjs")]).tail("pw-x", 1),
    /journalctl failed/);
  rmSync(dir, { recursive: true, force: true });
});

test("one register at a time, the first with an empty pool, and a drained host starts nothing", async () => {
  const seen: any[] = [];
  let open = 0;
  let most = 0;
  let draining = true;
  const fm = createServer((req, res) => {
    let body = "";
    req.on("data", (c) => body += c);
    req.on("end", () => {
      most = Math.max(most, ++open);
      seen.push(JSON.parse(body));
      setTimeout(() => {
        open--;
        if (draining) res.writeHead(200).end(JSON.stringify({ drain_requested: true, lost: [] }));
        else res.writeHead(204).end();
      }, 250); // slower than the 100 ms interval
    });
  });
  await new Promise<void>((done) => fm.listen(0, "127.0.0.1", done));
  const rig = new AgentRig();
  try {
    await rig.start({}, `http://127.0.0.1:${(fm.address() as AddressInfo).port}`);
    await until("three registers", () => seen.length >= 3);
    assert.deepEqual(seen[0].pool, []);
    assert.equal(rig.pool.procs.size, 0);
    draining = false;
    await until("the pool", () => rig.pool.warm() === 7, 30_000);
    await until("it to be registered", () => seen.at(-1).pool.length === 7);
    assert.equal(most, 1);
  } finally {
    await rig.stop();
    fm.close();
    fm.closeAllConnections();
  }
});

test("processes that cannot boot back off, and the loop uploads one bundle per slot", async () => {
  const rig = new AgentRig();
  try {
    await rig.start({ serverCmd: [process.execPath, FAKE, "--boot-fail"], maxActive: 1 }, "http://127.0.0.1:9");
    await new Promise((done) => setTimeout(done, 2500));
    for (const slot of [0, 1]) {
      const exits = rig.logs.filter((l) => l.event === "process_exit" && l.slot === slot).length;
      assert.ok(exits >= 3 && exits <= 6, `slot ${slot} exited ${exits} times in 2.5 s`);
    }
    await until("the bundles", () => rig.storage.objects.size === 2);
    assert.equal(rig.agent.bundles.pending().length, 0);
  } finally {
    await rig.stop();
  }
});
