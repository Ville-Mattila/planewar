// POST /v1/crash (NET-41, 04 s9.3): anonymous client crash reports. No authentication; 10 requests per IP per hour;
// stored as one JSON file each under <crash dir>/client/ for 30 days. The IP lives only in this process's memory for the
// rate limit: it is never stored or logged, and a report has no account or device field (unknown keys are refused).
import { randomBytes } from "node:crypto";
import { mkdirSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import type { IncomingMessage, Server, ServerResponse } from "node:http";
import { dirname, join } from "node:path";
import { schemaErrors, type Schema } from "./schema.ts";
import type { Reply, Service } from "./service.ts";

export const CRASH_PATH = "/v1/crash";
export const PER_IP_PER_HOUR = 10; // 04 s9.3
export const TAIL_MAX_BYTES = 16 * 1024; // 04 s9.3
export const KEEP_DAYS = 30; // 04 s9.3
export const MAX_STORED = 5000; // about 100 MB at most; more is refused until old reports expire
const MAX_TRACKED_IPS = 20_000;
const MAX_BUILD_LABELS = 50;
const HOUR_MS = 3_600_000;
const FILE = /^(\d{13})-[0-9a-f]{16}\.json$/;

const name = (pattern: string): Schema => ({ type: "string", pattern });
const FIELDS: Schema = {
  build_id: name("^[0-9][0-9A-Za-z.+-]{0,31}(/[0-9a-f]{8})?$"),
  platform: name("^[a-z0-9_]{1,16}$"),
  signal: name("^[a-z_]{1,32}$"),
  log_tail: { type: "string", maxLength: TAIL_MAX_BYTES },
  session_kind: name("^[a-z_]{1,16}$"),
};
export const CRASH: Schema = {
  type: "object", additionalProperties: false, required: Object.keys(FIELDS), properties: FIELDS,
};

// A second line of defence behind the client's own scrubbing (godot/src/app/crash/crash_scrub.gd).
const SCRUB: [RegExp, string][] = [
  [/((?:users|home)[\\/]+)[^\\/\r\n"':]+/gi, "$1<user>"],
  [/[\w.+-]+@[\w-]+(?:\.[\w-]+)+/g, "<email>"],
  [/eyJ[\w-]+\.[\w-]+\.[\w-]+/g, "<token>"],
  [/\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/gi, "<id>"],
  [/\b(token|secret|password|authorization|device_id|user_id|session_id|display_name)(["']?\s*[:=]\s*["']?(?:bearer )?)[^\s"',}]+/gi,
    "$1$2<redacted>"],
  [/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, "<ip>"],
  [/(?<![\w:])(?:[0-9a-f]{0,4}:){3,7}[0-9a-f]{0,4}(?![\w:])/gi, "<ip>"],
  [/(?<![\w:])[0-9a-f]{1,4}::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4})*)?(?![\w:])/gi, "<ip>"],
  [/\b(?=[\w+-]*\d)[A-Za-z0-9_+-]{32,}={0,2}/g, "<token>"],
];

export function scrubTail(text: string): string {
  return SCRUB.reduce((t, [pattern, to]) => t.replace(pattern, to), text);
}

interface State {
  hits: Map<string, number[]>;
  stored: number;
  prunedMs: number;
  counts: Map<string, number>; // "platform|build" -> reports since start, for /metrics
}

const states = new WeakMap<Service, State>();

export function crashDir(svc: Service): string {
  return join(svc.cfg.crashDir || join(dirname(svc.cfg.dbPath), "crash"), "client");
}

function stateOf(svc: Service): State {
  let s = states.get(svc);
  if (!s) {
    let stored = 0;
    try {
      stored = readdirSync(crashDir(svc)).filter((f) => FILE.test(f)).length;
    } catch {
      // no report yet
    }
    s = { hits: new Map(), stored, prunedMs: 0, counts: new Map() };
    states.set(svc, s);
  }
  return s;
}

const PRIVATE = /^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|::1$|f[cd][0-9a-f]{2}:)/i;

/** The rate limit key: the caller's IPv4 address or IPv6 /64. Behind Caddy (a loopback or private peer) the last
 * X-Forwarded-For entry is the address Caddy saw; a public peer's header is ignored. */
export function clientKey(remote: string, forwarded: string | undefined): string {
  let ip = remote.replace(/^::ffff:/i, "");
  const last = (forwarded ?? "").split(",").pop()!.trim().replace(/^::ffff:/i, "");
  if (last !== "" && PRIVATE.test(ip)) ip = last;
  if (!ip.includes(":")) return ip;
  const [head, tail] = ip.toLowerCase().split("::");
  const left = head ? head.split(":") : [];
  const right = tail ? tail.split(":") : [];
  const zeros = tail === undefined ? [] : Array(Math.max(0, 8 - left.length - right.length)).fill("0");
  return [...left, ...zeros, ...right].slice(0, 4).map((g) => g.replace(/^0+(?=.)/, "")).join(":");
}

