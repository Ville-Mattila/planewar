// The process pool (04 s9.2; R0 C1-22): one process per slot, `maxActive` + 1 of them. A slot is refilled only after its
// process has exited, so there are never more processes than slots, and at most `maxActive` of them hold a match.
// Each process gets its own token and environment; it hosts one match in its life.
import { spawn, type ChildProcess } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { closeSync, mkdirSync, rmdirSync } from "node:fs";
import { request } from "node:http";
import { connect } from "node:net";
import { join } from "node:path";
import type { AgentConfig } from "./config.ts";
import type { Crash, CrashBundles } from "./crash.ts";
import { list, oldestFirst, prune } from "./house.ts";
import type { Journal } from "./journal.ts";

const FORWARD_MS = 2500; // inside FleetManager's 3 s ACK timeout (04 s9.2)
const TERM_GRACE_MS = 5000;
const EXIT_WAIT_MS = 2000;
const BUNDLE_TRIES = 3;
const QUICK_FAILURES = 2; // boot failures that respawn at once; later ones back off
const BACKOFF_MAX_MS = 30_000;
const UNALLOCATED_BUNDLE_EVERY_MS = 10 * 60_000; // a boot crash loop uploads one bundle per slot in this time
const PHASE_POOLED = 0; // Protocol.SessionPhase
const PHASE_ALLOCATED = 1;
const INHERITED = ["PATH", "HOME", "LANG", "TMPDIR", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "SystemRoot"];

type Log = (event: string, fields?: Record<string, unknown>) => void;
/** Why the agent ended a process; "hung" counts as a crash, the others do not. */
type Intent = "kill" | "drain" | "shutdown" | "hung";

export interface Proc {
  slot: number;
  tag: string;
  token: string;
  hash: string;
  child: ChildProcess;
  replayDir: string;
  spawnedMs: number;
  ready: boolean; // its control port is open
  matchId: string | null; // set from the allocation on: the slot counts as active
  intent: Intent | null;
  exited: Promise<void>;
  lostSinceMs: number | null;
  misses: number;
}

export const sha256Hex = (s: string): string => createHash("sha256").update(s).digest("hex");

export class Pool {
  readonly size: number;
  draining = false;
  metricsBase = ""; // where the processes push metrics (NET-35): the agent's own listener
  procs = new Map<number, Proc>();
  onChange: () => void = () => {}; // the register loop sends at once
  private cfg: AgentConfig;
  private journal: Journal;
  private bundles: CrashBundles;
  private log: Log;
  private respawning = new Map<number, NodeJS.Timeout>();
  private bootFailures = new Map<number, number>();
  private bundledMs = new Map<number, number>();
  private collecting = new Set<Promise<void>>();
  private unbundled = new Set<string>(); // replay directories whose crash bundle is still being written
  private pauses = new Set<() => void>(); // waits between bundle tries, cut short by stop()
  private stopped = false;

  constructor(cfg: AgentConfig, journal: Journal, bundles: CrashBundles, log: Log) {
    this.cfg = cfg;
    this.journal = journal;
    this.bundles = bundles;
    this.log = log;
    this.size = cfg.maxActive + 1;
  }

  active(): number {
    return [...this.procs.values()].filter((p) => p.matchId !== null).length;
  }

  warm(): number {
    return [...this.procs.values()].filter((p) => p.matchId === null && p.ready && !p.intent).length;
  }

  /** The `pool` of the register call: processes that can take a match or hold one. */
  snapshot(): { slot: number; process_token_hash: string; state: number }[] {
    return [...this.procs.values()].filter((p) => p.matchId !== null || (p.ready && !p.intent))
      .sort((a, b) => a.slot - b.slot)
      .map((p) => ({ slot: p.slot, process_token_hash: p.hash, state: p.matchId === null ? PHASE_POOLED : PHASE_ALLOCATED }));
  }

  fill(): void {
    for (let slot = 0; slot < this.size; slot++) {
      if (this.stopped || this.draining) return;
      if (this.procs.has(slot) || this.respawning.has(slot)) continue;
      try {
        this.spawnSlot(slot);
      } catch (e) {
        // A full disk or a missing directory must not end the agent, nor the matches it is running.
        this.log("spawn_failed", { slot, message: (e as Error).message });
        this.refill(slot, this.backoff(slot));
      }
    }
  }

