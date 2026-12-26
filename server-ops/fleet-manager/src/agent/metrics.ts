// The agent's Pushgateway-style intake and its Prometheus scrape (04 s14; NET-35). Match processes POST sample lists;
// only the metrics, label names and label values below are taken, so no name, id or address can reach Prometheus.
import { join } from "node:path";
import { LOG_UPLOAD_STAMP, diskUsedPct, stampSeconds, type DiskUse } from "../ops_metrics.ts";
import { UUID } from "../requests.ts";
import type { AgentConfig } from "./config.ts";
import type { Pool } from "./pool.ts";

export const STALE_MS = 15_000; // three missed pushes: the series go away
export const PUSH_BODY_LIMIT = 64 * 1024;
const MAX_SAMPLES = 600;

const PHASE = /^(poll|commands|inputs|sim|interest|snapshots|events|replay|housekeeping|total)$/;
const SLOT = /^[0-7]$/;
const WORD = /^[a-z_]{1,40}$/;

export interface MetricDef {
  type: "gauge" | "counter";
  labels: Record<string, RegExp>;
}

const gauge = (labels: MetricDef["labels"] = {}): MetricDef => ({ type: "gauge", labels });
const counter = (labels: MetricDef["labels"] = {}): MetricDef => ({ type: "counter", labels });

/** What a match process may push (`server/metrics/MatchMetrics`); `slot` is the player slot. */
export const PUSHED: Record<string, MetricDef> = {
  pw_tick_ms: gauge({ phase: PHASE, quantile: /^0\.(5|95|99)$/ }),
  pw_entities: gauge(),
  pw_projectiles: gauge(),
  pw_clients: gauge(),
  pw_bytes_out_per_s: gauge({ slot: SLOT }),
  pw_bytes_in_per_s: gauge({ slot: SLOT }),
  pw_rtt_ms: gauge({ slot: SLOT }),
  pw_loss_pct: gauge({ slot: SLOT }),
  pw_snapshot_bytes: counter({ tier: /^[abc]$/ }),
  pw_keyframes_total: counter({ reason: WORD }),
  pw_governor_level: gauge({ slot: SLOT }),
  pw_commands_total: counter({ kind: WORD, result: WORD }),
  pw_strikes_total: counter(),
  pw_replay_bytes: gauge(),
};

export type Sample = [string, Record<string, string>, number];

interface Push {
  tag: string;
  matchId: string;
  samples: Sample[];
  ms: number;
}

/** The body's samples, or null when anything in it is not of the table. */
export function parsePush(body: any): { matchId: string; samples: Sample[] } | null {
  const id = body?.match_id;
  if (typeof id !== "string" || (id !== "" && !new RegExp(UUID).test(id))) return null;
  if (!Array.isArray(body.samples) || body.samples.length > MAX_SAMPLES) return null;
  const seen = new Set<string>();
  for (const s of body.samples) {
    if (!Array.isArray(s) || s.length !== 3 || typeof s[0] !== "string" || !Object.hasOwn(PUSHED, s[0])) return null;
    const [name, labels, value] = s;
    const want = PUSHED[name].labels;
    if (typeof labels !== "object" || labels === null || typeof value !== "number" || !Number.isFinite(value)) return null;
    if (Object.keys(labels).length !== Object.keys(want).length) return null;
    for (const [k, re] of Object.entries(want)) {
      if (!Object.hasOwn(labels, k) || typeof labels[k] !== "string" || !re.test(labels[k])) return null;
    }
    const key = `${name} ${Object.keys(want).map((k) => labels[k]).join(" ")}`;
    if (seen.has(key)) return null; // Prometheus refuses a scrape with a series twice
    seen.add(key);
  }
  return { matchId: id, samples: body.samples };
}

const line = (name: string, labels: Record<string, string>, value: number): string =>
  `${name}{${Object.entries(labels).map(([k, v]) => `${k}="${v}"`).join(",")}} ${value}`;

export class MetricsStore {
  now: () => number = Date.now;
  disk: DiskUse = diskUsedPct;
  private pushes = new Map<number, Push>();
  private cfg: AgentConfig;
  private pool: Pool;

  constructor(cfg: AgentConfig, pool: Pool) {
    this.cfg = cfg;
    this.pool = pool;
  }

  /** Keeps the last push of the process now in `slot`. */
  put(slot: number, matchId: string, samples: Sample[]): void {
    const p = this.pool.procs.get(slot);
    if (p) this.pushes.set(slot, { tag: p.tag, matchId, samples, ms: this.now() });
  }

  /** The Prometheus text format. Every series has `host`; a process's also `process` (its pool slot). */
  render(): string {
    const host = this.cfg.host;
    const own = (name: string, value: number): [string, string[]] => [name, [line(name, { host }, value)]];
    const families = new Map<string, string[]>([
      own("fa_warm", this.pool.warm()),
      own("fa_active", this.pool.active()),
      own("fa_draining", this.pool.draining ? 1 : 0),
      own("fa_log_upload_last_success_timestamp_seconds", stampSeconds(join(this.cfg.stateDir, LOG_UPLOAD_STAMP))),
    ]);
    const used = this.disk(this.cfg.stateDir);
    if (Number.isFinite(used)) families.set(...own("fa_disk_used_pct", used));
    const add = (name: string, text: string): void => {
      if (!families.has(name)) families.set(name, []);
      families.get(name)!.push(text);
    };
    for (const [slot, push] of this.pushes) {
      // A process that is gone, or has stopped pushing, takes its series with it.
      if (this.pool.procs.get(slot)?.tag !== push.tag || this.now() - push.ms > STALE_MS) {
        this.pushes.delete(slot);
        continue;
      }
      const base = { host, process: String(slot) };
      if (push.matchId !== "") add("pw_match_info", line("pw_match_info", { ...base, match_id: push.matchId }, 1));
      for (const [name, labels, value] of push.samples) add(name, line(name, { ...base, ...labels }, value));
    }
    const out: string[] = [];
    for (const [name, lines] of families) out.push(`# TYPE ${name} ${PUSHED[name]?.type ?? "gauge"}`, ...lines);
    return `${out.join("\n")}\n`;
  }
}