/** Counts one request against `key`; false once it has had PER_IP_PER_HOUR inside the last hour. */
function take(svc: Service, key: string): boolean {
  const s = stateOf(svc);
  const now = svc.now();
  const fresh = (s.hits.get(key) ?? []).filter((t) => now - t < HOUR_MS);
  if (fresh.length >= PER_IP_PER_HOUR) return false;
  if (!s.hits.has(key) && s.hits.size >= MAX_TRACKED_IPS) {
    for (const [k, times] of s.hits) if (now - times[times.length - 1] >= HOUR_MS) s.hits.delete(k);
    if (s.hits.size >= MAX_TRACKED_IPS) return false;
  }
  fresh.push(now);
  s.hits.set(key, fresh);
  return true;
}

/** Prunes while `server` listens: at the start, then hourly. createHttpServer registers it. */
export function schedulePruning(svc: Service, server: Server): void {
  server.once("listening", () => {
    const run = (): void => {
      try {
        pruneCrashes(svc);
      } catch (e) {
        svc.log("error", { message: (e as Error).message });
      }
    };
    run();
    const timer = setInterval(run, HOUR_MS);
    timer.unref();
    server.once("close", () => clearInterval(timer));
  });
}

/** Deletes reports older than KEEP_DAYS; does work at most once an hour. */
export function pruneCrashes(svc: Service): void {
  const s = stateOf(svc);
  const now = svc.now();
  if (now - s.prunedMs < HOUR_MS) return;
  s.prunedMs = now;
  let files: string[];
  try {
    files = readdirSync(crashDir(svc)).filter((f) => FILE.test(f));
  } catch {
    return;
  }
  const old = files.filter((f) => now - Number(FILE.exec(f)![1]) > KEEP_DAYS * 24 * HOUR_MS);
  for (const f of old) rmSync(join(crashDir(svc), f), { force: true });
  s.stored = files.length - old.length;
}

function store(svc: Service, body: unknown): Reply {
  const errors = schemaErrors(body, CRASH);
  if (errors.length === 0 && Buffer.byteLength((body as any).log_tail, "utf8") > TAIL_MAX_BYTES) {
    errors.push("body.log_tail: too long");
  }
  if (errors.length > 0) return { status: 400, body: { errors } };
  const s = stateOf(svc);
  if (s.stored >= MAX_STORED) return { status: 503, body: { retry_after_ms: HOUR_MS } };
  const r = body as Record<string, string>;
  const report = {
    received_at: new Date(svc.now()).toISOString(),
    build_id: r.build_id, platform: r.platform, signal: r.signal, session_kind: r.session_kind,
    log_tail: scrubTail(r.log_tail),
  };
  mkdirSync(crashDir(svc), { recursive: true });
  writeFileSync(join(crashDir(svc), `${svc.now()}-${randomBytes(8).toString("hex")}.json`), JSON.stringify(report));
  s.stored += 1;
  const builds = s.counts.size < MAX_BUILD_LABELS || s.counts.has(`${r.platform}|${r.build_id}`);
  const label = builds ? `${r.platform}|${r.build_id}` : "other|other";
  s.counts.set(label, (s.counts.get(label) ?? 0) + 1);
  svc.log("crash_stored", { platform: r.platform, build_id: r.build_id, signal: r.signal });
  return { status: 204 };
}

export function crashMetrics(svc: Service): string[] {
  return [...stateOf(svc).counts].map(([label, n]) => {
    const [platform, build] = label.split("|");
    return `fm_crash_reports_total{platform="${platform}",build="${build}"} ${n}`;
  });
}

type ReadBody = (req: IncomingMessage) => Promise<{ body: unknown } | { refused: Reply }>;

/** The whole route. Sets the CORS headers the web export needs (a cross-origin JSON POST is preflighted). */
export async function crashRoute(svc: Service, req: IncomingMessage, res: ServerResponse, read: ReadBody): Promise<Reply> {
  res.setHeader("access-control-allow-origin", "*");
  if (req.method === "OPTIONS") {
    res.setHeader("access-control-allow-methods", "POST");
    res.setHeader("access-control-allow-headers", "content-type");
    res.setHeader("access-control-max-age", "86400");
    return { status: 204 };
  }
  if (req.method !== "POST") return { status: 405 };
  const forwarded = req.headers["x-forwarded-for"];
  const key = clientKey(req.socket.remoteAddress ?? "", Array.isArray(forwarded) ? forwarded.join(",") : forwarded);
  if (!take(svc, key)) return { status: 429, body: { retry_after_ms: HOUR_MS } };
  const got = await read(req);
  return "refused" in got ? got.refused : store(svc, got.body);
}
