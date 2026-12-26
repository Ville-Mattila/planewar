// NET-29 rules one by one, each failing when its rule is removed: the order of spool and register, the seat taken
// before the answer, the waits, redaction, failed spawns and the bounds on the state directory.
import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { join } from "node:path";
import { loadAgentConfig, type AgentConfig } from "../src/agent/config.ts";
import { CrashBundles } from "../src/agent/crash.ts";
import { AgentRig, FAKE, tempDir, until } from "./agent_rig.ts";
import { F, secret, uuid } from "./rig.ts";

const DAY_MS = 24 * 3600_000;
const sleep = (ms: number) => new Promise((done) => setTimeout(done, ms));
const shipped = (): AgentConfig => loadAgentConfig({
  FA_HOST: "gh1", FA_AGENT_SECRET: secret(), FA_FM_URL: "https://fleet.example", FA_CONTENT_HASH: "ab".repeat(32),
  FA_SERVER_CMD: '["godot"]', FA_VERSION: "1", PW_JOIN_KEY_CURRENT: secret(), FA_S3_ENDPOINT: "https://s3.example",
  FA_S3_REGION: "eu", FA_S3_BUCKET: "pw", FA_S3_ACCESS_KEY: "a", FA_S3_SECRET_KEY: secret(),
});

async function withRig(over: Partial<AgentConfig>, fmUrl: string, run: (rig: AgentRig) => Promise<void>): Promise<void> {
  const rig = new AgentRig();
  try {
    await rig.start(over, fmUrl);
    await run(rig);
  } finally {
    await rig.stop();
  }
}

const AWAY = "http://127.0.0.1:9"; // no FleetManager: the pool fills anyway

/** A FleetManager that only records; `answer` gives the status of a result POST. */
async function recorder(answer: (path: string) => number, registerStatus = () => 204):
Promise<{ url: string; seen: string[]; server: Server }> {
  const seen: string[] = [];
  const server = createServer((req, res) => {
    req.resume();
    req.on("end", () => {
      const path = req.url!;
      seen.push(path);
      res.writeHead(path.endsWith("/result") ? answer(path) : registerStatus()).end();
    });
  });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  return { url: `http://127.0.0.1:${(server.address() as AddressInfo).port}`, seen, server };
}

const offer = (rig: AgentRig, slot: number, n: number, map = "cradle") => ({
  config: { ...F.relay_config, match_id: uuid(n), map_id: map }, blocks: {},
  process_token_hash: rig.pool.procs.get(slot)!.hash,
});

function age(path: string, ms: number): void {
  const then = new Date(Date.now() - ms);
  utimesSync(path, then, then);
}

function file(path: string, bytes: number, ageMs = 0): string {
  mkdirSync(join(path, ".."), { recursive: true });
  writeFileSync(path, "x".repeat(bytes));
  age(path, ageMs);
  return path;
}

test("the spool goes before the register, also a result written while another is being posted", async () => {
  const state = tempDir("pw-order-");
  const spool = join(state, "spool");
  file(join(spool, `${uuid(1)}.json`), 2);
  const fm = await recorder((path) => {
    if (path.includes(uuid(1))) file(join(spool, `${uuid(2)}.json`), 2);
    return 200;
  });
  try {
    await withRig({ stateDir: state, registerMs: 60_000 }, fm.url, async () => {
      assert.deepEqual(fm.seen.slice(0, 3),
        [`/v1/matches/${uuid(1)}/result`, `/v1/matches/${uuid(2)}/result`, "/v1/agents/gh1/register"]);
    });
  } finally {
    fm.server.close();
    fm.server.closeAllConnections();
    rmSync(state, { recursive: true, force: true });
  }
});

test("the upload token is held to the match process's rule at start", () => {
  const env = {
    FA_HOST: "gh1", FA_AGENT_SECRET: secret(), FA_FM_URL: "https://fleet.example", FA_CONTENT_HASH: "ab".repeat(32),
    FA_SERVER_CMD: '["godot"]', FA_VERSION: "1", PW_JOIN_KEY_CURRENT: secret(), FA_S3_ENDPOINT: "https://s3.example",
    FA_S3_REGION: "eu", FA_S3_BUCKET: "pw", FA_S3_ACCESS_KEY: "a", FA_S3_SECRET_KEY: secret(),
  };
  for (const bad of ["two words", "line\r\nX: y", "tab\there", "\u00e4"]) {
    assert.throws(() => loadAgentConfig({ ...env, PW_REPLAY_UPLOAD_TOKEN: bad }),
      (e: Error) => e.message === "PW_REPLAY_UPLOAD_TOKEN has whitespace or control characters");
  }
  assert.equal(loadAgentConfig({ ...env, PW_REPLAY_UPLOAD_TOKEN: "ok-~!" }).childEnv.PW_REPLAY_UPLOAD_TOKEN, "ok-~!");
});

