// The agent's HTTP surface (04 s9.3, s12.2, s14): the allocation relay FleetManager calls with the host's agent secret,
// `/health` for Caddy, the match processes' metric push and the Prometheus scrape. Plain HTTP on the private network.
import { createHash, timingSafeEqual } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { SHA256_HEX, UUID } from "../requests.ts";
import type { AgentConfig } from "./config.ts";
import { PUSH_BODY_LIMIT, parsePush, type MetricsStore } from "./metrics.ts";
import type { Pool } from "./pool.ts";

const BODY_LIMIT = 64 * 1024;
const ROUTE = /^\/slots\/([0-6])\/(allocate|kill|metrics)$/;

const digest = (s: string): Buffer => createHash("sha256").update(s).digest();

async function readJson(req: IncomingMessage, limit = BODY_LIMIT): Promise<any> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > limit) throw new Error("too large");
    chunks.push(chunk);
  }
  return JSON.parse(Buffer.concat(chunks).toString("utf8"));
}

async function relay(pool: Pool, slot: number, what: string, req: IncomingMessage): Promise<number> {
  let body: any;
  try {
    body = await readJson(req);
  } catch {
    return 400;
  }
  const hash = body?.process_token_hash;
  if (hash !== undefined && !(typeof hash === "string" && new RegExp(SHA256_HEX).test(hash))) return 400;
  if (hash === undefined) return 400; // without it the call could hit a newer process of the slot
  if (what === "kill") return await pool.kill(slot, hash) ? 204 : 500;
  if (typeof body?.config?.match_id !== "string" || !new RegExp(UUID).test(body.config.match_id)) return 400;
  return pool.allocate(slot, body.config, body.blocks ?? {}, hash);
}

// The bearer is the token of the process now in the slot: a process writes its own series and no others.
async function intake(pool: Pool, store: MetricsStore, slot: number, bearer: string, req: IncomingMessage): Promise<number> {
  const p = pool.procs.get(slot);
  if (!p || !timingSafeEqual(digest(bearer), digest(p.token))) return 401;
  let push: ReturnType<typeof parsePush>;
  try {
    push = parsePush(await readJson(req, PUSH_BODY_LIMIT));
  } catch {
    return 400;
  }
  if (!push) return 400;
  store.put(slot, push.matchId, push.samples);
  return 204;
}

export function createAgentServer(cfg: AgentConfig, pool: Pool, store: MetricsStore): Server {
  const secret = digest(cfg.agentSecret);
  const send = (res: ServerResponse, status: number, body?: unknown): void => {
    if (status >= 400) res.setHeader("connection", "close");
    res.writeHead(status, body === undefined ? {} : { "content-type": "application/json" });
    res.end(body === undefined ? "" : JSON.stringify(body));
  };
  const server = createServer((req, res) => {
    if (req.method === "GET" && req.url === "/health") {
      return send(res, 200, { ok: true, warm: pool.warm(), active: pool.active(), draining: pool.draining });
    }
    // Scraped by Prometheus on the private network; a proxied request is the public's and is refused.
    if (req.method === "GET" && req.url === "/metrics") {
      if (req.headers["x-forwarded-for"] !== undefined) return send(res, 403);
      res.writeHead(200, { "content-type": "text/plain; version=0.0.4" });
      return void res.end(store.render());
    }
    const m = ROUTE.exec(req.url ?? "");
    if (!m) return send(res, 404);
    if (req.method !== "POST") return send(res, 405);
    const header = req.headers.authorization ?? "";
    const bearer = header.startsWith("Bearer ") ? header.slice(7) : "";
    if (m[2] === "metrics") {
      return void intake(pool, store, Number(m[1]), bearer, req).then((status) => send(res, status), () => send(res, 500));
    }
    if (bearer === "" || !timingSafeEqual(digest(bearer), secret)) return send(res, 401);
    relay(pool, Number(m[1]), m[2], req).then((status) => send(res, status), () => send(res, 500));
  });
  server.requestTimeout = 10_000;
  server.headersTimeout = 5_000;
  return server;
}
