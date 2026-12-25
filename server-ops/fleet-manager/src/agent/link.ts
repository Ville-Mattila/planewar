// The agent's calls to FleetManager (04 s9.3, s9.4): the result spool first, then the register call with the pool. One
// cycle at a time: a register that overtook an older one would report a pool in which a live match is missing.
import { mkdirSync, readFileSync, readdirSync, renameSync, rmSync, statSync } from "node:fs";
import { join } from "node:path";
import { UUID } from "../requests.ts";
import type { AgentConfig } from "./config.ts";
import { list, oldestFirst, prune } from "./house.ts";
import type { Pool } from "./pool.ts";

const TIMEOUT_MS = 10_000;

type Log = (event: string, fields?: Record<string, unknown>) => void;

const gone = (e: unknown): boolean => (e as NodeJS.ErrnoException).code === "ENOENT";

export class Link {
  private cfg: AgentConfig;
  private pool: Pool;
  private log: Log;
  private running: Promise<void> | null = null;
  private again = false;
  private secretAccepted = false; // the last register was taken: a 401 on a result is then about the match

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
          // A spool that cannot be read or moved must not stop the register: FleetManager would give the host up.
          await this.replaySpool().catch((e: Error) => this.log("spool_failed", { message: e.message }));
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
      this.secretAccepted = r.ok;
      if (!r.ok) {
        await r.body?.cancel();
        this.log("register_refused", { status: r.status });
        return;
      }
      if (r.status === 200) answer = await r.json();
      else await r.body?.cancel();
    } catch {
      // Out of contact: what the secret is worth now is unknown, and the spool goes before the next register.
      this.secretAccepted = false;
      this.log("register_failed");
      return;
    }
    this.pool.setDraining(answer.drain_requested === true);
    await this.pool.judge(Array.isArray(answer.lost) ? answer.lost : []);
  }

  /** Results the match processes could not deliver (`<spool>/<match_id>.json`, the result body). The directory is
   * listed again until nothing new is in it: a result spooled meanwhile must also go before the register. */
  private async replaySpool(): Promise<void> {
    const dir = join(this.cfg.stateDir, "spool");
    mkdirSync(dir, { recursive: true });
    const tried = new Set<string>();
    let more = true;
    while (more) {
      more = false;
      for (const name of readdirSync(dir)) {
        const id = name.endsWith(".json") ? name.slice(0, -5) : "";
        // A file still being written has another name.
        if (tried.has(name) || !new RegExp(UUID).test(id) || !statSync(join(dir, name), { throwIfNoEntry: false })) continue;
        tried.add(name);
        more = true;
        if (!await this.deliver(dir, name, id)) return;
      }
    }
  }

  /** false: FleetManager is away, the rest can wait. */
  private async deliver(dir: string, name: string, id: string): Promise<boolean> {
    const path = join(dir, name);
    let body: string;
    try {
      body = readFileSync(path, "utf8");
    } catch (e) {
      if (gone(e)) return true; // its process deleted it: delivered (R0 A-215)
      throw e;
    }
    let status: number;
    try {
      const r = await this.post(`/v1/matches/${id}/result`, body);
      await r.body?.cancel();
      status = r.status;
    } catch {
      return false;
    }
    // The process may have delivered and deleted the file while this one was posting it.
    if (status === 200) rmSync(path, { force: true });
    // 401: the agent route authenticates through the match row, so a pruned match answers it. With a secret that a
    // register has just been refused with, it is a configuration error instead and the result stays.
    else if ([400, 404, 409, 413].includes(status) || (status === 401 && this.secretAccepted)) {
      mkdirSync(join(dir, "rejected"), { recursive: true });
      try {
        renameSync(path, join(dir, "rejected", name)); // kept for a person to look at
      } catch (e) {
        if (gone(e)) return true;
        throw e;
      }
    } else return true;
    this.log("spool_replayed", { match_id: id, status });
    return true;
  }

  /** Refused results go first when the spool is over its bounds. */
  pruneSpool(): void {
    const dir = join(this.cfg.stateDir, "spool");
    const rejected = join(dir, "rejected");
    const items = [...oldestFirst(list(rejected)), ...oldestFirst(list(dir).filter((i) => i.path !== rejected))];
    prune(items, this.cfg.limits.spool, () => false, (path) => this.log("spool_pruned", { path }));
  }
}