test("a replay is put back when its bundle cannot be written, and the next try takes it", async (t) => {
  const state = tempDir("pw-bundle-");
  const cfg = { ...shipped(), stateDir: state, journalSettleMs: 0 };
  const bundles = new CrashBundles(cfg, { wrap: (_t, argv) => ({ argv }), tail: async () => "log" }, () => {});
  const replayDir = join(state, "replay", "tag");
  const replay = file(join(replayDir, `${uuid(1)}.pwr.part`), 5);
  const now = t.mock.method(Date, "now", () => 1);
  const blocker = file(join(state, "crash", `${"1".padStart(14, "0")}-tag`, "in-the-way"), 1); // the rename fails on it
  const crash = { tag: "tag", slot: 0, matchId: uuid(1), replayDir, secrets: [], why: "exit 1" };
  await assert.rejects(bundles.collect(crash));
  assert.ok(existsSync(replay), "the replay is back where the next try looks");
  rmSync(join(blocker, ".."), { recursive: true });
  await bundles.collect(crash);
  now.mock.restore();
  assert.ok(existsSync(join(state, "crash", bundles.pending()[0], "replay.pwr.part")));
  assert.ok(!existsSync(replayDir));
});

test("a result file its process deletes while the agent posts it counts as delivered", async () => {
  for (const status of [200, 409]) {
    const state = tempDir("pw-gone-");
    const paths = [uuid(1), uuid(2)].map((id) => file(join(state, "spool", `${id}.json`), 2));
    const fm = await recorder((path) => {
      rmSync(paths[path.includes(uuid(1)) ? 0 : 1], { force: true });
      return status;
    });
    try {
      await withRig({ stateDir: state }, fm.url, async (rig) => {
        await until("both posted", () => fm.seen.filter((p) => p.endsWith("/result")).length === 2);
        await sleep(3 * rig.cfg.registerMs);
        assert.deepEqual(rig.logs.filter((l) => l.event === "spool_failed"), [], `status ${status}`);
      });
    } finally {
      fm.server.close();
    }
  }
});

test("a 401 on a spooled result is final only while the agent's secret is accepted", async () => {
  let registerStatus = 401;
  const fm = await recorder(() => 401, () => registerStatus);
  try {
    await withRig({}, fm.url, async (rig) => {
      const spool = join(rig.cfg.stateDir, "spool");
      file(join(spool, `${uuid(1)}.json`), 2);
      await until("some tries", () => fm.seen.filter((p) => p.endsWith("/result")).length >= 3);
      assert.ok(existsSync(join(spool, `${uuid(1)}.json`)), "a wrong secret must not set results aside");
      registerStatus = 204;
      await until("the pruned match set aside", () => existsSync(join(spool, "rejected", `${uuid(1)}.json`)));
      assert.equal(rig.logs.filter((l) => l.event === "spool_replayed").length, 1);
    });
  } finally {
    fm.server.close();
    fm.server.closeAllConnections();
  }
});

test("results spooled during an outage survive a FleetManager that comes back refusing the secret", async () => {
  let secretOk = true;
  const answer = () => secretOk ? 200 : 401;
  const fm = await recorder(answer, () => secretOk ? 204 : 401);
  const port = (fm.server.address() as AddressInfo).port;
  const stop = () => {
    fm.server.close();
    fm.server.closeAllConnections();
  };
  try {
    await withRig({}, fm.url, async (rig) => {
      const spool = join(rig.cfg.stateDir, "spool");
      const names = [1, 2, 3].map((n) => `${uuid(n)}.json`);
      await until("an accepted register", () => fm.seen.length > 0);
      stop();
      await until("the outage to be noticed", () => rig.logs.some((l) => l.event === "register_failed"));
      for (const name of names) file(join(spool, name), 2);
      secretOk = false;
      await new Promise<void>((done) => fm.server.listen(port, "127.0.0.1", done));
      const before = fm.seen.length;
      await until("some cycles", () => fm.seen.length >= before + 12);
      assert.deepEqual(names.map((n) => existsSync(join(spool, n))), [true, true, true]);
      secretOk = true;
      await until("delivery", () => !names.some((n) => existsSync(join(spool, n))));
      assert.ok(!existsSync(join(spool, "rejected")));
    });
  } finally {
    stop();
  }
});

// The crash directory is replaced by a file: every write of a bundle fails, as on a full disk.
async function crashWithoutDisk(rig: AgentRig): Promise<{ replay: string; recover: () => void }> {
  await rig.warm();
  assert.equal(await rig.relay(0, "allocate", offer(rig, 0, 1)), 204);
  const replay = join(rig.pool.procs.get(0)!.replayDir, `${uuid(1)}.pwr.part`);
  const crash = join(rig.cfg.stateDir, "crash");
  renameSync(crash, `${crash}.away`);
  writeFileSync(crash, "");
  await rig.poke(0, "exit", { code: 1 });
  await until("a failed bundle", () => rig.logs.some((l) => l.event === "crash_bundle_failed"));
  return { replay, recover: () => {
    rmSync(crash);
    renameSync(`${crash}.away`, crash);
  } };
}

