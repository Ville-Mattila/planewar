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
| `FM_CERT_DOMAINS` | no | comma list of public names (`fleet.<domain>,gh1.eu.<domain>`) whose certificate expiry is exported; checked hourly on 443. Unset = no certificate is watched (`pw-cert` cannot fire; FleetManager logs `cert_domains_unset` once) |
| `FM_OPS_DIR` | no | where `log-upload.stamp` and `restore-drill.stamp` are; default beside `FM_DB_PATH` |

One FleetManager signs for one region's keys (v1: `eu-central`).

### Exposure

- Caddy publishes `fleet.<domain>` -> 8080. It must require the deploy script's client certificate on `/v1/hosts/*`
  (04 s9.3) and set `X-Forwarded-For` (its default): `/metrics` answers only a loopback caller without that header.
- The FleetAgent relay (`relay_url`, see below) listens on the private network only; it is plain HTTP with the host secret.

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

`register` answers 204, or `200 {drain_requested, lost: [process_token_hash]}` when the host is draining or a listed
process's match was given up (`CRASHED`, or aborted by the process itself). The relayed allocation carries
`process_token_hash`, so it cannot land on a newer process of the slot.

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

## Observability (`observability/`, NET-35; 04 s14)

| Signal | Source | Read it |
|---|---|---|
| Match logs | JSON lines on a match process's stdout, filed by journald under its tag | `journalctl -t <tag> -o cat`; one match: `journalctl -u planewar-fleet-agent -o cat \| grep '"match_id":"<id>"'` |
| How a match went | its `match_summary` line | `... \| grep '"event":"match_summary"'` |
| Match metrics | process -> FleetAgent `POST /slots/<n>/metrics` -> `GET /metrics` on `FA_BIND:FA_PORT` | Prometheus scrapes the agent over the private network |
| Fleet metrics | FleetManager `GET /metrics` (loopback only) | Prometheus on the control host |
| Dashboard | `observability/dashboard.json` | import into Grafana |
| Alerts | `observability/alerts.json` | copy to Grafana `provisioning/alerting/` |

In a `match_summary`, `reconnects` counts every seat taken again: a return by secret or new join token, a seat
taken after its player QUIT, and a first join whose WELCOME was lost.

Both files expect a Prometheus data source with uid `planewar-prometheus`. Scrape jobs: every game host's
`<private ip>:32900`, FleetManager (loopback: Prometheus shares its network namespace), Nakama `:9100`. A scrape
interval of 10 s (the warm-pool alert looks for 30 s).

Alerts and what to do:

| Alert (uid) | Condition | First look |
|---|---|---|
| `pw-no-warm` | `fm_warm` 0 for 30 s (also when FleetManager is silent) | `GET /v1/fleet`; agent log for `spawn_failed`, drain state |
| `pw-slow-tick` | a match's p95 tick > 25 ms for 2 min | the tick-by-phase panel names the phase; host load |
| `pw-dead-letter` | `fm_dead_letter` > 0 for 10 min | the dead-letter row under Operations; Nakama's log |
| `pw-host-down` | a configured host not registered for 1 min | the host, `systemctl status planewar-fleet-agent` |
| `pw-cert` | a certificate expires within 7 days, or was never readable | Caddy's log on that name |
| `pw-disk-game` / `pw-disk-control` | disk > 80 % | state directory bounds below; journald size |
| `pw-log-upload-game` / `-control` | no `log-upload.stamp` touch for 26 h (paused until NET-44) | the upload timer (NET-44) |
| `pw-restore-drill` | no `restore-drill.stamp` touch for 35 days (paused until NET-44) | run the restore drill (NET-44) |

The stamps are written by jobs NET-44 builds (the upload job touches `log-upload.stamp` in `FA_STATE_DIR` on a game host
and `FM_OPS_DIR` on the control host, readable by the service; the drill touches `restore-drill.stamp`). Until those jobs
exist the three alerts ship paused (`isPaused: true` in `alerts.json`): NET-44 switches them on when it adds the jobs.

Local check without Godot: `npm test` (`test/observability_test.ts`). With Godot, a soak behind a real agent:
`GODOT_BIN=... node --experimental-strip-types --no-warnings test/soak_metrics.ts <out dir>` writes the log lines and both
scrapes.

Cost: no new line; Prometheus and Grafana run on the control host of the 04 s12.4 estimate (NET-31 deploys them).

## FleetAgent (`fleet-manager/`, `--role agent`, NET-29)

A systemd service on each game host (`fleet-agent/planewar-fleet-agent.service`). It keeps `FA_MAX_ACTIVE` + 1 match
processes (one per slot, at most 7), registers them with FleetManager every 5 s and after every change, serves the
allocation relay, uploads crash bundles and replays the result spool.

