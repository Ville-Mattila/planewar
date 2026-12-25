// Host pools and allocation (04 s9.2, s9.3; R0 C1-22): register, least-loaded pick, the 6-active cap, ACK with one retry,
// signed JoinTokens. A slot's process hosts one match in its life, so a token hash seen in `matches` is never warm.
import { createHash, randomBytes } from "node:crypto";
import type { HostConfig } from "./config.ts";
import { crash } from "./matches.ts";
import { killSlot } from "./reap.ts";
import { ALLOCATE, REGISTER, UUID } from "./requests.ts";
import { schemaErrors } from "./schema.ts";
import { LIFETIME_S, SPECTATOR_SLOT, signJoinToken, uuidBytes } from "./join_token.ts";
import { HOST_SILENT_MS, LIVE, atomically, matchRow, type MatchRow, type Reply, type Service } from "./service.ts";

const RETRY_AFTER_MS = 2000;
const ENET_PORT_BASE = 30000; // server_flags.gd
const PICK_DOCTRINE = 255;
const FLAG_CHAT_ALLOWED = 1; // 04 s11.1
const FLAG_ANALYTICS_OPT_OUT = 2;
const FLAG_DELAYED = 8;
const ROLES: Record<string, number> = { player: 0, spectator: 1 };

const bad = (errors: string[]): Reply => ({ status: 400, body: { errors: errors.slice(0, 8) } });
const noCapacity: Reply = { status: 503, body: { retry_after_ms: RETRY_AFTER_MS } };

export function register(svc: Service, host: HostConfig, body: any): Reply {
  const errors = schemaErrors(body, REGISTER);
  if (errors.length > 0) return bad(errors);
  const pool: { slot: number; process_token_hash: string; state: number }[] = body.pool;
  if (new Set(pool.map((p) => p.slot)).size !== pool.length
    || new Set(pool.map((p) => p.process_token_hash)).size !== pool.length) return bad(["body.pool: repeated entry"]);
  atomically(svc.db, () => storePool(svc, host, body, pool));
  svc.registered.add(host.name);
  return registerAnswer(svc, host);
}

// 204, unless the agent has something to do (NET-29): drain its warm processes, or look at a process that is still
// listed although its match was given up (heartbeat or host lost, or the process's own abort). Never killed from here.
function registerAnswer(svc: Service, host: HostConfig): Reply {
  const drain = (svc.db.prepare("SELECT draining FROM hosts WHERE name = ?").get(host.name) as any).draining === 1;
  const lost = (svc.db.prepare("SELECT s.token_hash AS hash FROM slots s JOIN matches m ON m.host = s.host "
    + "AND m.token_hash = s.token_hash WHERE s.host = ? AND (m.status = 'CRASHED' "
    + "OR (m.status = 'ABORTED' AND m.aborted_by = 'process')) ORDER BY s.slot").all(host.name) as any[])
    .map((r) => r.hash);
  if (!drain && lost.length === 0) return { status: 204 };
  return { status: 200, body: { drain_requested: drain, lost } };
}

