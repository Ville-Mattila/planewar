// Request body shapes of 04 s9.3 and the result hash of 04 s8 (NET-28). The twin of the hash is
// godot/src/server/match/match_end_msg.gd; both are held to godot/test/net/server/fixtures/fleet_payloads.json.
import { createHash } from "node:crypto";
import type { Schema } from "./schema.ts";

export const UUID = "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$";
export const SHA256_HEX = "^[0-9a-f]{64}$";
export const NO_WINNER = 255;
const U16 = 0xffff;
const U32 = 0xffffffff;

const int = (maximum: number, minimum = 0): Schema => ({ type: "integer", minimum, maximum });
const obj = (properties: Schema, optional: string[] = []): Schema => ({
  type: "object",
  additionalProperties: false,
  required: Object.keys(properties).filter((k) => !optional.includes(k)),
  properties,
});
const list = (items: Schema, maxItems: number, minItems = 0): Schema => ({ type: "array", items, minItems, maxItems });
const str = (maxLength: number): Schema => ({ type: "string", maxLength });

export const REGISTER = obj({
  version: str(64),
  content_hash: { type: "string", pattern: SHA256_HEX },
  pool: list(obj({
    slot: int(6),
    process_token_hash: { type: "string", pattern: SHA256_HEX },
    state: int(8), // Protocol.SessionPhase
  }), 7),
});

export const ALLOCATE = obj({
  match_id: { type: "string", pattern: UUID },
  region: str(32),
  config: { type: "object" }, // match_config.schema.json, checked after match_id and players are merged in
  players: list({ type: "object" }, 12, 1),
  party_ids: { type: "array", maxItems: 8 },
  blocks: { type: "object" },
}, ["party_ids", "blocks"]);

export const HEARTBEAT = obj({
  tick: int(U32),
  phase: int(8),
  connected: list(int(7), 8),
  p95_tick_ms: { type: "number", minimum: 0 },
  bytes_out_per_s: { type: "number", minimum: 0 },
  entities: int(U32),
});

const PLAYER_RESULT = obj({
  user_id: { type: "string", pattern: `^$|${UUID}` }, // "" for a bot
  slot: int(7),
  team: int(7),
  kind: int(7),
  score_pilot: int(U32),
  score_commander: int(U32),
  kills: int(U16),
  deaths: int(U16),
  structures_built: int(U16),
  structures_destroyed: int(U16),
  manual_landings: int(U16),
  sorties: int(U16),
  ore_mined: int(U32),
  ore_spent: int(U32),
  ice_delivered: int(U32),
  pilot_time_s: list(int(U16), 5, 5),
  medals: list(int(255), 64),
  adjutant_used: { type: "boolean" },
  connected_ticks: int(U32),
  abandoned: { type: "boolean" },
});

export const RESULT = obj({
  tick: int(U32),
  reason: int(4), // Protocol.MatchEndReason
  winner_team: int(NO_WINNER, -1),
  result_hash: { type: "string", pattern: SHA256_HEX },
  mode: str(16),
  vs_bot: { type: "boolean" },
  rating_weight: { type: "number", minimum: 0, maximum: 1 },
  structure_value: list(int(U32), 8),
  players: list(PLAYER_RESULT, 8),
  replay_object: str(128),
});

export const ABORT = obj({ reason: int(4) });

// msg_id is a u64 (match hash << 32 | counter): a decimal string, or a number only while it is exact.
export const REPORT = obj({
  reporter_user_id: { type: "string", pattern: `^$|${UUID}` },
  reported_user_id: { type: "string", pattern: UUID },
  chat_msg_ids: list({
    type: ["string", "integer"], pattern: "^[0-9]{1,20}$", minimum: 0, maximum: Number.MAX_SAFE_INTEGER,
  }, 50),
  category: { type: "string", pattern: "^[a-z_]{1,32}$" },
  tick: int(U32),
});

export const DRAIN = obj({ grace_s: int(86400) }, ["grace_s"]);

export interface HashedPlayer {
  slot: number;
  score_pilot: number;
  score_commander: number;
}

/** SHA-256(match_id str8, tick u32, winner u8 (255 none), per player in slot order slot u8, scores u32), LE. */
export function resultHash(matchId: string, tick: number, winner: number, players: HashedPlayer[]): string {
  const id = Buffer.from(matchId, "utf8").subarray(0, 255);
  const b = Buffer.alloc(1 + id.length + 5 + 9 * players.length);
  let at = b.writeUInt8(id.length, 0);
  at += id.copy(b, at);
  at = b.writeUInt32LE(tick, at);
  at = b.writeUInt8(winner < 0 ? NO_WINNER : winner, at);
  for (const p of players) {
    at = b.writeUInt8(p.slot, at);
    at = b.writeUInt32LE(p.score_pilot, at);
    at = b.writeUInt32LE(p.score_commander, at);
  }
  return createHash("sha256").update(b).digest("hex");
}