  private spawnSlot(slot: number): void {
    const token = randomBytes(32).toString("hex");
    const tag = `pw-match-${this.cfg.host}-${slot}-${randomBytes(4).toString("hex")}`;
    const replayDir = join(this.cfg.stateDir, "replay", tag);
    mkdirSync(replayDir, { recursive: true });
    mkdirSync(join(this.cfg.stateDir, "spool"), { recursive: true });
    const env: Record<string, string> = {
      ...Object.fromEntries(INHERITED.filter((k) => process.env[k] !== undefined).map((k) => [k, process.env[k]!])),
      ...this.cfg.childEnv,
      PW_PROCESS_TOKEN: token,
      PW_FM_URL: this.cfg.fmUrl,
      PW_HOST: this.cfg.host,
      PW_CONTROL_PORT: String(this.cfg.controlPortBase + slot),
      PW_SPOOL_DIR: join(this.cfg.stateDir, "spool"),
      PW_REPLAY_DIR: replayDir,
      ...(this.metricsBase ? { PW_METRICS_URL: `${this.metricsBase}/slots/${slot}/metrics` } : {}),
    };
    let wrapped: ReturnType<Journal["wrap"]>;
    try {
      wrapped = this.journal.wrap(tag, [...this.cfg.serverCmd, "--role", "server", "--pool-slot", String(slot)]);
    } catch (e) {
      removeIfEmpty(replayDir);
      throw e;
    }
    const out = wrapped.outFd ?? "inherit";
    let child: ChildProcess;
    try {
      child = spawn(wrapped.argv[0], wrapped.argv.slice(1), { env, stdio: ["ignore", out, out] });
    } catch (e) {
      removeIfEmpty(replayDir);
      throw e;
    } finally {
      if (wrapped.outFd !== undefined) closeSync(wrapped.outFd);
    }
    let done: () => void = () => {};
    const p: Proc = {
      slot, tag, token, hash: sha256Hex(token), child, replayDir, spawnedMs: Date.now(), ready: false, matchId: null,
      intent: null, exited: new Promise((r) => done = r), lostSinceMs: null, misses: 0,
    };
    this.procs.set(slot, p);
    const gone = (code: number | null, signal: string | null): void => {
      if (this.procs.get(slot) !== p) return;
      this.procs.delete(slot);
      this.ended(p, code, signal);
      done();
    };
    child.on("exit", gone);
    child.on("error", (e) => {
      this.log("spawn_error", { slot, message: e.message });
      if (child.pid === undefined) gone(-1, null); // it never started: there will be no exit
    });
    this.log("process_spawned", { slot, pid: child.pid, tag });
    void this.awaitReady(p);
  }

  private async awaitReady(p: Proc): Promise<void> {
    while (this.procs.get(p.slot) === p && !p.intent) {
      if (await portOpen(this.cfg.controlPortBase + p.slot)) {
        if (this.procs.get(p.slot) !== p) return;
        p.ready = true;
        this.bootFailures.delete(p.slot);
        this.log("process_ready", { slot: p.slot, ms: Date.now() - p.spawnedMs });
        this.onChange();
        return;
      }
      if (Date.now() - p.spawnedMs >= this.cfg.readyTimeoutMs) return void this.end(p, "hung");
      await new Promise((done) => setTimeout(done, 100));
    }
  }

  private ended(p: Proc, code: number | null, signal: string | null): void {
    const crashed = p.intent === "hung" || (p.intent === null && code !== 0);
    this.log("process_exit", { slot: p.slot, code, signal, intent: p.intent, match_id: p.matchId });
    // Any end before the port opened is a failed boot, also with exit code 0.
    const boot = !p.ready && (p.intent === null || p.intent === "hung");
    const delay = boot ? this.backoff(p.slot) : this.cfg.respawnMs;
    if (crashed && this.wantsBundle(p)) this.bundle(p, p.intent === "hung" ? "hung" : `exit ${code ?? signal}`);
    else removeIfEmpty(p.replayDir);
    if (!this.stopped && !this.draining) this.refill(p.slot, delay);
    this.onChange();
  }