function storePool(svc: Service, host: HostConfig, body: any,
  pool: { slot: number; process_token_hash: string; state: number }[]): void {
  svc.db.prepare("INSERT INTO hosts (name, last_seen_ms, version, content_hash) VALUES (?, ?, ?, ?) ON CONFLICT(name) "
    + "DO UPDATE SET last_seen_ms = excluded.last_seen_ms, version = excluded.version, content_hash = excluded.content_hash")
    .run(host.name, svc.now(), body.version, body.content_hash);
  // A process that is still listed keeps its suspicion and its kill bookkeeping; a new one starts clean.
  const known = new Map((svc.db.prepare("SELECT * FROM slots WHERE host = ?").all(host.name) as any[])
    .map((r) => [r.token_hash, r]));
  svc.db.prepare("DELETE FROM slots WHERE host = ?").run(host.name);
  const insert = svc.db.prepare("INSERT INTO slots (host, slot, token_hash, state, suspect, kill_attempts, kill_next_ms, "
    + "killed) VALUES (?, ?, ?, ?, ?, ?, ?, ?)");
  for (const p of pool) {
    const k = known.get(p.process_token_hash);
    insert.run(host.name, p.slot, p.process_token_hash, p.state, k?.suspect ?? 0, k?.kill_attempts ?? 0,
      k?.kill_next_ms ?? 0, k?.killed ?? 0);
  }
  const here = new Set(pool.map((p) => `${p.slot}:${p.process_token_hash}`));
  const rows = svc.db.prepare("SELECT * FROM matches WHERE host = ? AND status = 'ALLOCATED'")
    .all(host.name) as unknown as MatchRow[];
  for (const m of rows) if (!here.has(`${m.slot}:${m.token_hash}`)) crash(svc, m, "process_gone");
  // An orphan whose process is already gone needs no kill.
  const orphans = svc.db.prepare("SELECT * FROM matches WHERE host = ? AND status = 'ORPHANED'")
    .all(host.name) as unknown as MatchRow[];
  for (const m of orphans) {
    if (here.has(`${m.slot}:${m.token_hash}`)) continue;
    svc.db.prepare("UPDATE matches SET status = 'FAILED' WHERE match_id = ?").run(m.match_id);
  }
}

export interface HostLoad {
  host: HostConfig;
  up: boolean;
  draining: boolean;
  version: string;
  contentHash: string;
  lastSeenMs: number;
  active: number; // slots with ALLOCATED .. ENDED, as reported or as assigned here
  warm: { slot: number; token_hash: string }[];
}

export function hostLoads(svc: Service): HostLoad[] {
  const out: HostLoad[] = [];
  for (const host of svc.cfg.hosts.values()) {
    const h = svc.db.prepare("SELECT * FROM hosts WHERE name = ?").get(host.name) as any;
    const busy = svc.db.prepare(`SELECT slot FROM slots WHERE host = ? AND state BETWEEN 1 AND 6 UNION `
      + `SELECT slot FROM matches WHERE host = ? AND status IN ${LIVE}`).all(host.name, host.name);
    const warm = svc.db.prepare("SELECT slot, token_hash FROM slots s WHERE host = ? AND state = 0 AND suspect = 0 "
      + "AND NOT EXISTS (SELECT 1 FROM matches m WHERE m.token_hash = s.token_hash) "
      + `AND NOT EXISTS (SELECT 1 FROM matches m WHERE m.host = s.host AND m.slot = s.slot AND m.status IN ${LIVE}) `
      + "ORDER BY slot").all(host.name) as unknown as HostLoad["warm"];
    out.push({
      host, up: svc.registered.has(host.name) && svc.now() - h.last_seen_ms < HOST_SILENT_MS, draining: h?.draining === 1,
      version: h?.version ?? "", contentHash: h?.content_hash ?? "", lastSeenMs: h?.last_seen_ms ?? 0,
      active: busy.length, warm,
    });
  }
  return out;
}

function pick(svc: Service, region: string, skip: Set<string>): HostLoad | undefined {
  return hostLoads(svc)
    .filter((l) => !skip.has(l.host.name) && l.host.region === region && l.up && !l.draining && l.warm.length > 0 && l.active < l.host.maxActive)
    .sort((a, b) => a.active - b.active || (b.host.maxActive - b.active) - (a.host.maxActive - a.active)
      || a.host.name.localeCompare(b.host.name))[0];
}

