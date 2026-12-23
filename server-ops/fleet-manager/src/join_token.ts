// JoinToken sign / verify (docs/04 s11.1; NET-27), the TypeScript twin of godot/src/server/token/*.gd. Both are held to
// godot/test/net/server/fixtures/join_token_vectors.json. No dependencies; erasable TypeScript only (Node strips types).
import { createHmac, timingSafeEqual } from "node:crypto";

export const VERSION = 1;
export const BODY_BYTES = 80;
export const TOKEN_BYTES = 112;
export const LIFETIME_S = 90;
export const SKEW_S = 30;
export const SPECTATOR_SLOT = 255;
export const MIN_KEY_BYTES = 32;
export const ENV_CURRENT = "PW_JOIN_KEY_CURRENT";
export const ENV_PREVIOUS = "PW_JOIN_KEY_PREVIOUS";
const SEATS = 8;
const ROLES = 3; // PLAYER, SPECTATOR, ADMIN
const FIELD_BYTES = 16;

export type JoinResult =
  | "OK" | "MALFORMED" | "BAD_SIGNATURE" | "EXPIRED" | "FOREIGN_MATCH" | "CONTENT_MISMATCH" | "SLOT_TAKEN" | "REPLAYED"
  | "BAD_LIFETIME" | "NOT_YET_VALID";

export interface JoinClaims {
  role: number;
  slot: number;
  team: number;
  inputClass: number;
  flags: number;
  contentHash16: Buffer;
  issuedAt: number;
  expiresAt: number;
  matchId: Buffer;
  userId: Buffer;
  nonce: Buffer;
  displayName: string;
}

export interface JoinKeys {
  current: Buffer;
  previous: Buffer | null;
}

export interface JoinLedger {
  nonces: Set<string>;
  slots: Map<number, string>;
}

export function newLedger(): JoinLedger {
  return { nonces: new Set(), slots: new Map() };
}

function parseKey(name: string, hex: string): Buffer {
  if (hex.length % 2 !== 0 || hex.length < 2 * MIN_KEY_BYTES || !/^[0-9a-fA-F]+$/.test(hex)) {
    // Never echo the value.
    throw new Error(`${name} is not hex of at least ${MIN_KEY_BYTES} bytes`);
  }
  return Buffer.from(hex, "hex");
}

/** Keys from the environment; FleetManager signs with `current`. Throws on a missing or malformed value. */
export function loadJoinKeys(env: Record<string, string | undefined>): JoinKeys {
  const current = env[ENV_CURRENT] ?? "";
  const previous = env[ENV_PREVIOUS] ?? "";
  if (current === "") throw new Error(`${ENV_CURRENT} is not set`);
  return {
    current: parseKey(ENV_CURRENT, current),
    previous: previous === "" ? null : parseKey(ENV_PREVIOUS, previous),
  };
}

export function uuidBytes(s: string): Buffer {
  const hex = s.replaceAll("-", "");
  if (!/^[0-9a-fA-F]{32}$/.test(hex)) throw new Error("not a uuid");
  return Buffer.from(hex, "hex");
}

/** UTF-8, cut at a code point to 16 bytes, zero padded. */
function nameBytes(s: string): Buffer {
  const out = Buffer.alloc(FIELD_BYTES);
  let at = 0;
  for (const ch of s) {
    const c = Buffer.from(ch, "utf8");
    if (at + c.length > FIELD_BYTES) break;
    at += c.copy(out, at);
  }
  return out;
}

function mac(key: Buffer, body: Buffer): Buffer {
  return createHmac("sha256", key).update(body).digest();
}

function checkByte(name: string, v: number, max = 255): void {
  if (!Number.isInteger(v) || v < 0 || v > max) throw new RangeError(`${name} out of range`);
}