const TINY = () => ({ ...shipped().limits, replay: { maxAgeMs: 14 * DAY_MS, maxBytes: 1 } });

test("a bundle that could not be written is tried again, its replay protected meanwhile", async () => {
  await withRig({ limits: TINY(), houseMs: 50 }, AWAY, async (rig) => {
    const { replay, recover } = await crashWithoutDisk(rig);
    await sleep(150);
    assert.ok(existsSync(replay));
    recover();
    await until("the upload", () => rig.storage.objects.has(`/pw-crash/crash/${uuid(1)}/replay.pwr.part`));
  });
});

test("after the last try the replay of an unwritten bundle is pruned like any other", async () => {
  await withRig({ limits: TINY(), houseMs: 50, bundleRetryMs: 100 }, AWAY, async (rig) => {
    const { replay } = await crashWithoutDisk(rig);
    await until("the pruning", () => !existsSync(replay));
    assert.equal(rig.logs.filter((l) => l.event === "crash_bundle_failed").length, 3);
  });
});

test("seven allocations at once: the seat is taken before the process answers", async () => {
  await withRig({}, AWAY, async (rig) => {
    await rig.warm();
    const offers = [0, 1, 2, 3, 4, 5, 6].map((slot) => offer(rig, slot, slot + 1));
    const statuses = await Promise.all(offers.map((o, slot) => rig.relay(slot, "allocate", o)));
    assert.deepEqual(statuses.sort(), [204, 204, 204, 204, 204, 204, 409]);
    assert.equal(rig.pool.active(), 6);
  });
});

test("a config refused while the host is draining ends that process too", async () => {
  await withRig({}, AWAY, async (rig) => {
    await rig.warm();
    const refused = rig.relay(0, "allocate", offer(rig, 0, 1, "anvil"));
    await until("the offer to be held", () => rig.pool.active() === 1);
    rig.pool.setDraining(true);
    assert.equal(await refused, 422);
    await until("every process gone", () => rig.pool.procs.size === 0);
  });
});

test("a lost process that still answers is ended after FA_LOST_KILL_AFTER_S", async () => {
  await withRig({ lostKillAfterMs: 700 }, "", async (rig) => {
    await rig.warm();
    assert.equal(await rig.allocate(1), 200);
    const p = rig.proc(1);
    const lostAt = Date.now();
    rig.sweep(16);
    await until("the hard limit", () => rig.pool.procs.get(p.slot) !== p, 5000);
    assert.ok(Date.now() - lostAt >= 700);
    assert.ok(rig.logs.some((l) => l.event === "lost_process_ended" && l.hung === false));
  });
});

test("a process that never opens its port is ended and replaced; an early exit 0 backs off", async () => {
  await withRig({ serverCmd: [process.execPath, FAKE, "--never-listen"], maxActive: 1, readyTimeoutMs: 300 }, AWAY,
    async (rig) => {
      await until("a second round", () => rig.logs.filter((l) => l.event === "process_exit" && l.slot === 0).length >= 2);
      assert.equal(rig.logs.find((l) => l.event === "process_exit").intent, "hung");
    });
  await withRig({ serverCmd: [process.execPath, FAKE, "--boot-exit0"], maxActive: 1 }, AWAY, async (rig) => {
    await sleep(2500);
    const exits = rig.logs.filter((l) => l.event === "process_exit" && l.slot === 0).length;
    assert.ok(exits >= 3 && exits <= 6, `${exits} exits in 2.5 s`);
    assert.equal(rig.storage.objects.size, 0, "exit 0 is no crash");
  });
});

test("no secret reaches a bundle, in either case of the letters", async () => {
  await withRig({}, AWAY, async (rig) => {
    await rig.warm();
    assert.equal(await rig.relay(0, "allocate", offer(rig, 0, 1)), 204);
    const e = rig.cfg.childEnv;
    const secrets = [rig.cfg.agentSecret, e.PW_JOIN_KEY_CURRENT, e.PW_JOIN_KEY_PREVIOUS, e.PW_REPLAY_UPLOAD_TOKEN,
      rig.pool.procs.get(0)!.token];
    await rig.poke(0, "print", { text: secrets.flatMap((s) => [s, s.toUpperCase()]).join(" ") });
    await rig.poke(0, "exit", { code: 1 });
    await until("the bundle", () => rig.storage.objects.has(`/pw-crash/crash/${uuid(1)}/journal.log`));
    const log = rig.storage.objects.get(`/pw-crash/crash/${uuid(1)}/journal.log`)!.toLowerCase();
    for (const [i, s] of secrets.entries()) assert.ok(!log.includes(s.toLowerCase()), `secret ${i}`);
  });
});