/** The MatchConfig the process receives (the body's config plus match_id and players), or what is wrong with it. */
function matchConfig(svc: Service, body: any): { config: any; errors: string[] } {
  const c = body.config;
  if ((c.match_id !== undefined && c.match_id !== body.match_id) || c.players !== undefined) {
    return { config: c, errors: ["body.config: match_id and players belong to the request"] };
  }
  const config = { ...c, match_id: body.match_id, players: body.players };
  const errors = schemaErrors(config, svc.matchSchema);
  if (errors.length > 0) return { config, errors };
  if (config.map_id === "tiny_test" && !svc.cfg.allowTinyTest) errors.push("body.config.map_id: not allocatable");
  const users = new Set<string>();
  const seats = new Set<number>();
  for (const p of config.players) {
    const role = p.role ?? "player";
    if (typeof p.user_id !== "string" || !new RegExp(UUID).test(p.user_id)) errors.push("body.players.user_id: not a uuid");
    else if (users.has(p.user_id.toLowerCase())) errors.push("body.players.user_id: repeated");
    else users.add(p.user_id.toLowerCase());
    if (!Object.hasOwn(ROLES, role)) errors.push("body.players.role: not allocatable");
    if (p.team >= config.team_count) errors.push("body.players.team: outside team_count");
    if (role !== "player") continue;
    if (!config.slots.includes(p.slot) || seats.has(p.slot)) errors.push("body.players.slot: not a free slot");
    seats.add(p.slot);
    // R0 C2-16: a quick match carries no doctrine, it is picked in LOBBY.
    if (config.mode.startsWith("pvp_") && (p.doctrine ?? PICK_DOCTRINE) !== PICK_DOCTRINE) {
      errors.push("body.players.doctrine: a quick match picks in LOBBY");
    }
  }
  return { config, errors };
}

function tokenFlags(player: any, delayed: boolean): number {
  return (player.chat_allowed === true ? FLAG_CHAT_ALLOWED : 0)
    | (player.analytics_opt_out === true ? FLAG_ANALYTICS_OPT_OUT : 0) | (delayed ? FLAG_DELAYED : 0);
}

function grant(svc: Service, host: HostConfig, slot: number, tokenHash: string, contentHash: string, config: any): Reply {
  const issuedAt = Math.floor(svc.now() / 1000);
  const tokens: Record<string, string> = {};
  for (const p of config.players) {
    const role = ROLES[p.role ?? "player"];
    tokens[p.user_id] = signJoinToken({
      role, slot: role === ROLES.spectator ? SPECTATOR_SLOT : p.slot, team: p.team, inputClass: p.input_class ?? 0,
      flags: tokenFlags(p, role === ROLES.spectator && config.mode.startsWith("pvp_")),
      contentHash16: Buffer.from(contentHash.slice(0, 4), "hex"), issuedAt, expiresAt: issuedAt + LIFETIME_S,
      matchId: uuidBytes(config.match_id), userId: uuidBytes(p.user_id), nonce: randomBytes(16),
      displayName: p.display_name ?? "",
    }, svc.cfg.joinKeys.current).toString("base64url");
  }
  return {
    status: 200,
    body: {
      host: host.domain, enet: { ip: host.ip, port: ENET_PORT_BASE + slot }, ws_url: `wss://${host.domain}/m/${slot}`,
      tokens, process_id: `${host.name}-${slot}-${tokenHash.slice(0, 12)}`, expires_at: issuedAt + LIFETIME_S,
    },
  };
}

// A retry of the same request while the match waits for its players gets the same seat and fresh tokens.
function again(svc: Service, row: MatchRow, requestHash: string): Reply {
  if (row.request_hash !== requestHash) return { status: 409, body: { errors: ["match_id already used"] } };
  if (row.status === "ALLOCATING" || row.status === "ORPHANED") return noCapacity;
  const host = svc.cfg.hosts.get(row.host);
  const h = svc.db.prepare("SELECT content_hash FROM hosts WHERE name = ?").get(row.host) as any;
  if (row.status !== "ALLOCATED" || !host || !h) return { status: 409, body: { errors: ["match is over"] } };
  return grant(svc, host, row.slot, row.token_hash, h.content_hash, JSON.parse(row.config));
}

type Attempt = "no_capacity" | "ack_failed" | Reply;