  /** The delay after one more failure of `slot` to get a process up. */
  private backoff(slot: number): number {
    const n = (this.bootFailures.get(slot) ?? 0) + 1;
    this.bootFailures.set(slot, n);
    if (n <= QUICK_FAILURES) return this.cfg.respawnMs;
    return Math.min(1000 * 2 ** (n - QUICK_FAILURES - 1), BACKOFF_MAX_MS);
  }

  private refill(slot: number, delayMs: number): void {
    this.respawning.set(slot, setTimeout(() => {
      this.respawning.delete(slot);
      this.fill();
    }, delayMs));
  }

  private wantsBundle(p: Proc): boolean {
    if (p.matchId !== null) return true;
    const last = this.bundledMs.get(p.slot);
    if (last !== undefined && Date.now() - last < UNALLOCATED_BUNDLE_EVERY_MS) return false;
    this.bundledMs.set(p.slot, Date.now());
    return true;
  }

  // Never in the way of the respawn: collected and uploaded on the side.
  private bundle(p: Proc, why: string): void {
    const keys = Object.entries(this.cfg.childEnv).filter(([k]) => !k.endsWith("_URL")).map(([, v]) => v);
    const secrets = [p.token, this.cfg.agentSecret, ...keys];
    const crash = { tag: p.tag, slot: p.slot, matchId: p.matchId, replayDir: p.replayDir, secrets, why };
    const work = this.writeBundle(crash)
      .catch((e: Error) => this.log("crash_bundle_failed", { slot: p.slot, message: e.message }))
      .finally(() => this.collecting.delete(work));
    this.collecting.add(work);
  }

  // A few tries (a full disk may clear); after the last one the replay is left to the pruning.
  private async writeBundle(c: Crash): Promise<void> {
    this.unbundled.add(c.replayDir);
    try {
      for (let attempt = 1; ; attempt++) {
        try {
          await this.bundles.collect(c);
          break;
        } catch (e) {
          this.log("crash_bundle_failed", { slot: c.slot, attempt, message: (e as Error).message });
          if (attempt >= BUNDLE_TRIES || this.stopped) return;
          await this.pause(this.cfg.bundleRetryMs);
          if (this.stopped) return;
        }
      }
    } finally {
      this.unbundled.delete(c.replayDir);
    }
    await this.bundles.flush();
  }

  private pause(ms: number): Promise<void> {
    return new Promise((done) => {
      const resume = (): void => {
        clearTimeout(timer);
        this.pauses.delete(resume);
        done();
      };
      const timer = setTimeout(resume, ms);
      this.pauses.add(resume);
    });
  }

  /** Ends a process; resolves when it is gone (false: it did not go in time). */
  async end(p: Proc, intent: Intent): Promise<boolean> {
    p.intent ??= intent;
    const gentle = intent === "drain" || intent === "shutdown";
    p.child.kill(gentle ? "SIGTERM" : "SIGKILL");
    const hard = gentle ? setTimeout(() => p.child.kill("SIGKILL"), TERM_GRACE_MS) : undefined;
    let timer: NodeJS.Timeout | undefined;
    const gone = await Promise.race([
      p.exited.then(() => true),
      new Promise<boolean>((r) => timer = setTimeout(() => r(false), (gentle ? TERM_GRACE_MS : 0) + EXIT_WAIT_MS)),
    ]);
    clearTimeout(timer);
    clearTimeout(hard);
    return gone;
  }

  /** Warm processes exit now and are not replaced; processes with a match keep playing (04 s9.3). */
  setDraining(on: boolean): void {
    if (on === this.draining) return;
    this.draining = on;
    this.log(on ? "drain" : "undrain");
    if (!on) return this.fill();
    for (const t of this.respawning.values()) clearTimeout(t);
    this.respawning.clear();
    for (const p of this.procs.values()) if (p.matchId === null) void this.end(p, "drain");
  }

  /** POST /slots/{slot}/kill: the hash keeps a late kill off the slot's next process. True: that process is gone. */
  async kill(slot: number, processTokenHash: string): Promise<boolean> {
    const p = this.procs.get(slot);
    if (!p || p.hash !== processTokenHash) return true;
    return this.end(p, "kill");
  }