test("a spawn that fails is retried with back-off and never ends the agent or a match", async () => {
  await withRig({}, "", async (rig) => {
    await rig.warm();
    assert.equal(await rig.allocate(1), 200);
    const playing = rig.proc(1);
    const spare = [...rig.pool.procs.values()].find((p) => p.matchId === null)!;
    const failures = () => rig.logs.filter((l) => l.event === "spawn_failed").length;
    const replays = join(rig.cfg.stateDir, "replay");
    const exit = async () => {
      process.kill(rig.pool.procs.get(spare.slot)!.child.pid!, "SIGKILL");
      await until("it to be gone", () => !rig.pool.procs.has(spare.slot));
    };

    rig.journalBroken = true; // the spawn itself fails
    await exit();
    await until("retries", () => failures() >= 3);
    await sleep(500);
    assert.ok(failures() <= 4, `backed off, not ${failures()} tries`);
    rig.journalBroken = false;
    await until("the slot again", () => rig.pool.procs.get(spare.slot)?.ready);

    renameSync(replays, `${replays}.away`); // mkdir fails, as on a full disk
    writeFileSync(replays, "");
    const before = failures();
    await exit();
    await until("a failed mkdir", () => failures() > before);
    assert.equal(rig.status(1), "ALLOCATED");
    assert.equal(rig.pool.procs.get(playing.slot), playing);
    assert.equal((await rig.fmGet("/v1/fleet")).hosts[0].allocated, 1, "still registering");
    rmSync(replays);
    renameSync(`${replays}.away`, replays);
    await rig.warm(6);
  });
});

test("replays and the spool are bounded while the agent runs; a live process keeps its replay", async () => {
  const limits = { ...shipped().limits, replay: { maxAgeMs: 14 * DAY_MS, maxBytes: 250 },
    spool: { maxAgeMs: 14 * DAY_MS, maxBytes: 250 } };
  await withRig({ houseMs: 100, limits, registerMs: 60_000 }, AWAY, async (rig) => {
    await rig.warm();
    const live = file(join(rig.pool.procs.get(0)!.replayDir, "live.pwr.part"), 200, 30 * DAY_MS);
    const state = rig.cfg.stateDir;
    const old = file(join(state, "replay", "old", "a.pwr"), 10, 15 * DAY_MS);
    const big = file(join(state, "replay", "big", "b.pwr"), 100, 2 * DAY_MS);
    const small = file(join(state, "replay", "small", "c.pwr"), 20, 1000);
    // The spool is not listed by the agent while these have no result's name.
    const stale = file(join(state, "spool", "stale.json.tmp"), 10, 15 * DAY_MS);
    const refused = file(join(state, "spool", "rejected", "r.json"), 200, 1000);
    const pending = file(join(state, "spool", "p.json"), 200, DAY_MS);
    await until("the pruning", () => ![old, big, stale, refused].some(existsSync));
    assert.deepEqual([live, small, pending].map(existsSync), [true, true, true]);
  });
});

test("bundles are bounded by count, age and size, the oldest first", async () => {
  const dir = tempDir("pw-bundles-");
  try {
    const cfg = { ...shipped(), stateDir: dir, journalSettleMs: 0 };
    assert.equal(cfg.limits.crash.maxCount, 50);
    const journal = { wrap: (_t: string, argv: string[]) => ({ argv }), tail: async () => "x".repeat(100) };
    const bundles = new CrashBundles(cfg, journal, () => {});
    for (let i = 0; i < 52; i++) {
      await bundles.collect({ tag: `t${String(i).padStart(2, "0")}`, slot: 0, matchId: null,
        replayDir: join(dir, "none"), secrets: [], why: "test" });
    }
    assert.equal(bundles.pending().length, 50);
    assert.ok(bundles.pending()[0].endsWith("-t02"), bundles.pending()[0]);
    const first = join(dir, "crash", bundles.pending()[0]);
    for (const name of ["meta.json", "journal.log"]) age(join(first, name), 31 * DAY_MS);
    bundles.prune();
    assert.equal(bundles.pending().length, 49);
    cfg.limits = { ...cfg.limits, crash: { ...cfg.limits.crash, maxBytes: 500 } };
    bundles.prune();
    assert.ok(bundles.pending().length < 5);
    assert.ok(bundles.pending().at(-1)!.endsWith("-t51"));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("the unit keeps the state directory to the agent's user", () => {
  const unit = readFileSync(new URL("../../fleet-agent/planewar-fleet-agent.service", import.meta.url), "utf8");
  assert.match(unit, /^StateDirectoryMode=0700$/m);
});
