// The match endpoints after allocation (04 s9.3, s9.4): heartbeat, result, abort, report, the liveness sweep, the retention
// prune and the kill of processes orphaned by a restart. A change of state and its outbox row commit together.
import { createHash } from "node:crypto";
import { cancel, enqueue } from "./forwarder.ts";
import { ABORT, HEARTBEAT, NO_WINNER, REPORT, RESULT, resultHash } from "./requests.ts";
import { schemaErrors, type Schema } from "./schema.ts";
import { HEARTBEAT_LOST_MS, HOST_LOST_MS, atomically, type MatchRow, type Reply, type Service } from "./service.ts";

const REASON_ADMIN = 4; // Protocol.MatchEndReason
const REPORTS_PER_MATCH = 100;
const DAY_MS = 24 * 3600 * 1000;
const FINISHED = "('ENDED','ABORTED','CRASHED','FAILED','ORPHANED')";

const bad = (errors: string[]): Reply => ({ status: 400, body: { errors: errors.slice(0, 8) } });
const conflict = (why: string): Reply => ({ status: 409, body: { errors: [why] } });
const invalid = (body: unknown, shape: Schema): Reply | null => {
  const errors = schemaErrors(body, shape);
  return errors.length > 0 ? bad(errors) : null;
};

function setStatus(svc: Service, m: MatchRow, status: MatchRow["status"], abortedBy: string | null = null): void {
  svc.db.prepare("UPDATE matches SET status = ?, aborted_by = ?, finished_ms = ? WHERE match_id = ?")
    .run(status, abortedBy, svc.now(), m.match_id);
}

/** The process or its host is gone: no rating change, players are told (04 s9.4). */
export function crash(svc: Service, m: MatchRow, why: string): void {
  atomically(svc.db, () => {
    setStatus(svc, m, "CRASHED");
    enqueue(svc, `aborted:${m.match_id}`, "match_aborted", { match_id: m.match_id, reason: "server_lost" });
  });
  svc.log("match_crashed", { match_id: m.match_id, host: m.host, why });
}

export function sweep(svc: Service): void {
  const rows = svc.db.prepare("SELECT m.*, h.last_seen_ms AS seen FROM matches m LEFT JOIN hosts h ON h.name = m.host "
    + "WHERE m.status = 'ALLOCATED'").all() as unknown as (MatchRow & { seen: number })[];
  for (const m of rows) {
    if (svc.now() - m.last_beat_ms >= HEARTBEAT_LOST_MS) crash(svc, m, "heartbeat_lost");
    // A restarted service gives every host the full window again.
    else if (svc.now() - Math.max(m.seen ?? 0, svc.startedMs) >= HOST_LOST_MS) crash(svc, m, "host_lost");
  }
  prune(svc);
}

// Finished matches hold user ids and names: they go after the retention, with their results and report keys.
function prune(svc: Service): void {
  const cutoff = svc.now() - svc.cfg.retentionDays * DAY_MS;
  const old = `SELECT match_id FROM matches WHERE status IN ${FINISHED} AND finished_ms < ?`;
  atomically(svc.db, () => {
    svc.db.prepare(`DELETE FROM results WHERE match_id IN (${old})`).run(cutoff);
    svc.db.prepare(`DELETE FROM report_keys WHERE match_id IN (${old})`).run(cutoff);
    svc.db.prepare(`DELETE FROM matches WHERE status IN ${FINISHED} AND finished_ms < ?`).run(cutoff);
  });
}

const reaping = new WeakSet<Service>();

/** Kills the processes of allocations whose ACK a restart lost; retried until the agent takes it. */
export async function reap(svc: Service): Promise<void> {
  if (reaping.has(svc)) return;
  reaping.add(svc);
  try {
    const rows = svc.db.prepare("SELECT * FROM matches WHERE status = 'ORPHANED'").all() as unknown as MatchRow[];
    for (const m of rows) {
      const host = svc.cfg.hosts.get(m.host);
      if (host && !await svc.relay.kill(host, m.slot, m.token_hash)) continue;
      svc.db.prepare("UPDATE matches SET status = 'FAILED' WHERE match_id = ? AND status = 'ORPHANED'").run(m.match_id);
    }
  } finally {
    reaping.delete(svc);
  }
}

export function heartbeat(svc: Service, m: MatchRow, body: any): Reply {
  const no = invalid(body, HEARTBEAT);
  if (no) return no;
  // ALLOCATING: the process can beat before this service has read its ACK.
  if (m.status === "ENDED" || m.status === "ALLOCATING") return { status: 204 };
  if (m.status !== "ALLOCATED") return conflict("match is over");
  svc.db.prepare("UPDATE matches SET phase = ?, last_beat_ms = ? WHERE match_id = ?")
    .run(body.phase, svc.now(), m.match_id);
  const host = svc.db.prepare("SELECT draining FROM hosts WHERE name = ?").get(m.host) as any;
  return host?.draining === 1 ? { status: 200, body: { drain_requested: true } } : { status: 204 };
}

