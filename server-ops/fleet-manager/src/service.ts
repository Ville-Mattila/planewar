// The service state shared by the handlers (NET-28): SQLite (node:sqlite, no ORM), config, the two outbound ports
// (agent relay, Nakama), the clock and the log. Times are unix milliseconds.
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import type { Config } from "./config.ts";
import type { HostRelay, Nakama } from "./outbound.ts";
import type { Schema } from "./schema.ts";

export const HOST_SILENT_MS = 30_000; // 04 s9.4: no allocations to a silent host
export const HOST_LOST_MS = 60_000; // its matches are CRASHED
export const HEARTBEAT_LOST_MS = 15_000; // 3 missed 5 s heartbeats
export const PHASE_PLAYING = 5; // Protocol.SessionPhase
export const LIVE = "('ALLOCATING','ALLOCATED','ORPHANED')"; // match statuses that hold a process

export interface Metrics {
  allocations: Record<"ok" | "no_capacity" | "rejected" | "ack_failed", number>;
  latencySumMs: number;
  latencyCount: number;
}

export interface Service {
  cfg: Config;
  db: DatabaseSync;
  relay: HostRelay;
  nakama: Nakama;
  now: () => number;
  log: (event: string, fields?: Record<string, unknown>) => void;
  matchSchema: Schema;
  metrics: Metrics;
  startedMs: number; // the sweep's grace after a restart
  registered: Set<string>; // hosts heard since this start: only they are allocated to
  allocating: Set<string>; // match ids waiting for an ACK in this process
}

export interface Reply {
  status: number;
  body?: unknown;
}

export interface MatchRow {
  match_id: string;
  host: string;
  slot: number;
  token_hash: string;
  status: "ALLOCATING" | "ALLOCATED" | "ORPHANED" | "ENDED" | "ABORTED" | "CRASHED" | "FAILED";
  phase: number;
  config: string;
  request_hash: string;
  aborted_by: string | null;
  last_beat_ms: number;
}

const SCHEMA_SQL = `
CREATE TABLE IF NOT EXISTS hosts (
  name TEXT PRIMARY KEY, last_seen_ms INTEGER NOT NULL, version TEXT NOT NULL, content_hash TEXT NOT NULL,
  draining INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS slots (
  host TEXT NOT NULL, slot INTEGER NOT NULL, token_hash TEXT NOT NULL, state INTEGER NOT NULL,
  suspect INTEGER NOT NULL DEFAULT 0, kill_attempts INTEGER NOT NULL DEFAULT 0,
  kill_next_ms INTEGER NOT NULL DEFAULT 0, killed INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (host, slot));
CREATE TABLE IF NOT EXISTS matches (
  match_id TEXT PRIMARY KEY, host TEXT NOT NULL, slot INTEGER NOT NULL, token_hash TEXT NOT NULL,
  status TEXT NOT NULL, phase INTEGER NOT NULL DEFAULT 1, config TEXT NOT NULL, request_hash TEXT NOT NULL,
  aborted_by TEXT, created_ms INTEGER NOT NULL, last_beat_ms INTEGER NOT NULL, finished_ms INTEGER);
-- A report's key outlives its delivery, so a re-post is not sent again and the per-match cap holds.
CREATE TABLE IF NOT EXISTS report_keys (report_id TEXT PRIMARY KEY, match_id TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS results (match_id TEXT PRIMARY KEY, body TEXT NOT NULL, received_ms INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS outbox (
  key TEXT PRIMARY KEY, rpc TEXT NOT NULL, payload TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
  next_ms INTEGER NOT NULL, created_ms INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS dead_letter (
  key TEXT PRIMARY KEY, rpc TEXT NOT NULL, payload TEXT NOT NULL, attempts INTEGER NOT NULL,
  next_ms INTEGER NOT NULL, created_ms INTEGER NOT NULL, gave_up INTEGER NOT NULL DEFAULT 0);
`;

export function openDb(path: string): DatabaseSync {
  const db = new DatabaseSync(path);
  db.exec("PRAGMA journal_mode = WAL; PRAGMA busy_timeout = 2000;");
  db.exec(SCHEMA_SQL);
  return db;
}

const inTransaction = new WeakSet<DatabaseSync>();

/** Runs `fn` (synchronous) as one `BEGIN IMMEDIATE` transaction; a nested call joins the outer one. */
export function atomically<T>(db: DatabaseSync, fn: () => T): T {
  if (inTransaction.has(db)) return fn();
  db.exec("BEGIN IMMEDIATE");
  inTransaction.add(db);
  try {
    const out = fn();
    db.exec("COMMIT");
    return out;
  } catch (e) {
    // SQLite may have rolled back already (a full disk); the first error is the one to report.
    try {
      db.exec("ROLLBACK");
    } catch {}
    throw e;
  } finally {
    inTransaction.delete(db);
  }
}

export function createService(cfg: Config, ports: Pick<Service, "relay" | "nakama"> & Partial<Service>): Service {
  const db = ports.db ?? openDb(cfg.dbPath);
  const now = ports.now ?? Date.now;
  // After a restart live matches get a fresh heartbeat window; an allocation whose ACK was lost is reap's.
  db.prepare("UPDATE matches SET last_beat_ms = ? WHERE status = 'ALLOCATED'").run(now());
  return {
    cfg,
    db,
    relay: ports.relay,
    nakama: ports.nakama,
    now,
    log: ports.log ?? ((event, fields) => console.log(JSON.stringify({ t: now(), event, ...fields }))),
    startedMs: now(),
    registered: new Set(),
    allocating: new Set(),
    matchSchema: JSON.parse(readFileSync(cfg.matchSchemaPath, "utf8")),
    metrics: { allocations: { ok: 0, no_capacity: 0, rejected: 0, ack_failed: 0 }, latencySumMs: 0, latencyCount: 0 },
  };
}

export function matchRow(svc: Service, matchId: string): MatchRow | undefined {
  return svc.db.prepare("SELECT * FROM matches WHERE match_id = ?").get(matchId) as unknown as MatchRow | undefined;
}
