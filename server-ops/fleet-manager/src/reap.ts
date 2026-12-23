// One rule for every process that is neither free nor running a match (NET-28): its slot is marked suspect and its kill
// is retried, with back-off, until the agent confirms it or a register no longer lists that process. The sources: a failed
// ACK, an operator's abort, an allocation whose ACK was lost (restart, or a failed follow-up write), and a process still
// there long after its result was stored (ENDED). CRASHED and a process's own abort only say that contact was lost or
// that a result is still to come: those processes are the agent's to judge, never killed from here.
import type { Service } from "./service.ts";

export const KILL_BACKOFF_MS = 1000; // doubles per try
export const KILL_BACKOFF_MAX_MS = 60_000;

interface Suspect {
  host: string;
  slot: number;
  token_hash: string;
  kill_attempts: number;
}

/** One kill attempt for a suspect slot; false when it was not delivered. */
export async function killSlot(svc: Service, hostName: string, slot: number, tokenHash: string): Promise<boolean> {
  const host = svc.cfg.hosts.get(hostName);
  const row = svc.db.prepare("SELECT kill_attempts FROM slots WHERE host = ? AND token_hash = ?")
    .get(hostName, tokenHash) as any;
  const delay = Math.min(KILL_BACKOFF_MS * 2 ** (row?.kill_attempts ?? 0), KILL_BACKOFF_MAX_MS);
  // Booked before the await, so a concurrent reap leaves this slot alone.
  svc.db.prepare("UPDATE slots SET kill_attempts = kill_attempts + 1, kill_next_ms = ? WHERE host = ? AND token_hash = ?")
    .run(svc.now() + delay, hostName, tokenHash);
  if (!host || !await svc.relay.kill(host, slot, tokenHash)) return false;
  svc.db.prepare("UPDATE slots SET killed = 1 WHERE host = ? AND token_hash = ?").run(hostName, tokenHash);
  return true;
}

// Derived from the state on every pass, so a write that failed earlier cannot lose a kill.
function mark(svc: Service): void {
  // ALLOCATING with no request waiting for its ACK: nobody will ever finish it.
  const allocating = svc.db.prepare("SELECT match_id FROM matches WHERE status = 'ALLOCATING'").all() as any[];
  for (const m of allocating) {
    if (svc.allocating.has(m.match_id)) continue;
    svc.db.prepare("UPDATE matches SET status = 'ORPHANED', finished_ms = ? WHERE match_id = ?").run(svc.now(), m.match_id);
  }
  svc.db.prepare("UPDATE slots SET suspect = 1 WHERE suspect = 0 AND token_hash IN (SELECT token_hash FROM matches "
    + "WHERE status = 'ORPHANED' OR (status = 'ABORTED' AND aborted_by = 'admin') "
    + "OR (status = 'ENDED' AND finished_ms <= ?))").run(svc.now() - svc.cfg.endedKillAfterS * 1000);
}

// An orphan is over once its process is confirmed dead or was never registered.
function settle(svc: Service): void {
  svc.db.prepare("UPDATE matches SET status = 'FAILED' WHERE status = 'ORPHANED' AND NOT EXISTS "
    + "(SELECT 1 FROM slots s WHERE s.host = matches.host AND s.token_hash = matches.token_hash AND s.killed = 0)").run();
}

const reaping = new WeakSet<Service>();

/** Sends every kill that is due; a call while one is running does nothing. */
export async function reap(svc: Service): Promise<void> {
  if (reaping.has(svc)) return;
  reaping.add(svc);
  try {
    mark(svc);
    const due = svc.db.prepare("SELECT * FROM slots WHERE suspect = 1 AND killed = 0 AND kill_next_ms <= ?")
      .all(svc.now()) as unknown as Suspect[];
    await Promise.all(due.map((s) => killSlot(svc, s.host, s.slot, s.token_hash)));
    settle(svc);
  } finally {
    reaping.delete(svc);
  }
}