- A process that exits is replaced after 100 ms. A slot is refilled only after its process is gone, so there are never
  more than 7 processes; the agent refuses a seventh match itself. Processes that end before opening their port (any
  exit code) back off (1 s doubling to 30 s) after the second time; one that never opens it is ended after 60 s. A spawn
  that fails (full disk, missing binary) is logged as `spawn_failed` and retried the same way; running matches go on.
- Drain (`POST /v1/hosts/<host>/drain` on FleetManager) reaches the agent in the next register answer: warm processes
  get SIGTERM and are not replaced, processes with a match keep playing and are not replaced when they end. `/undrain`
  refills. A restarted agent registers before it starts processes, so a drained host stays empty.
- A process of a given-up match is ended (SIGKILL, crash bundle) when it stops answering HTTP on its port (two checks),
  or `FA_LOST_KILL_AFTER_S` (default 3000) after the loss in any case. One that still answers may yet deliver its result.
- Restarting or stopping the agent ends every match on the host. Drain first and wait for `playing` 0.

### Install

1. Node 22 (>= 22.13) as `/usr/local/bin/node`. Debian bookworm's own package is Node 18.
2. User `planewar` (no login). Copy `fleet-manager/src` to `/opt/planewar/agent/src`, the server release to
   `/opt/planewar/<version>/`.
3. `/etc/planewar/agent.env` from `fleet-agent/agent.env.example`, owner root, mode 0600.
4. Copy the unit to `/etc/systemd/system/`, then `systemctl enable --now planewar-fleet-agent`.
5. Firewall: `FA_PORT` (32900) from the control host and local Caddy only; 04 s12.2 for the game ports.
6. Caddy: `/health` -> `FA_BIND:FA_PORT`.

### Environment

| Variable | Secret | Content |
|---|---|---|
| `FA_HOST` | no | the name in `FM_HOSTS` |
| `FA_AGENT_SECRET` | yes | the value of FleetManager's `FM_AGENT_SECRET_<NAME>` |
| `FA_FM_URL` | no | `https://fleet.<domain>`; plain http is accepted on loopback only, the same for `PW_REPLAY_UPLOAD_URL` |
| `FA_BIND`, `FA_PORT` | no | the relay: the private IP and 32900 (default `127.0.0.1:32900`) |
| `FA_SERVER_CMD` | no | JSON array that starts a match process; the agent appends `--role server --pool-slot N` |
| `FA_VERSION`, `FA_CONTENT_HASH` | no | of the unpacked release (64 hex); change both on every deploy |
| `FA_MAX_ACTIVE` | no | default 6; 4 on shared vCPU, matching `max_active` in `FM_HOSTS` |
| `FA_STATE_DIR` | no | default `/var/lib/planewar`: `spool/`, `crash/`, `replay/` |
| `FA_CONTROL_PORT_BASE` | no | default 32000: match process N listens on 127.0.0.1:32000+N |
| `FA_LOST_KILL_AFTER_S` | no | default 3000 |
| `PW_REPLAY_UPLOAD_URL`, `PW_REPLAY_UPLOAD_TOKEN` | token yes | optional; handed to the match processes, which upload their finished replay. Without the URL the files stay until the bounds below |
| `PW_JOIN_KEY_CURRENT`, `PW_JOIN_KEY_PREVIOUS` | yes | as on FleetManager; handed to the match processes |
| `FA_S3_ENDPOINT`, `FA_S3_REGION`, `FA_S3_BUCKET` | no | object storage, path-style (`<endpoint>/<bucket>/<key>`) |
| `FA_S3_ACCESS_KEY`, `FA_S3_SECRET_KEY` | yes | a key that may only write under `crash/` |

Key rotation: the agent reads the keys at start, so per host: drain, wait, edit `agent.env`, restart, undrain; then
FleetManager.

### Match process contract (the other side is NET-30)

A process's environment holds nothing of the agent's secrets, only what is below. That is a matter of the environment
only: match processes run as the agent's user, so they can read its state directory and `/proc/<agent pid>/environ`.

