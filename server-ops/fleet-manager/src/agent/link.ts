// The agent's calls to FleetManager (04 s9.3, s9.4): the result spool first, then the register call with the pool. One
// cycle at a time: a register that overtook an older one would report a pool in which a live match is missing.
import { mkdirSync, readFileSync, readdirSync, renameSync, rmSync } from "node:fs";
import { join } from "node:path";
import { UUID } from "../requests.ts";
import type { AgentConfig } from "./config.ts";
import type { Pool } from "./pool.ts";

const TIMEOUT_MS = 10_000;

type Log = (event: string, fields?: Record<string, unknown>) => void;

export class Link {
  private cfg: AgentConfig;
  private pool: Pool;
  private log: Log;
  private running: Promise<void> | null = null;
  private again = false;

  constructor(cfg: AgentConfig, pool: Pool, log: Log) {
    this.cfg = cfg;
    this.pool = pool;
    this.log = log;
  }

  /** Runs a cycle; a call during one asks for a second right after it. */
  cycle(): Promise<void> {
    this.again = true;
    this.running ??= (async () => {
      try {
        while (this.again) {
          this.again = false;
          await this.replaySpool();
          await this.register();
        }
      } catch (e) {
        this.log("cycle_failed", { message: (e as Error).message });
      } finally {
        this.running = null;
      }
    })();
    return this.running;
  }

  private post(path: string, body: string): Promise<Response> {
    return fetch(this.cfg.fmUrl + path, {
      method: "POST", body, redirect: "error", signal: AbortSignal.timeout(TIMEOUT_MS),
      headers: { "content-type": "application/json", authorization: `Bearer ${this.cfg.agentSecret}` },
    });
  }

  private async register(): Promise<void> {
    const body = { version: this.cfg.version, content_hash: this.cfg.contentHash, pool: this.pool.snapshot() };
    let answer: any = {};
    try {
      const r = await this.post(`/v1/agents/${this.cfg.host}/register`, JSON.stringify(body));
      if (!r.ok) {
        await r.body?.cancel();
        this.log("register_refused", { status: r.status });
        return;
      }
      if (r.status === 200) answer = await r.json();
      else await r.body?.cancel();
    } catch {
      this.log("register_failed");
      return;
    }
    this.pool.setDraining(answer.drain_requested === true);
    await this.pool.judge(Array.isArray(answer.lost) ? answer.lost : []);
  }

  /** Results the match processes could not deliver (`<spool>/<match_id>.json`, the result body). */
  private async replaySpool(): Promise<void> {
    const dir = join(this.cfg.stateDir, "spool");
    mkdirSync(dir, { recursive: true });
    for (const name of readdirSync(dir)) {
      const id = name.endsWith(".json") ? name.slice(0, -5) : "";
      if (!new RegExp(UUID).test(id)) continue; // a file still being written has another name
      const path = join(dir, name);
      let status: number;
      try {
        const r = await this.post(`/v1/matches/${id}/result`, readFileSync(path, "utf8"));
        await r.body?.cancel();
        status = r.status;
      } catch {
        return; // FleetManager is still away
      }
      if (status === 200) rmSync(path);
      else if ([400, 404, 409, 413].includes(status)) {
        // It will never be taken: kept for a person to look at.
        mkdirSync(join(dir, "rejected"), { recursive: true });
        renameSync(path, join(dir, "rejected", name));
      } else continue;
      this.log("spool_replayed", { match_id: id, status });
    }
  }
}
