// The agent's HTTP surface (04 s9.3, s12.2): the allocation relay FleetManager calls with the host's agent secret, and
// `/health` for Caddy. Plain HTTP on the private network.
import { createHash, timingSafeEqual } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { SHA256_HEX, UUID } from "../requests.ts";
import type { AgentConfig } from "./config.ts";
import type { Pool } from "./pool.ts";

const BODY_LIMIT = 64 * 1024;
const ROUTE = /^\/slots\/([0-6])\/(allocate|kill)$/;

const digest = (s: string): Buffer => createHash("sha256").update(s).digest();

async function readJson(req: IncomingMessage): Promise<any> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > BODY_LIMIT) throw new Error("too large");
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

export function createAgentServer(cfg: AgentConfig, pool: Pool): Server {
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
    const m = ROUTE.exec(req.url ?? "");
    if (!m) return send(res, 404);
    if (req.method !== "POST") return send(res, 405);
    const header = req.headers.authorization ?? "";
    if (!header.startsWith("Bearer ") || !timingSafeEqual(digest(header.slice(7)), secret)) return send(res, 401);
    relay(pool, Number(m[1]), m[2], req).then((status) => send(res, status), () => send(res, 500));
  });
  server.requestTimeout = 10_000;
  server.headersTimeout = 5_000;
  return server;
}
