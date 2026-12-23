// Test and operator probe for join_token.ts; keys come from the environment only (NET-27).
//   sign <claims json file>                      -> token hex, signed with PW_JOIN_KEY_CURRENT
//   verify <token hex> <match uuid> <unix now>   -> "<RESULT> <display name>"
import { readFileSync } from "node:fs";
import { loadJoinKeys, newLedger, signJoinToken, uuidBytes, verifyJoinToken } from "./join_token.ts";

const [cmd, ...args] = process.argv.slice(2);
const keys = loadJoinKeys(process.env);
if (cmd === "sign") {
  const c = JSON.parse(readFileSync(args[0], "utf8"));
  console.log(signJoinToken({
    role: c.role, slot: c.slot, team: c.team, inputClass: c.input_class, flags: c.flags,
    contentHash16: Buffer.from(c.content_hash16, "hex"), issuedAt: c.issued_at, expiresAt: c.expires_at,
    matchId: uuidBytes(c.match_id), userId: uuidBytes(c.user_id), nonce: Buffer.from(c.nonce, "hex"),
    displayName: c.display_name,
  }, keys.current).toString("hex"));
} else if (cmd === "verify") {
  const r = verifyJoinToken(Buffer.from(args[0], "hex"),
    { keys, matchId: uuidBytes(args[1]), nowS: Number(args[2]), ledger: newLedger() });
  console.log(`${r.result} ${r.claims?.displayName ?? ""}`);
} else {
  console.error("usage: sign <claims.json> | verify <hex> <match uuid> <now>");
  process.exitCode = 2;
}
