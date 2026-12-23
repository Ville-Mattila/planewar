// The match endpoints after allocation (04 s9.3, s9.4): heartbeat, result, abort, report, and the liveness sweep.
import { cancel, enqueue } from "./forwarder.ts";
import { ABORT, HEARTBEAT, NO_WINNER, REPORT, RESULT, resultHash } from "./requests.ts";
import { schemaErrors, type Schema } from "./schema.ts";
import { HEARTBEAT_LOST_MS, HOST_LOST_MS, type MatchRow, type Reply, type Service } from "./service.ts";

const REASON_ADMIN = 4; // Protocol.MatchEndReason
const REPORTS_PER_MATCH = 100;

const bad = (errors: string[]): Reply => ({ status: 400, body: { errors: errors.slice(0, 8) } });
const conflict = (why: string): Reply => ({ status: 409, body: { errors: [why] } });
const invalid = (body: unknown, shape: Schema): Reply | null => {
  const errors = schemaErrors(body, shape);
  return errors.length > 0 ? bad(errors) : null;
};

function setStatus(svc: Service, m: MatchRow, status: MatchRow["status"], abortedBy: string | null = null): void {
  svc.db.prepare("UPDATE matches SET status = ?, aborted_by = ? WHERE match_id = ?").run(status, abortedBy, m.match_id);
}

/** The process or its host is gone: no rating change, players are told (04 s9.4). */
export function crash(svc: Service, m: MatchRow, why: string): void {
  setStatus(svc, m, "CRASHED");
  enqueue(svc, `aborted:${m.match_id}`, "match_aborted", { match_id: m.match_id, reason: "server_lost" });
  svc.log("match_crashed", { match_id: m.match_id, host: m.host, why });
}

export function sweep(svc: Service): void {
  const rows = svc.db.prepare("SELECT m.*, h.last_seen_ms AS seen FROM matches m LEFT JOIN hosts h ON h.name = m.host "
    + "WHERE m.status = 'ALLOCATED'").all() as unknown as (MatchRow & { seen: number })[];
  for (const m of rows) {
    if (svc.now() - m.last_beat_ms >= HEARTBEAT_LOST_MS) crash(svc, m, "heartbeat_lost");
    else if (svc.now() - m.seen >= HOST_LOST_MS) crash(svc, m, "host_lost");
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
  const accepted: Reply = { status: 200, body: { accepted: true } };
  const no = invalid(body, RESULT);
  if (no) return no;
  if (svc.db.prepare("SELECT 1 FROM results WHERE match_id = ?").get(m.match_id)) return accepted;
  if (m.status === "FAILED" || m.aborted_by === "admin") return conflict("match was voided");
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
  setStatus(svc, m, "ABORTED", by);
  enqueue(svc, `aborted:${m.match_id}`, "match_aborted", { match_id: m.match_id, reason });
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
  const prefix = `report:${m.match_id}:`;
  const queued = svc.db.prepare("SELECT (SELECT COUNT(*) FROM outbox WHERE key LIKE ?) + "
    + "(SELECT COUNT(*) FROM dead_letter WHERE key LIKE ?) AS n").get(`${prefix}%`, `${prefix}%`) as any;
  if (queued.n >= REPORTS_PER_MATCH) return { status: 429, body: { errors: ["too many reports"] } };
  const key = `${prefix}${body.reporter_user_id}:${body.reported_user_id}:${body.category}:${body.tick}`;
  enqueue(svc, key, "report_submit",
    { match_id: m.match_id, ...body, chat_msg_ids: body.chat_msg_ids.map(String) });
  return { status: 204 };
}
