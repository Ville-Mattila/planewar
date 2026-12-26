# app/crash - MODULE.md

Contract for the NET-41 client crash hook (R0 C2-24, 04 s9.3 and s12): a nested contract so `app/MODULE.md` stays <= 300
lines. A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR;
`tools/gen_module_api.py --check` must pass.

| Field | Value |
|---|---|
| Responsibility | Notice that the last session died, keep its log tail, and with consent post one anonymous report to FleetManager. |
| Lane owner tier | Sonnet |
| May depend on | everything below `app` |
| Status | NET-41 implemented; `content/ui/crash.json` `url` is empty until NET-31 deploys FleetManager, so nothing is sent yet |

## Public API

```gdscript
class_name CrashReporter extends Node     # BootRoot adds it under `App`; leaving the tree is the clean exit
signal send_finished(sent: bool)
const CONFIG: String; const DIR: String; const SETTING: StringName   # "crash_reports"
const MAX_FRAME_MS: int; const MSEC: float; static var config_path: String; static var directory: String   # test seams
const HTTP_NO_CONTENT: int; const HTTP_BAD_REQUEST: int; const HTTP_TOO_LARGE: int; const LOCAL_URL: String
var url: String; var timeout_s: float; var tail_max_bytes: int; var line_max_chars: int; var suspend_in_background: bool; var store: CrashStore; var tail: CrashTail
static func allowed(opted_in: bool, age_band: StringName) -> bool; static func url_ok(address: String) -> bool
func start_default() -> void; func start(dir: String, build_id: String, platform: String, require_error: bool) -> void
func set_kind(kind: StringName) -> void; func set_content_hash(hex: String) -> void
func send_early() -> void; func send_pending(consent: bool) -> void; func remember_consent(on: bool) -> void
class_name CrashStore extends RefCounted   # user://crash: session-<id>.json, tail-<id>.log, pending.json, consent.json
const SESSION_PREFIX: String; const TAIL_PREFIX: String; const PENDING: String; const CONSENT: String; const SIGNAL_UNCLEAN: String; const SIGNAL_HANDLER: String; const HANDLER_MARKS: PackedStringArray; const ERROR_MARK: String
var dir: String; var tail_max_bytes: int; var id: String; var alive: Callable   # id = process id; alive(marker) -> that copy still runs
func begin(build_id: String, platform: String, require_error: bool, lock_port: int = 0) -> void; func session_path() -> String; func tail_path() -> String
func note(key: String, value: String) -> void; func resume() -> void; func suspend() -> void; func finish() -> void
func pending() -> Dictionary; func discard() -> void; func remember_consent(on: bool) -> void; func last_consent() -> bool
class_name CrashTail extends Logger        # the last tail_max_bytes of engine log, written to a file
const WRITE_INTERVAL_MS: int; const DYING_MARKS: PackedStringArray
var path: String; var max_bytes: int; var line_max_chars: int; var dirty: bool; var writes: int; var clock: Callable
func add_line(text: String) -> void; func flush_due() -> void; func flush() -> void
class_name CrashScrub extends RefCounted
const MAX_LINES: int; const MAX_LINE_CHARS: int; const LINE_GONE: String; const PATH_GONE: String; const NAME_GONE: String
const MIN_NAME_CHARS: int; const LONG_RUN: int; const KEYS: PackedStringArray; const HARMLESS: PackedStringArray; const MARKS: PackedStringArray
const ENGINE_VERSION: String; const MANGLED: String; const ADDRESS_MARKS: PackedStringArray; const HOME_MARKS: PackedStringArray; const KEPT_FROM: PackedStringArray
const DIGITS: String; const LETTERS: String; const HEX: String
static func os_user_names() -> PackedStringArray; static func scrub(text: String, names: PackedStringArray = PackedStringArray()) -> String; static func tail(text: String, max_bytes: int) -> String
```

## Invariants

- C1: nothing is sent without consent: the `crash_reports` setting (Settings, Account tab; default off, device-local) and a stored age band that is not `under_13` or empty (the switch is then disabled with a reason). Without consent the pending report is deleted, so switching the setting on never sends an earlier crash. These defaults are the owner's to change.
- C2: a report has exactly `build_id`, `platform`, `signal`, `log_tail` (scrubbed, <= 16 KB), `session_kind`; no account, device id or name. Scrubbing: the OS user name is replaced; a path loses the part from the home folder to `res://` or the project folder (a backtrace frame keeps its file name and address); a line is dropped whole when a word starts or ends with a sensitive key (the harmless `StringName`, `filename` and the like apart), or it holds `@`, a session or device id, an IP address, a 32+ character id-like word (the engine version line and mangled C++ symbols apart) or over 500 characters. The server applies the same rules (`server-ops/fleet-manager/src/scrub.ts`), both held to `godot/test/fixtures/crash_scrub.json`.
- C3: a crash is a copy that left its `session-<id>.json` behind. Each running copy owns its marker and tail and holds a loopback port; a marker whose port is free is a dead copy's. A clean exit removes both files. Mobile and web remove the marker in the background (the OS may end the app); web also needs an `ERROR` line (a closed tab cannot be told apart) and has no port, so a second open tab can report the first.
- C4: `send_early` posts before the settings load when the last recorded consent was yes (a crash loop during boot is still reported, best effort); `send_pending` runs once the settings load. 204 deletes the report, 400 / 413 drop it, anything else keeps it; a newer crash replaces it. The reporter keeps the deadline itself (`timeout_s` of processed frames, at most `MAX_FRAME_MS` each, so engine start-up does not count), and a send asked while one is open runs again if that one fails. `https://` only, or loopback for tests.
- C5: the tail file is written at most once per second whatever the log rate (so up to the last second of log can be missing); the engine crash handler's end marks write at once.

## Test entry points

- `godot/test/unit/app/test_crash_store.gd`, `test_crash_reporter.gd`
- `godot/test/unit/app/test_crash_boot.gd` (the real boot scene in its own process with a late first frame, `crash_boot_probe.gd`)
- `godot/test/unit/app/crash_probe.gd` (not a suite: the client half of the end-to-end run; FleetManager side `npm run test:e2e` with `PW_E2E_GODOT`)
