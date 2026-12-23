# server/token - MODULE.md

Contract for the matchmade `JoinToken` (NET-27; 04 s11.1, s2.2). `server/MODULE.md` is near its 300-line cap, so these
classes have their own file (as `net/enet`). The TypeScript twin is `server-ops/fleet-manager/src/join_token.ts`; both are
held to `godot/test/net/server/fixtures/join_token_vectors.json` (TEST KEYS ONLY). A change to "Public API" or
"Invariants" is a contract change: contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass;
<= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | Sign, verify and ledger the 04 s11.1 join token; read the rotating HMAC keys from the environment. Not here: `LobbyToken` (version 2, listen server lobby password), reconnect secrets (NET-20), allocation and `match_id` delivery (NET-22 / NET-28), spectator admission (`server/spectator`). |
| Lane owner tier | Sonnet |
| May depend on | `net` (`Protocol`); Godot `HMACContext`, `Crypto` |
| Must never touch | Nodes, `await`, `Thread`, the sim; a key or token value in a log or error string |
| Autoloads used | None |
| Status | implemented (NET-27); `ServerSession.tokens` / `claim_slot` are in `server/MODULE.md` |

## Public API

```gdscript
class_name JoinKeys extends RefCounted                # server/token/join_keys.gd: PW_JOIN_KEY_CURRENT / _PREVIOUS
const ENV_CURRENT: String; const ENV_PREVIOUS: String; const MIN_KEY_BYTES: int   # 32
var current: PackedByteArray; var previous: PackedByteArray; var error: String     # previous empty = no overlap key
func ok() -> bool
static func parse(current_hex: String, previous_hex: String) -> JoinKeys         # fails closed; error names the variable
static func from_env() -> JoinKeys

class_name JoinToken extends RefCounted               # server/token/join_token.gd: the 04 s11.1 wire form
const VERSION: int; const BODY_BYTES: int; const MAC_BYTES: int; const BYTES: int   # 1; 80; 32; 112
const FIELD_BYTES: int; const HASH16_BYTES: int; const LIFETIME_S: int; const SKEW_S: int   # 16; 2; 90; 30
const SPECTATOR_SLOT: int; const SEATS: int; const U32_MAX: int                      # 255; 8
enum Flag { CHAT_ALLOWED = 1, ANALYTICS_OPT_OUT = 2, PARTY_LEADER = 4, DELAYED = 8 }
var role: int; var slot: int; var team: int; var input_class: int; var flags: int
var content_hash16: PackedByteArray; var issued_at: int; var expires_at: int
var match_id: PackedByteArray; var user_id: PackedByteArray; var nonce: PackedByteArray; var display_name: String
func encode(key: PackedByteArray) -> PackedByteArray                      # signed bytes; empty on a bad field, lifetime != 90 s or short key
static func decode(b: PackedByteArray) -> JoinToken                       # fields only, NOT verified; null if malformed
static func mac(key: PackedByteArray, body: PackedByteArray) -> PackedByteArray
static func mac_matches(b: PackedByteArray, key: PackedByteArray) -> bool   # constant time; false for an empty key
static func uuid_bytes(s: String) -> PackedByteArray                      # 16 bytes; empty when not a UUID

class_name JoinTokenVerifier extends RefCounted       # server/token/join_token_verifier.gd: one match process's checks
enum Outcome { OK, MALFORMED, BAD_SIGNATURE, EXPIRED, FOREIGN_MATCH, CONTENT_MISMATCH, SLOT_TAKEN, REPLAYED, BAD_LIFETIME, NOT_YET_VALID, SEATED_USER }
var keys: JoinKeys; var match_id: PackedByteArray; var content_hash: PackedByteArray   # empty hash = unchecked
var unix_time: Callable; var claims: JoinToken        # claims: the latest OK check, else null
func _init(p_keys: JoinKeys, p_match_id: PackedByteArray, p_content_hash: PackedByteArray = PackedByteArray()) -> void
func now_s() -> int
func check(bytes: PackedByteArray, at_s: int) -> Outcome   # no ledger change
func commit(t: JoinToken) -> void                     # nonce PENDING (a burnt one stays burnt), binds the slot to the user
func confirm(slot: int) -> void                       # LOADED / QUIT: burns every pending nonce of the player slot (A-194)
func burn(nonce: PackedByteArray) -> void             # one pending nonce (a spectator has no slot); unknown: no change
func reserve(user_id: PackedByteArray) -> void            # a MatchConfig player: their spectator token is SEATED_USER
func forfeit(slot: int) -> void                           # LEAVE(QUIT): that user may spectate (NET-26, A-206)
static func refuse_reason(r: Outcome) -> int           # Protocol.RefuseReason
```

## Invariants

1. J1: the wire form is 112 bytes, little-endian: 6 u8, 2 bytes of CONTENT_HASH, two u32 unix seconds, four 16-byte fields,
   then HMAC-SHA256 over the first 80 bytes. `display_name` is UTF-8 cut at a code point and zero padded.
2. J2: the order is length and version, MAC (CURRENT then PREVIOUS, constant time), lifetime (`expires_at - issued_at`
   is exactly 90, which both signers enforce too), `issued_at > now + 30`, expiry (`now > expires_at + 30`), match id, content_hash16, slot held by another `user_id`, nonce. No field is trusted before the MAC.
3. J3: EXPIRED -> TOKEN_EXPIRED, SLOT_TAKEN -> MATCH_FULL, CONTENT_MISMATCH -> CONTENT_HASH, every other failure ->
   TOKEN_INVALID.
4. J4 (R0 A-194): a nonce is unseen, pending or burnt, and a seat's credential is retired when its successor is
   confirmed. `commit` (at seating) makes it pending: `check` still returns OK, so a HELLO with it takes over the seat it
   holds (a WELCOME lost with its link locks nobody out). The first LOADED (`confirm` / `burn`) or LEAVE(QUIT) burns it,
   whichever credential that link came in by; a burnt nonce is REPLAYED. Expiry is checked on every HELLO; nothing
   extends it (`test_server_session_token.gd`, `test_first_join.gd`).
5. J5: no usable CURRENT key means nothing verifies, and `ServerMain` does not start (`server/MODULE.md` S10).
6. J6: a refused token is logged by its `Outcome` name only, never token or key bytes.

## Test entry points

`godot/test/net/server/test_join_token.gd`, `test_server_session_token.gd`, `test_join_token_cross.gd` (needs node >= 22.6);
The TypeScript twin has its own tests (npm test in the fleet-manager folder under server-ops).
