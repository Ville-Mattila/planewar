// Routing and authentication of the 04 s9.3 API (NET-28). Caddy terminates TLS; this listens on loopback by default.
// A caller is authenticated before its body is read; secrets are compared as SHA-256 digests in constant time.
import { createHash, timingSafeEqual } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { allocate, hostLoads, register } from "./allocator.ts";
import { CRASH_PATH, crashMetrics, crashRoute, schedulePruning } from "./crash.ts";
import { abort, heartbeat, report, result } from "./matches.ts";
import { opsMetrics } from "./ops.ts";
import { DRAIN, UUID } from "./requests.ts";
import { schemaErrors } from "./schema.ts";
import { LIVE, PHASE_PLAYING, matchRow, type Reply, type Service } from "./service.ts";

export const BODY_LIMIT = 64 * 1024;
const LOOPBACK = new Set(["127.0.0.1", "::1", "::ffff:127.0.0.1"]);

const digest = (s: string): Buffer => createHash("sha256").update(s).digest();
export const sha256Hex = (s: string): string => digest(s).toString("hex");

function bearer(req: IncomingMessage): string {
  const h = req.headers.authorization ?? "";
  return h.startsWith("Bearer ") ? h.slice(7) : "";
}

const is = (token: string, secret: string): boolean => timingSafeEqual(digest(token), digest(secret)) && token !== "";

/** A JSON object body, or the reply that refuses it. An empty body reads as {}. */
async function readBody(req: IncomingMessage): Promise<{ body: unknown } | { refused: Reply }> {
  const tooBig: Reply = { status: 413, body: { errors: ["body too large"] } };
  if (Number(req.headers["content-length"] ?? 0) > BODY_LIMIT) return { refused: tooBig };
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > BODY_LIMIT) return { refused: tooBig };
    chunks.push(chunk);
  }
  if (size === 0) return { body: {} };
  if (!String(req.headers["content-type"] ?? "").startsWith("application/json")) {
    return { refused: { status: 415, body: { errors: ["application/json only"] } } };
  }
  try {
    const body = JSON.parse(Buffer.concat(chunks).toString("utf8"));
    if (typeof body === "object" && body !== null && !Array.isArray(body)) return { body };
  } catch {
    // fall through: not JSON
  }
  return { refused: { status: 400, body: { errors: ["not a JSON object"] } } };
}

function health(svc: Service): Reply {
  const warm = hostLoads(svc).filter((l) => l.up).reduce((n, l) => n + l.warm.length, 0);
  const playing = svc.db.prepare(`SELECT COUNT(*) AS n FROM matches WHERE status IN ${LIVE} AND phase = ?`)
    .get(PHASE_PLAYING) as any;
  return { status: 200, body: { ok: true, warm_total: warm, playing_total: playing.n } };
}

function metrics(svc: Service): string {
  const loads = hostLoads(svc);
  const up = loads.filter((l) => l.up);
  const count = (sql: string): number => (svc.db.prepare(sql).get() as any).n;
  const m = svc.metrics;
  return [
    `fm_warm ${up.reduce((n, l) => n + l.warm.length, 0)}`,
    `fm_playing ${count(`SELECT COUNT(*) AS n FROM matches WHERE status IN ${LIVE} AND phase = ${PHASE_PLAYING}`)}`,
    ...Object.entries(m.allocations).map(([k, v]) => `fm_allocations_total{result="${k}"} ${v}`),
    `fm_allocation_latency_ms_sum ${m.latencySumMs}`,
    `fm_allocation_latency_ms_count ${m.latencyCount}`,
    `fm_results_pending ${count("SELECT COUNT(*) AS n FROM outbox WHERE rpc = 'match_result'")}`,
    `fm_dead_letter ${count("SELECT COUNT(*) AS n FROM dead_letter")}`,
    `fm_hosts_up ${up.length}`,
    ...opsMetrics(svc),
    ...crashMetrics(svc),
    "",
  ].join("\n");
}

function fleet(svc: Service): Reply {
  return {
    status: 200,
    body: {
      hosts: hostLoads(svc).map((l) => ({
        name: l.host.name, region: l.host.region, warm: l.warm.length, allocated: l.active,
        playing: (svc.db.prepare(`SELECT COUNT(*) AS n FROM matches WHERE host = ? AND status IN ${LIVE} AND phase = ?`)
          .get(l.host.name, PHASE_PLAYING) as any).n,
        draining: l.draining, version: l.version, last_seen: Math.floor(l.lastSeenMs / 1000),
      })),
    },
  };
}

interface Route {
  method: "GET" | "POST";
  /** null = 401. Runs before the body is read. */
  auth: (svc: Service, req: IncomingMessage, id: string) => string | null;
  run: (svc: Service, id: string, body: unknown, who: string) => Reply | Promise<Reply>;
}

const nakama: Route["auth"] = (svc, req) =>
  is(bearer(req), svc.cfg.nakamaSecret) && req.headers["x-nakama-request-id"] ? "nakama" : null;
