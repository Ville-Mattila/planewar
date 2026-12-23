// NET-27: the shared JoinToken vectors (TEST KEYS ONLY). Run: npm test (no install; node >= 22.6).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  commitJoin, loadJoinKeys, newLedger, signJoinToken, uuidBytes, verifyJoinToken,
  TOKEN_BYTES, type JoinClaims,
} from "../src/join_token.ts";

const V = JSON.parse(readFileSync(
  new URL("../../../godot/test/net/server/fixtures/join_token_vectors.json", import.meta.url), "utf8"));
const keys = loadJoinKeys({ PW_JOIN_KEY_CURRENT: V.keys.current, PW_JOIN_KEY_PREVIOUS: V.keys.previous });
const matchId = uuidBytes(V.match_id);
const contentHash = Buffer.from(V.content_hash, "hex");

function claimsOf(c: any): JoinClaims {
  return {
    role: c.role, slot: c.slot, team: c.team, inputClass: c.input_class, flags: c.flags,
    contentHash16: Buffer.from(c.content_hash16, "hex"), issuedAt: c.issued_at, expiresAt: c.expires_at,
    matchId: uuidBytes(c.match_id), userId: uuidBytes(c.user_id), nonce: Buffer.from(c.nonce, "hex"),
    displayName: c.display_name,
  };
}

test("signing reproduces every vector byte for byte", () => {
  for (const t of V.tokens) {
    const b = signJoinToken(claimsOf(t.claims), Buffer.from(V.keys[t.key], "hex"));
    assert.equal(b.length, TOKEN_BYTES);
    assert.equal(b.toString("hex"), t.hex, t.name);
    assert.equal(b.toString("base64url"), t.b64url, t.name);
  }
});

test("verify gives the expected result for every case, in order", () => {
  const ledger = newLedger();
  for (const c of V.cases) {
    const t = V.tokens.find((x: any) => x.name === c.token);
    const r = verifyJoinToken(Buffer.from(t.hex, "hex"), { keys, matchId, contentHash, nowS: c.now, ledger });
    assert.equal(r.result, c.result, c.name);
    if (r.claims) {
      assert.equal(r.claims.displayName, t.claims.display_name_decoded, c.name);
      assert.equal(r.claims.slot, t.claims.slot, c.name);
      if (c.commit) commitJoin(ledger, r.claims);
    }
  }
});

test("tampering, wrong lengths and rotated-out keys are refused", () => {
  const raw = Buffer.from(V.tokens[0].hex, "hex");
  const ctx = { keys, matchId, contentHash, nowS: V.issued_at, ledger: newLedger() };
  for (const i of [1, 2, 20, 79, 80, 111]) {
    const b = Buffer.from(raw);
    b[i] ^= 1;
    assert.equal(verifyJoinToken(b, ctx).result, "BAD_SIGNATURE", `byte ${i}`);
  }
  assert.equal(verifyJoinToken(raw.subarray(0, 111), ctx).result, "MALFORMED");
  assert.equal(verifyJoinToken(Buffer.concat([raw, Buffer.alloc(1)]), ctx).result, "MALFORMED");
  const prev = Buffer.from(V.tokens[1].hex, "hex");
  const rotatedOut = { ...ctx, keys: { current: keys.current, previous: null } };
  assert.equal(verifyJoinToken(prev, rotatedOut).result, "BAD_SIGNATURE");
});

test("key environment: missing and malformed values throw without echoing them", () => {
  const bad = "zz".repeat(32);
  assert.throws(() => loadJoinKeys({}), /PW_JOIN_KEY_CURRENT is not set/);
  assert.throws(() => loadJoinKeys({ PW_JOIN_KEY_CURRENT: "ab".repeat(31) }), /PW_JOIN_KEY_CURRENT/);
  assert.throws(
    () => loadJoinKeys({ PW_JOIN_KEY_CURRENT: V.keys.current, PW_JOIN_KEY_PREVIOUS: bad }),
    (e: Error) => e.message.includes("PW_JOIN_KEY_PREVIOUS") && !e.message.includes(bad));
  assert.equal(loadJoinKeys({ PW_JOIN_KEY_CURRENT: V.keys.current }).previous, null);
});
