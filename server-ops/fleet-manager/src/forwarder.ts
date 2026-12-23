// Outbox to Nakama (04 s9.3, s9.4): 5 attempts with exponential backoff, then the dead-letter table, retried every
// minute for 7 days and then kept, not retried. Delivery is at least once; Nakama dedupes on the match id.
import { atomically, type Service } from "./service.ts";

export const ATTEMPTS = 5;
export const BACKOFF_MS = 1000; // 1, 2, 4, 8 s between the 5 attempts
export const DEAD_RETRY_MS = 60_000;
export const DEAD_GIVE_UP_MS = 7 * 24 * 3600 * 1000;
const BATCH = 20;

export type Rpc = "match_result" | "match_aborted" | "report_submit";

interface Row {
  key: string;
  rpc: Rpc;
  payload: string;
  attempts: number;
  created_ms: number;
}

/** Queues one RPC; a second queue with the same key changes nothing. */
export function enqueue(svc: Service, key: string, rpc: Rpc, payload: unknown): void {
  svc.db.prepare("INSERT OR IGNORE INTO outbox (key, rpc, payload, next_ms, created_ms) VALUES (?, ?, ?, ?, ?)")
    .run(key, rpc, JSON.stringify(payload), svc.now(), svc.now());
}

export function cancel(svc: Service, key: string): void {
  svc.db.prepare("DELETE FROM outbox WHERE key = ?").run(key);
  svc.db.prepare("DELETE FROM dead_letter WHERE key = ?").run(key);
}

function due(svc: Service, sql: string): Row[] {
  return svc.db.prepare(sql).all(svc.now(), BATCH) as unknown as Row[];
}

// A row withdrawn (cancel) while its call was in flight must not come back.
const queued = (svc: Service, table: "outbox" | "dead_letter", key: string): boolean =>
  svc.db.prepare(`SELECT 1 FROM ${table} WHERE key = ?`).get(key) !== undefined;

function failed(svc: Service, row: Row): void {
  if (!queued(svc, "outbox", row.key)) return;
  const attempts = row.attempts + 1;
  if (attempts < ATTEMPTS) {
    svc.db.prepare("UPDATE outbox SET attempts = ?, next_ms = ? WHERE key = ?")
      .run(attempts, svc.now() + BACKOFF_MS * 2 ** (attempts - 1), row.key);
    return;
  }
  atomically(svc.db, () => {
    svc.db.prepare("INSERT OR REPLACE INTO dead_letter (key, rpc, payload, attempts, next_ms, created_ms) "
      + "VALUES (?, ?, ?, ?, ?, ?)")
      .run(row.key, row.rpc, row.payload, attempts, svc.now() + DEAD_RETRY_MS, row.created_ms);
    svc.db.prepare("DELETE FROM outbox WHERE key = ?").run(row.key);
  });
  svc.log("dead_letter", { key: row.key, rpc: row.rpc });
}

async function pumpOnce(svc: Service): Promise<void> {
  for (const row of due(svc, "SELECT * FROM outbox WHERE next_ms <= ? ORDER BY next_ms LIMIT ?")) {
    if (!queued(svc, "outbox", row.key)) continue;
    if (await svc.nakama.rpc(row.rpc, row.payload)) svc.db.prepare("DELETE FROM outbox WHERE key = ?").run(row.key);
    else failed(svc, row);
  }
  const dead = "SELECT * FROM dead_letter WHERE gave_up = 0 AND next_ms <= ? ORDER BY next_ms LIMIT ?";
  for (const row of due(svc, dead)) {
    if (!queued(svc, "dead_letter", row.key)) continue;
    if (await svc.nakama.rpc(row.rpc, row.payload)) {
      svc.db.prepare("DELETE FROM dead_letter WHERE key = ?").run(row.key);
      continue;
    }
    const gaveUp = svc.now() - row.created_ms >= DEAD_GIVE_UP_MS ? 1 : 0;
    svc.db.prepare("UPDATE dead_letter SET attempts = attempts + 1, next_ms = ?, gave_up = ? WHERE key = ?")
      .run(svc.now() + DEAD_RETRY_MS, gaveUp, row.key);
  }
}

const running = new WeakSet<Service>();

/** Sends everything due; a call while one is running does nothing. */
export async function pump(svc: Service): Promise<void> {
  if (running.has(svc)) return;
  running.add(svc);
  try {
    await pumpOnce(svc);
  } finally {
    running.delete(svc);
  }
}