const admin: Route["auth"] = (svc, req) => is(bearer(req), svc.cfg.adminToken) ? "admin" : null;
const agent: Route["auth"] = (svc, req, name) => {
  const host = svc.cfg.hosts.get(name);
  return host && is(bearer(req), host.agentSecret) ? "agent" : null;
};
// The process that was given this match, and no other.
const ownProcess: Route["auth"] = (svc, req, id) => {
  const m = new RegExp(UUID).test(id) ? matchRow(svc, id) : undefined;
  const token = bearer(req);
  return m && token !== "" && timingSafeEqual(digest(token), Buffer.from(m.token_hash, "hex")) ? "process" : null;
};

function onMatch(run: (svc: Service, m: NonNullable<ReturnType<typeof matchRow>>, body: any, who: string) =>
Reply | Promise<Reply>): Route["run"] {
  return (svc, id, body, who) => {
    const m = matchRow(svc, id);
    return m ? run(svc, m, body, who) : { status: 404 };
  };
}

function drain(on: boolean): Route["run"] {
  return (svc, name, body) => {
    const errors = schemaErrors(body, DRAIN);
    if (errors.length > 0) return { status: 400, body: { errors } };
    const r = svc.db.prepare("UPDATE hosts SET draining = ? WHERE name = ?").run(on ? 1 : 0, name);
    if (r.changes === 0) return { status: 404 };
    svc.log(on ? "host_drain" : "host_undrain", { host: name });
    return { status: on ? 202 : 204 };
  };
}

// The result spool is replayed by the agent after the process has exited (04 s9.4).
const processOrAgent: Route["auth"] = (svc, req, id) =>
  ownProcess(svc, req, id) ?? (new RegExp(UUID).test(id) ? agent(svc, req, matchRow(svc, id)?.host ?? "") : null);

const ROUTES: [RegExp, Route][] = [
  [/^\/v1\/allocate$/, { method: "POST", auth: nakama, run: (svc, _id, body) => allocate(svc, body) }],
  [/^\/v1\/agents\/([a-z0-9-]+)\/register$/,
    { method: "POST", auth: agent, run: (svc, id, body) => register(svc, svc.cfg.hosts.get(id)!, body) }],
  [/^\/v1\/matches\/([^/]+)\/heartbeat$/, { method: "POST", auth: ownProcess, run: onMatch(heartbeat) }],
  [/^\/v1\/matches\/([^/]+)\/result$/, { method: "POST", auth: processOrAgent, run: onMatch(result) }],
  [/^\/v1\/matches\/([^/]+)\/abort$/, {
    method: "POST", auth: (svc, req, id) => admin(svc, req, id) ?? ownProcess(svc, req, id),
    run: onMatch((svc, m, body, who) => abort(svc, m, body, who === "admin" ? "admin" : "process")),
  }],
  [/^\/v1\/matches\/([^/]+)\/report$/, { method: "POST", auth: ownProcess, run: onMatch(report) }],
  [/^\/v1\/hosts\/([a-z0-9-]+)\/drain$/, { method: "POST", auth: admin, run: drain(true) }],
  [/^\/v1\/hosts\/([a-z0-9-]+)\/undrain$/, { method: "POST", auth: admin, run: drain(false) }],
  [/^\/v1\/fleet$/, {
    method: "GET", auth: (svc, req, id) => admin(svc, req, id) ?? nakama(svc, req, id), run: (svc) => fleet(svc),
  }],
  [/^\/v1\/health$/, { method: "GET", auth: () => "anyone", run: (svc) => health(svc) }],
];

function send(res: ServerResponse, status: number, text: string, type: string): void {
  // A refused request may leave body bytes unread: close instead of reusing the connection.
  if (status >= 400) res.setHeader("connection", "close");
  res.writeHead(status, text === "" ? {} : { "content-type": type, "cache-control": "no-store" });
  res.end(text);
}

async function handle(svc: Service, req: IncomingMessage, res: ServerResponse): Promise<Reply> {
  const path = (req.url ?? "").split("?")[0];
  if (path === CRASH_PATH) return crashRoute(svc, req, res, readBody);
  for (const [pattern, route] of ROUTES) {
    const match = pattern.exec(path);
    if (!match) continue;
    if (req.method !== route.method) return { status: 405 };
    const id = match[1] ?? "";
    const who = route.auth(svc, req, id);
    if (!who) return { status: 401 };
    if (route.method === "GET") return route.run(svc, id, {}, who);
    const read = await readBody(req);
    return "refused" in read ? read.refused : route.run(svc, id, read.body, who);
  }
  return { status: 404 };
}

export function createHttpServer(svc: Service): Server {
  const server = createServer((req, res) => {
    // /metrics is loopback only (04 s9.3); a proxied request carries X-Forwarded-For and is refused.
    if (req.url === "/metrics" && req.method === "GET") {
      const local = LOOPBACK.has(req.socket.remoteAddress ?? "") && req.headers["x-forwarded-for"] === undefined;
      if (local) send(res, 200, metrics(svc), "text/plain; version=0.0.4");
      else send(res, 403, "", "");
      return;
    }
    handle(svc, req, res).then(
      (r) => send(res, r.status, r.body === undefined ? "" : JSON.stringify(r.body), "application/json"),
      (e: Error) => {
        svc.log("error", { message: e.message });
        send(res, 500, "", "");
      },
    );
  });
  server.requestTimeout = 10_000;
  server.headersTimeout = 5_000;
  schedulePruning(svc, server);
  return server;
}
