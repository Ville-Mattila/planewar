// Crash bundles (04 s9.2): the last 2,000 journal lines and the partial replay under `crash/<match_id>/`. A bundle is
// written to disk first and removed only after storage took it, so an outage delays it and loses nothing.
import { mkdirSync, readFileSync, readdirSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";
import { CRASH_LINES, type AgentConfig } from "./config.ts";
import { list, prune } from "./house.ts";
import type { Journal } from "./journal.ts";
import { putObject } from "./s3.ts";

const REPLAY_NAMES = ["replay.pwr", "replay.pwr.part"]; // ReplayWriter streams to `.part` and renames in finish()
const STALE_TMP_MS = 3600_000;

export interface Crash {
  tag: string;
  slot: number;
  matchId: string | null; // null: a process that never had a match
  replayDir: string;
  secrets: string[]; // removed from the log text
  why: string;
}

type Log = (event: string, fields?: Record<string, unknown>) => void;

// Any case: the join keys are hex and may be printed either way.
function redact(text: string, secret: string): string {
  return text.replace(new RegExp(secret.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "gi"), "[redacted]");
}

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

  /** Writes the bundle to disk (after journald had time to read the dead process's last lines) and removes the
   * process's replay directory; the replay is moved, not copied, so a nearly full disk still takes it. */
  async collect(c: Crash): Promise<void> {
    await new Promise((done) => setTimeout(done, this.cfg.journalSettleMs));
    let text: string;
    try {
      text = await this.journal.tail(c.tag, CRASH_LINES);
    } catch (e) {
      text = `the journal could not be read: ${(e as Error).message}\n`;
    }
    for (const s of c.secrets) text = redact(text, s);
    const name = `${String(Date.now()).padStart(14, "0")}-${c.tag}`;
    const tmp = join(this.dir, `.${name}`);
    const prefix = c.matchId ? `crash/${c.matchId}` : `crash/unallocated/${name}`;
    let replay: string | null = null;
    try {
      mkdirSync(tmp, { recursive: true });
      writeFileSync(join(tmp, "meta.json"), JSON.stringify({ prefix, why: c.why, slot: c.slot }));
      writeFileSync(join(tmp, "journal.log"), text);
      if (c.matchId) {
        replay = this.takeReplay(c.replayDir, c.matchId, tmp);
        if (!replay) this.log("crash_no_replay", { match_id: c.matchId });
      }
      renameSync(tmp, join(this.dir, name)); // complete or absent
    } catch (e) {
      // The replay goes back for the next try.
      if (replay) renameSync(join(tmp, replay), join(c.replayDir, replay.replace("replay", c.matchId!)));
      rmSync(tmp, { recursive: true, force: true });
      throw e;
    }
    rmSync(c.replayDir, { recursive: true, force: true });
    this.prune();
  }

  /** The name in the bundle of the replay it moved there, or null when the process left none. */
  private takeReplay(from: string, matchId: string, to: string): string | null {
    for (const name of REPLAY_NAMES) {
      const path = join(from, name.replace("replay", matchId));
      if (!statSync(path, { throwIfNoEntry: false })) continue;
      renameSync(path, join(to, name));
      return name;
    }
    return null;
  }

  /** Age, size and count bounds: the oldest bundle goes first, uploaded or not (a long outage must not fill the disk). */
  prune(): void {
    const all = list(this.dir);
    const dropped = (path: string): void => this.log("crash_bundle_dropped", { path });
    const tmp = (path: string): boolean => basename(path).startsWith(".");
    prune(all.filter((i) => tmp(i.path)), { maxAgeMs: STALE_TMP_MS, maxBytes: Infinity }, () => false, dropped);
    prune(all.filter((i) => !tmp(i.path)).sort((a, b) => a.path.localeCompare(b.path)), this.cfg.limits.crash,
      () => false, dropped);
  }

  /** Uploads what is pending, oldest first; a bundle that fails stays for the next call. One run at a time. */
  flush(): Promise<void> {
    this.flushing ??= this.upload()
      .catch((e: Error) => this.log("crash_flush_failed", { message: e.message }))
      .finally(() => this.flushing = null);
    return this.flushing;
  }

  private async upload(): Promise<void> {
    for (const name of this.pending()) {
      const dir = join(this.dir, name);
      try {
        const meta = JSON.parse(readFileSync(join(dir, "meta.json"), "utf8"));
        for (const file of ["journal.log", ...REPLAY_NAMES]) {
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