export function signJoinToken(c: JoinClaims, key: Buffer): Buffer {
  if (key.length < MIN_KEY_BYTES) throw new RangeError("key too short");
  checkByte("role", c.role, ROLES - 1);
  if (c.slot !== SPECTATOR_SLOT) checkByte("slot", c.slot, SEATS - 1);
  checkByte("team", c.team);
  checkByte("inputClass", c.inputClass);
  checkByte("flags", c.flags);
  if (c.contentHash16.length !== 2) throw new RangeError("contentHash16 must be 2 bytes");
  for (const f of [c.matchId, c.userId, c.nonce]) {
    if (f.length !== FIELD_BYTES) throw new RangeError("id fields must be 16 bytes");
  }
  if (c.expiresAt - c.issuedAt !== LIFETIME_S) throw new RangeError("expiresAt must be issuedAt + 90");
  const head = Buffer.alloc(16);
  head.set([VERSION, c.role, c.slot, c.team, c.inputClass, c.flags]);
  c.contentHash16.copy(head, 6);
  head.writeUInt32LE(c.issuedAt, 8); // throws outside u32
  head.writeUInt32LE(c.expiresAt, 12);
  const body = Buffer.concat([head, c.matchId, c.userId, c.nonce, nameBytes(c.displayName)]);
  return Buffer.concat([body, mac(key, body)]);
}

function decode(b: Buffer): JoinClaims | null {
  const role = b[1];
  const slot = b[2];
  if (role >= ROLES || (slot >= SEATS && slot !== SPECTATOR_SLOT)) return null;
  const name = b.subarray(64, BODY_BYTES);
  const end = name.indexOf(0);
  return {
    role,
    slot,
    team: b[3],
    inputClass: b[4],
    flags: b[5],
    contentHash16: b.subarray(6, 8),
    issuedAt: b.readUInt32LE(8),
    expiresAt: b.readUInt32LE(12),
    matchId: b.subarray(16, 32),
    userId: b.subarray(32, 48),
    nonce: b.subarray(48, 64),
    displayName: name.subarray(0, end < 0 ? FIELD_BYTES : end).toString("utf8"),
  };
}

export interface VerifyContext {
  keys: JoinKeys;
  matchId: Buffer;
  nowS: number;
  contentHash?: Buffer;
  ledger: JoinLedger;
}

/** The 04 s11.1 checks in order. Changes nothing; call commitJoin once the player is seated. */
export function verifyJoinToken(b: Buffer, ctx: VerifyContext): { result: JoinResult; claims: JoinClaims | null } {
  const no = (result: JoinResult) => ({ result, claims: null });
  if (b.length !== TOKEN_BYTES || b[0] !== VERSION) return no("MALFORMED");
  const body = b.subarray(0, BODY_BYTES);
  const tag = b.subarray(BODY_BYTES);
  const { current, previous } = ctx.keys;
  if (!timingSafeEqual(mac(current, body), tag) && !(previous && timingSafeEqual(mac(previous, body), tag))) {
    return no("BAD_SIGNATURE");
  }
  const c = decode(b);
  if (!c) return no("MALFORMED");
  if (c.expiresAt - c.issuedAt !== LIFETIME_S) return no("BAD_LIFETIME");
  if (c.issuedAt > ctx.nowS + SKEW_S) return no("NOT_YET_VALID");
  if (ctx.nowS > c.expiresAt + SKEW_S) return no("EXPIRED");
  if (!c.matchId.equals(ctx.matchId)) return no("FOREIGN_MATCH");
  if (ctx.contentHash && !c.contentHash16.equals(ctx.contentHash.subarray(0, 2))) return no("CONTENT_MISMATCH");
  const holder = ctx.ledger.slots.get(c.slot);
  if (c.slot !== SPECTATOR_SLOT && holder !== undefined && holder !== c.userId.toString("hex")) return no("SLOT_TAKEN");
  if (ctx.ledger.nonces.has(c.nonce.toString("hex"))) return no("REPLAYED");
  return { result: "OK", claims: c };
}

export function commitJoin(ledger: JoinLedger, c: JoinClaims): void {
  ledger.nonces.add(c.nonce.toString("hex"));
  if (c.slot !== SPECTATOR_SLOT) ledger.slots.set(c.slot, c.userId.toString("hex"));
}