// What a process may claim is bounded by what was allocated to it: its mode, teams and the user of each slot.
function resultErrors(m: MatchRow, config: any, body: any): string[] {
  const errors: string[] = [];
  if (body.mode !== config.mode) errors.push("body.mode: not the allocated mode");
  if (body.structure_value.length !== config.team_count) errors.push("body.structure_value: one per team");
  if (body.winner_team !== NO_WINNER && body.winner_team >= config.team_count) errors.push("body.winner_team");
  const users = new Map<number, string>(config.players.filter((p: any) => (p.role ?? "player") === "player")
    .map((p: any) => [p.slot, p.user_id.toLowerCase()]));
  let last = -1;
  for (const p of body.players) {
    if (p.slot <= last || !config.slots.includes(p.slot)) errors.push("body.players: allocated slots in slot order");
    last = p.slot;
    if (p.user_id !== "" && p.user_id.toLowerCase() !== users.get(p.slot)) {
      errors.push("body.players.user_id: not the user of this slot");
    }
  }
  const replay = new RegExp(`^(|replays/\\d{4}/\\d{2}/\\d{2}/${m.match_id}\\.pwr)$`, "i");
  if (!replay.test(body.replay_object)) errors.push("body.replay_object: not this match's replay");
  if (errors.length === 0
    && resultHash(m.match_id, body.tick, body.winner_team, body.players) !== body.result_hash) {
    errors.push("body.result_hash: does not match");
  }
  return errors;
}

/** Idempotent on the match id: the first valid result wins, later ones are accepted and dropped. */
export function result(svc: Service, m: MatchRow, body: any): Reply {
  return atomically(svc.db, () => storeResult(svc, m, body));
}

function storeResult(svc: Service, m: MatchRow, body: any): Reply {
  const accepted: Reply = { status: 200, body: { accepted: true } };
  const no = invalid(body, RESULT);
  if (no) return no;
  if (svc.db.prepare("SELECT 1 FROM results WHERE match_id = ?").get(m.match_id)) return accepted;
  if (m.status === "FAILED" || m.status === "ORPHANED" || m.aborted_by === "admin") return conflict("match was voided");
  const config = JSON.parse(m.config);
  const errors = resultErrors(m, config, body);
  if (errors.length > 0) {
    svc.log("result_rejected", { match_id: m.match_id, errors: errors.slice(0, 8) });
    return bad(errors);
  }
  svc.db.prepare("INSERT INTO results (match_id, body, received_ms) VALUES (?, ?, ?)")
    .run(m.match_id, JSON.stringify(body), svc.now());
  // A spooled result can arrive after the sweep gave the match up: the result is the truth.
  if (m.status === "CRASHED") cancel(svc, `aborted:${m.match_id}`);
  setStatus(svc, m, "ENDED", m.aborted_by);
  enqueue(svc, `result:${m.match_id}`, "match_result",
    { match_id: m.match_id, map_id: config.map_id, ended_at: Math.floor(svc.now() / 1000), ...body });
  return accepted;
}

export async function abort(svc: Service, m: MatchRow, body: any, by: "process" | "admin"): Promise<Reply> {
  const no = invalid(body, ABORT);
  if (no) return no;
  if (m.status !== "ALLOCATED" && m.status !== "ALLOCATING") return { status: 204 };
  const reason = by === "admin" ? REASON_ADMIN : body.reason;
  atomically(svc.db, () => {
    setStatus(svc, m, "ABORTED", by);
    enqueue(svc, `aborted:${m.match_id}`, "match_aborted", { match_id: m.match_id, reason });
  });
  svc.log("match_aborted", { match_id: m.match_id, by, reason });
  const host = svc.cfg.hosts.get(m.host);
  if (by === "admin" && host) await svc.relay.kill(host, m.slot, m.token_hash);
  return { status: 204 };
}

export function report(svc: Service, m: MatchRow, body: any): Reply {
  const no = invalid(body, REPORT);
  if (no) return no;
  const users = new Set(JSON.parse(m.config).players.map((p: any) => p.user_id.toLowerCase()));
  // The server's own protocol_abuse report (04 s11.3) has no reporter.
  const reporterOk = body.reporter_user_id === ""
    ? body.category === "protocol_abuse" : users.has(body.reporter_user_id.toLowerCase());
  if (!reporterOk || !users.has(body.reported_user_id.toLowerCase())) return bad(["body: not players of this match"]);
  // Stable across re-posts: Nakama's report_submit dedupes on it.
  const reportId = createHash("sha256").update(JSON.stringify([m.match_id, body.reporter_user_id.toLowerCase(),
    body.reported_user_id.toLowerCase(), body.category, body.tick])).digest("hex").slice(0, 32);
  return atomically(svc.db, (): Reply => {
    if (svc.db.prepare("SELECT 1 FROM report_keys WHERE report_id = ?").get(reportId)) return { status: 204 };
    const sent = svc.db.prepare("SELECT COUNT(*) AS n FROM report_keys WHERE match_id = ?").get(m.match_id) as any;
    if (sent.n >= REPORTS_PER_MATCH) return { status: 429, body: { errors: ["too many reports"] } };
    svc.db.prepare("INSERT INTO report_keys (report_id, match_id) VALUES (?, ?)").run(reportId, m.match_id);
    enqueue(svc, `report:${reportId}`, "report_submit",
      { report_id: reportId, match_id: m.match_id, ...body, chat_msg_ids: body.chat_msg_ids.map(String) });
    return { status: 204 };
  });
}