async function attempt(svc: Service, body: any, config: any, requestHash: string,
  unreachable: Set<string>): Promise<Attempt> {
  const load = pick(svc, body.region, unreachable);
  if (!load) return "no_capacity";
  const { slot, token_hash } = load.warm[0];
  svc.allocating.add(body.match_id);
  try {
    return await offer(svc, body, config, requestHash, load, slot, token_hash, unreachable);
  } finally {
    svc.allocating.delete(body.match_id); // a row still ALLOCATING from here on is reap's
  }
}

async function offer(svc: Service, body: any, config: any, requestHash: string, load: HostLoad, slot: number,
  token_hash: string, unreachable: Set<string>): Promise<Attempt> {
  // Written before the await: a concurrent allocate sees the slot taken and the host one busier.
  svc.db.prepare("INSERT INTO matches (match_id, host, slot, token_hash, status, config, request_hash, created_ms, "
    + "last_beat_ms) VALUES (?, ?, ?, ?, 'ALLOCATING', ?, ?, ?, ?)")
    .run(body.match_id, load.host.name, slot, token_hash, JSON.stringify(config), requestHash, svc.now(), svc.now());
  // The hash names the process this is meant for: the slot may hold a newer one that the next register will report.
  const offered = { config, blocks: body.blocks ?? {}, process_token_hash: token_hash };
  const ack = await svc.relay.allocate(load.host, slot, offered);
  if (ack === "ack") {
    svc.db.prepare("UPDATE matches SET status = 'ALLOCATED', last_beat_ms = ? WHERE match_id = ? AND status = 'ALLOCATING'")
      .run(svc.now(), body.match_id);
    if (matchRow(svc, body.match_id)?.status !== "ALLOCATED") return "ack_failed";
    return grant(svc, load.host, slot, token_hash, load.contentHash, config);
  }
  atomically(svc.db, () => {
    svc.db.prepare("DELETE FROM matches WHERE match_id = ? AND status = 'ALLOCATING'").run(body.match_id);
    if (ack === "failed") {
      svc.db.prepare("UPDATE slots SET suspect = 1 WHERE host = ? AND token_hash = ?").run(load.host.name, token_hash);
    }
  });
  if (ack === "refused") return bad(["the match process refused the config"]);
  svc.log("process_suspect", { host: load.host.name, slot });
  // A relay that takes neither is down: this call spends no further slot of that host.
  if (!await killSlot(svc, load.host.name, slot, token_hash)) unreachable.add(load.host.name);
  return "ack_failed";
}

export async function allocate(svc: Service, body: any): Promise<Reply> {
  const shape = schemaErrors(body, ALLOCATE);
  const { config, errors } = shape.length > 0 ? { config: null, errors: shape } : matchConfig(svc, body);
  if (errors.length > 0) {
    svc.metrics.allocations.rejected++;
    return bad(errors);
  }
  const requestHash = createHash("sha256").update(JSON.stringify([body.region, config, body.blocks ?? {}])).digest("hex");
  const row = matchRow(svc, body.match_id);
  if (row && row.status !== "FAILED") return again(svc, row, requestHash);
  if (row) svc.db.prepare("DELETE FROM matches WHERE match_id = ?").run(body.match_id);
  const started = svc.now();
  let result: Attempt = "no_capacity";
  let failures = 0;
  const unreachable = new Set<string>(); // with the two tries, one call spends at most 2 slots, 1 per unreachable host
  while (failures < 2) { // 04 s9.4: the second failed ACK fails the allocation
    result = await attempt(svc, body, config, requestHash, unreachable);
    if (result !== "ack_failed") break;
    failures++;
    if (matchRow(svc, body.match_id)) break; // a concurrent retry or a crash took the id
  }
  if (typeof result === "string") {
    svc.metrics.allocations[failures > 0 ? "ack_failed" : "no_capacity"]++;
    return noCapacity;
  }
  svc.metrics.allocations[result.status === 200 ? "ok" : "rejected"]++;
  svc.metrics.latencySumMs += svc.now() - started;
  svc.metrics.latencyCount++;
  return result;
}