| Variable | Content |
|---|---|
| `PW_PROCESS_TOKEN` | bearer for its FleetManager calls; also what the agent sends it |
| `PW_METRICS_URL` | where it pushes its metrics every 5 s (the agent's own listener, bearer `PW_PROCESS_TOKEN`) |
| `PW_FM_URL`, `PW_HOST` | FleetManager base URL, host name |
| `PW_CONTROL_PORT` | listen here on 127.0.0.1 |
| `PW_SPOOL_DIR` | undeliverable results |
| `PW_REPLAY_DIR` | its own directory |
| `PW_JOIN_KEY_CURRENT`, `PW_JOIN_KEY_PREVIOUS` | JoinToken keys |
| `PW_REPLAY_UPLOAD_URL`, `PW_REPLAY_UPLOAD_TOKEN` | if set on the agent |

- Readiness is a plain TCP connect to `PW_CONTROL_PORT` (nothing is sent): open it when pre-warmed, which makes the
  process allocatable, and keep it open until exit.
- Liveness is `GET /health` without a bearer, asked of a process whose match was given up. Answer it (any status), also
  during a match: silence is how a hung process is recognised.
- `POST /allocate`, `Authorization: Bearer <PW_PROCESS_TOKEN>`, body `{config, blocks}`: 2xx takes the match (within
  2.5 s), 400 / 422 refuse the config and the process stays warm; anything else gets the process killed.
- Replay: written to `<PW_REPLAY_DIR>/<match_id>.pwr.part` while the match runs, renamed to `.pwr` when finished
  (`ReplayWriter`). The process deletes its local replay once the upload is confirmed.
- Result (R0 A-215): in the tick the match ends, before the first POST, the process writes
  `<PW_SPOOL_DIR>/<match_id>.json.tmp` and renames it to `.json` (content: the result body). It posts for up to 600 s,
  deletes the file on a 2xx, and exits with the file in place after that window or on 400 / 409 / 413. The agent may
  deliver the file at any time, also while the process runs: FleetManager keeps the first valid result per match id.
  The agent never reads a `.json.tmp`.
- Exit 0 after `REPORTED` or a reported abort. Any other exit is a crash. Flush stdout on every line, or a crash loses
  the last ones (Godot: `application/run/flush_stdout_on_print`, off by default in release builds).
- An agent stop or a drain sends SIGTERM and SIGKILL 5 s later. No result is expected from a process stopped that way
  before its match has ended; from the end on, the result is in the spool.

### State directory

The agent creates it for its own user only (`StateDirectoryMode=0700`; spool and replays hold user ids and chat). Every
minute, and at start, it is held to these bounds; they are a safety net, not the normal way files go away.

| Directory | Normally emptied by | Bound |
|---|---|---|
| `replay/<tag>/` | the process after its upload; the agent once a crash bundle holds the replay | 14 days, 4 GB, oldest first; never that of a live process or of a bundle being written |
| `spool/`, `spool/rejected/` | delivery | 14 days, 100 MB, refused results first |
| `crash/` | upload | 30 days, 50 bundles, 2 GB, oldest first |

A pruned file is logged (`replay_pruned`, `spool_pruned`, `crash_bundle_dropped`). Each of the three bounds can drop
something that was never delivered: a result still undelivered after 14 days or over 100 MB, a replay the process could
not upload, a bundle object storage did not take. A crash bundle that cannot be written is tried 3 times, 30 s apart;
after that its replay falls under the `replay/` bound like any other.

A spooled result is retried while FleetManager is unreachable. One it will not take (400, 404, 409, 413, or 401 for a
match it no longer has) moves to `spool/rejected/` with one `spool_replayed` line naming the status. While the agent's
own registers are refused, a 401 is a secret problem and the result stays.

### Operations

| Task | Command |
|---|---|
| State | `curl http://<FA_BIND>:32900/health` -> `{ok, warm, active, draining}` |
| Agent log | `journalctl -u planewar-fleet-agent` (includes every process) |
| One process | `journalctl -t <tag>` (tag `pw-match-<host>-<slot>-<hex>`, in the `process_spawned` line) |
| Bundles not yet uploaded | `ls /var/lib/planewar/crash` (retried every 5 s) |
| Refused results | `ls /var/lib/planewar/spool/rejected` |

Crash bundles: `crash/<match_id>/journal.log` (last 2,000 lines, tokens and keys redacted) and the replay as it was,
`replay.pwr.part` (unfinished gzip stream) or `replay.pwr`; a process
without a match goes under `crash/unallocated/<time>-<tag>/`, at most one per slot per 10 minutes. Set a bucket
lifecycle rule: delete `crash/` after 30 days (04 s12.1).

### Check on a real host (not covered by CI)

- [ ] `systemd-cat` / `journalctl -t <tag>` work as user `planewar`: kill a process, the bundle in the bucket holds its
      own lines (group `systemd-journal`).
- [ ] No "Suppressed N messages" in the journal under load (`LogRateLimitIntervalSec=0` took effect).
- [ ] The last lines before a real Godot crash are in the bundle (stdout flush).
- [ ] The object storage accepts the signed PUT; the lifecycle rule exists.
- [ ] A killed process is warm again within seconds (the agent spawns within 1 s; pre-warm time is the engine's).
- [ ] `systemctl stop` ends every match process; a reboot brings the pool back.
- [ ] FleetManager reaches the relay over the private network; the public interface does not.
- [ ] 6 matches plus the spare fit in RAM (~180 MB warm, 512 MB playing, 04 s9.2).

### Cost

No new line: the agent runs on the game host, and crash bundles are inside the object storage row of 04 s12.4.