  /** Passes the allocation to the slot's process and returns the status to answer FleetManager with. */
  async allocate(slot: number, config: any, blocks: unknown, processTokenHash: string): Promise<number> {
    const p = this.procs.get(slot);
    if (!p || !p.ready || p.intent || this.draining) return 503;
    if (processTokenHash !== p.hash) return 409; // meant for an earlier process
    if (p.matchId !== null || this.active() >= this.cfg.maxActive) return 409;
    p.matchId = config.match_id; // taken before the await: a second allocation sees it
    const status = await post(this.cfg.controlPortBase + slot, "/allocate", p.token, { config, blocks });
    // 400 / 422 refuse the config and leave the process warm. Any other failure: FleetManager kills it.
    if (status === 400 || status === 422) {
      p.matchId = null;
      if (this.draining) void this.end(p, "drain"); // the drain passed it over while it held the offer
    }
    this.onChange();
    return status >= 200 && status < 300 ? 204 : status === 400 || status === 422 ? status : 502;
  }

  /** `lost`: processes whose match FleetManager gave up. A hung one is ended; one that answers may still report. */
  async judge(lost: string[]): Promise<void> {
    const wanted = new Set(lost);
    await Promise.all([...this.procs.values()].map(async (p) => {
      if (!wanted.has(p.hash) || p.intent) {
        p.lostSinceMs = null;
        p.misses = 0;
        return;
      }
      p.lostSinceMs ??= Date.now();
      p.misses = await answers(this.cfg.controlPortBase + p.slot, this.cfg.probeMs) ? 0 : p.misses + 1;
      if (p.misses >= 2 || Date.now() - p.lostSinceMs >= this.cfg.lostKillAfterMs) {
        this.log("lost_process_ended", { slot: p.slot, match_id: p.matchId, hung: p.misses >= 2 });
        await this.end(p, "hung");
      }
    }));
  }

  /** Never the directory of a live process or of a bundle that is not written. */
  pruneReplays(): void {
    const keep = new Set([...[...this.procs.values()].map((p) => p.replayDir), ...this.unbundled]);
    const items = list(join(this.cfg.stateDir, "replay"));
    for (const i of items) if (i.bytes === 0 && !keep.has(i.path)) removeIfEmpty(i.path); // left by an earlier agent
    prune(oldestFirst(items.filter((i) => i.bytes > 0)), this.cfg.limits.replay, (path) => keep.has(path),
      (path) => this.log("replay_pruned", { path }));
  }

  async stop(): Promise<void> {
    this.stopped = true;
    for (const t of this.respawning.values()) clearTimeout(t);
    this.respawning.clear();
    for (const resume of this.pauses) resume();
    await Promise.all([...this.procs.values()].map((p) => this.end(p, "shutdown")));
    await Promise.all(this.collecting);
  }
}

function removeIfEmpty(dir: string): void {
  try {
    rmdirSync(dir);
  } catch {
    // it holds a replay, or is gone already
  }
}

function portOpen(port: number): Promise<boolean> {
  return new Promise((done) => {
    const socket = connect({ host: "127.0.0.1", port });
    const finish = (open: boolean): void => {
      socket.destroy();
      done(open);
    };
    socket.setTimeout(500, () => finish(false));
    socket.once("connect", () => finish(true));
    socket.once("error", () => finish(false));
  });
}

// Any HTTP response shows that the process's main loop is running; a hung one accepts and says nothing.
function answers(port: number, timeoutMs: number): Promise<boolean> {
  return new Promise((done) => {
    const req = request({ host: "127.0.0.1", port, path: "/health", agent: false, timeout: timeoutMs }, (res) => {
      res.resume();
      done(true);
    });
    req.on("timeout", () => req.destroy(new Error("timeout")));
    req.on("error", () => done(false));
    req.end();
  });
}

/** The status the process answered, or 0 when it did not. */
function post(port: number, path: string, token: string, body: unknown): Promise<number> {
  return new Promise((done) => {
    const data = JSON.stringify(body);
    const req = request({
      host: "127.0.0.1", port, path, method: "POST", agent: false, timeout: FORWARD_MS,
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json", "content-length": Buffer.byteLength(data) },
    }, (res) => {
      res.resume();
      done(res.statusCode ?? 0);
    });
    req.on("timeout", () => req.destroy(new Error("timeout")));
    req.on("error", () => done(0));
    req.end(data);
  });
}
