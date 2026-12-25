# server-ops RUNBOOK

Operating notes for every moving part of the server stack (04 s12). NET-44 adds deploy, restore and incident procedures.

## FleetManager (`fleet-manager/`, NET-28)

One Node service on the control host, beside Nakama (04 s9). It tracks game hosts and their process pools, allocates
matches, signs JoinTokens, takes heartbeats and results and forwards them to Nakama.

- Run: `cd server-ops/fleet-manager && npm start`. Test: `npm test`. Node >= 22.13; no `npm install` (built-in HTTP and
  SQLite only; `--no-warnings` hides the warning for the experimental SQLite module). `engines` pins Node to 22: check
  `node:sqlite` before moving to another major.
- Listens on `FM_BIND:FM_PORT`, default `127.0.0.1:8080`, plain HTTP. Caddy terminates TLS in front of it (NET-31).
- A container needs `tools/schemas/match_config.schema.json` from the same commit (or `FM_MATCH_SCHEMA`).

### Environment

Secrets come from the deploy secret store through the environment only. Never commit them. A missing or malformed value
exits 2 and names the variable, never the value.

| Variable | Secret | Content |
|---|---|---|
| `FM_DB_PATH` | no | SQLite file on a persistent volume |
| `FM_HOSTS` | no | JSON array: `[{"name":"gh1","region":"eu-central","domain":"gh1.eu.<domain>","ip":"<public ip>","relay_url":"http://<private ip>:32900","max_active":6}]`; `max_active` 4 on shared vCPU |
| `FM_AGENT_SECRET_<NAME>` | yes, >= 32 chars | one per host (`gh1` -> `FM_AGENT_SECRET_GH1`); the agent registers with it and FleetManager calls the agent's relay with it |
| `FM_NAKAMA_SECRET` | yes, >= 32 chars | Nakama's bearer on `/v1/allocate` and `/v1/fleet` |
| `FM_ADMIN_TOKEN` | yes, >= 32 chars | operators |
| `FM_NAKAMA_URL` | no | e.g. `http://nakama:7350` (private network) |
| `FM_NAKAMA_HTTP_KEY` | yes | Nakama `runtime.http_key`, for server-to-server RPC |
| `PW_JOIN_KEY_CURRENT`, `PW_JOIN_KEY_PREVIOUS` | yes | the region's JoinToken HMAC keys, hex, >= 32 bytes (04 s11.1); the match processes get the same |
| `FM_BIND`, `FM_PORT` | no | listener |
| `FM_CRASH_DIR` | no | where client crash reports are kept; default `crash/` beside `FM_DB_PATH` |
| `FM_ENDED_KILL_AFTER_S` | no | default 900: a process still listed this long after its result is killed. Must be longer than the result spool window of the match processes (600 s, 04 s9.4); 600 or less is refused |
| `FM_RETENTION_DAYS` | no | default 14: finished matches, results and report keys are pruned after it |

One FleetManager signs for one region's keys (v1: `eu-central`).

### Exposure

- Caddy publishes `fleet.<domain>` -> 8080. It must require the deploy script's client certificate on `/v1/hosts/*`
  (04 s9.3) and set `X-Forwarded-For` (its default): `/metrics` answers only a loopback caller without that header.
- The FleetAgent relay (`relay_url`, NET-29) listens on the private network only; it is plain HTTP with the host secret.

### Operations

| Task | Command |
|---|---|
| Is it up | `GET /v1/health` -> `{ok, warm_total, playing_total}` |
| Pool state | `GET /v1/fleet` (admin token) |
| Drain before a deploy | `POST /v1/hosts/<host>/drain` `{"grace_s":2400}`; wait for `playing` 0; then `/undrain` |
| Void a match | `POST /v1/matches/<id>/abort` `{"reason":4}` (admin token): no result is accepted, the process is killed (retried) |
| Key rotation (24 h, 04 s11.1) | set CURRENT to the new key and PREVIOUS to the old one on every game host first, then on FleetManager; restart |
| Dead letters | `sqlite3 $FM_DB_PATH "SELECT key, rpc, attempts, gave_up FROM dead_letter"`; a `gave_up` row is kept but not retried: set `gave_up = 0, created_ms = <now ms>` to retry |

