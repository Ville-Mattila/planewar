// Crash bundles (04 s9.2): the last 2,000 journal lines and the partial replay under `crash/<match_id>/`. A bundle is
// written to disk first and removed only after storage took it, so an outage delays it and loses nothing.
import { mkdirSync, readFileSync, readdirSync, renameSync, rmSync, statSync, writeFileSync, copyFileSync } from "node:fs";
import { join } from "node:path";
import { CRASH_LINES, type AgentConfig } from "./config.ts";
import type { Journal } from "./journal.ts";
import { putObject } from "./s3.ts";

export const MAX_PENDING = 50; // the oldest bundle is dropped beyond this: a crash loop must not fill the disk

export interface Crash {
  tag: string;
  slot: number;
  matchId: string | null; // null: a process that never had a match
  replayDir: string;
  secrets: string[]; // removed from the log text
  why: string;
}

type Log = (event: string, fields?: Record<string, unknown>) => void;

export class CrashBundles {
  private cfg: AgentConfig;
  private journal: Journal;
  private log: Log;
  private dir: string;
  private flushing: Promise<void> | null = null;

  constructor(cfg: AgentConfig, journal: Journal, log: Log) {
    this.cfg = cfg;
    this.journal = journal;
    this.log = log;
    this.dir = join(cfg.stateDir, "crash");
    mkdirSync(this.dir, { recursive: true });
  }

  pending(): string[] {
    return readdirSync(this.dir).filter((d) => !d.startsWith(".")).sort();
  }

  /** Writes the bundle to disk (after journald had time to read the dead process's last lines). */
  async collect(c: Crash): Promise<void> {
    await new Promise((done) => setTimeout(done, this.cfg.journalSettleMs));
    let text: string;
    try {
      text = await this.journal.tail(c.tag, CRASH_LINES);
    } catch (e) {
      text = `the journal could not be read: ${(e as Error).message}\n`;
    }
    for (const s of c.secrets) text = text.replaceAll(s, "[redacted]");
    const name = `${String(Date.now()).padStart(14, "0")}-${c.tag}`;
    const tmp = join(this.dir, `.${name}`);
    mkdirSync(tmp, { recursive: true });
    const prefix = c.matchId ? `crash/${c.matchId}` : `crash/unallocated/${name}`;
    writeFileSync(join(tmp, "meta.json"), JSON.stringify({ prefix, why: c.why, slot: c.slot }));
    writeFileSync(join(tmp, "journal.log"), text);
    const replay = c.matchId ? join(c.replayDir, `${c.matchId}.pwr`) : null;
    if (replay) {
      try {
        copyFileSync(replay, join(tmp, "replay.pwr"));
      } catch {
        this.log("crash_no_replay", { match_id: c.matchId });
      }
    }
    renameSync(tmp, join(this.dir, name)); // complete or absent
    for (const old of this.pending().slice(0, -MAX_PENDING)) rmSync(join(this.dir, old), { recursive: true, force: true });
  }

  /** Uploads what is pending, oldest first; a bundle that fails stays for the next call. One run at a time. */
  flush(): Promise<void> {
    this.flushing ??= this.upload().finally(() => this.flushing = null);
    return this.flushing;
  }

  private async upload(): Promise<void> {
    for (const name of this.pending()) {
      const dir = join(this.dir, name);
      try {
        const meta = JSON.parse(readFileSync(join(dir, "meta.json"), "utf8"));
        for (const file of ["journal.log", "replay.pwr"]) {
          if (!statSync(join(dir, file), { throwIfNoEntry: false })) continue;
          await putObject(this.cfg.s3, `${meta.prefix}/${file}`, readFileSync(join(dir, file)));
        }
        rmSync(dir, { recursive: true, force: true });
        this.log("crash_uploaded", { prefix: meta.prefix });
      } catch (e) {
        this.log("crash_upload_failed", { bundle: name, message: (e as Error).message }); // the others still go
      }
    }
  }
}