Forwarding: 5 attempts (1, 2, 4, 8 s), then dead letter, one try a minute for 7 days. Delivery is at least once; Nakama
must dedupe `match_result` and `match_aborted` on `match_id` and `report_submit` on `report_id`; a `match_result` after a
`match_aborted` wins (a spooled result). A match is `CRASHED` after 15 s without a heartbeat, a host that stops registering is not
allocated after 30 s and loses its matches after 60 s. A restart keeps state, gives live matches and hosts a new window
before the sweep acts, allocates to a host only after it registers again, and kills the
process of an allocation whose ACK was lost. Every state change commits with its outbox row or not at all.

A slot whose process is neither free nor running is not allocated to, and its kill is retried through the relay (1 s
doubling to 60 s) until the agent answers 2xx or a register no longer lists the process: a failed ACK, an operator's
abort, a lost ACK, and a process still listed `FM_ENDED_KILL_AFTER_S` after its result was stored. A `CRASHED` match or
a process's own abort is never followed by a kill from here: contact was lost or the result is still to come, the match
may well be running, and its result is accepted when it arrives. A hung process of a lost match is the agent's to end. One failed allocation spends at most 2
slots, and only 1 on a host whose relay does not take the kill.

Metrics (loopback): `fm_warm`, `fm_playing`, `fm_allocations_total{result}`, `fm_allocation_latency_ms_*`,
`fm_results_pending`, `fm_dead_letter`, `fm_hosts_up`. Logs are JSON lines on stdout (no tokens, names or bodies).

### Data and backup

The database holds match configs and results (user ids, display names). Losing it loses in-flight matches only; results
live in Nakama. Finished matches are pruned after `FM_RETENTION_DAYS`; `gave_up` dead letters are kept.
Not yet built: the account-deletion purge (`/v1/accounts/{user_id}/purge`, 04 s10.6, NET-32),
`/admin/moderation` (NET-43).

### Client crash reports (NET-41)

`POST /v1/crash` takes anonymous reports from game clients: no token, 10 requests per IP per hour (429 after that; IPv6
counts by /56; the count is in memory, restarts with the service, and an address is forgotten an hour after its last
request). Fields: `build_id`, `platform`, `signal`,
`log_tail` (<= 16 KB), `session_kind`; anything else is refused. The tail is scrubbed again before it is stored
(`src/scrub.ts`: sensitive lines are dropped whole; rules and fixtures shared with the client).

- Stored as `$FM_CRASH_DIR/client/<unix ms>-<random>.json` (default `crash/` beside `FM_DB_PATH`, on the same persistent
  volume), deleted after 30 days, at most 5,000 files (about 170 MB at worst); past that the oldest is removed. 04 s9.3 and s12
  put these in object storage: move them with the upload job when object storage exists (NET-29 / NET-44).
- Caddy must set `X-Forwarded-For` (its default, which discards a client's own value); without it every client shares
  one rate limit. The header is read only from a loopback or private peer.
- Privacy: FleetManager neither stores nor logs the IP. Do not enable Caddy access logs for `/v1/crash`.
- Read them: `ls -t $FM_CRASH_DIR/client | head` then `cat`. `/metrics` has `fm_crash_reports_total{platform,build}`.
- Clients send only when `godot/content/ui/crash.json` `url` is set to `https://fleet.<domain>/v1/crash` (empty today:
  set it with the deploy, NET-31) and the player switched on Settings > Account > Send anonymous crash reports.

### Cost

No new line: it runs on the control host of the 04 s12.4 estimate. Crash files add at most about 170 MB of its disk.
