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
const HTTP_NO_CONTENT: int; const HTTP_BAD_REQUEST: int; const HTTP_TOO_LARGE: int; const LOCAL_URL: String
var url: String; var timeout_s: float; var tail_max_bytes: int; var line_max_chars: int; var suspend_in_background: bool; var store: CrashStore; var tail: CrashTail
static func allowed(opted_in: bool, age_band: StringName) -> bool; static func url_ok(address: String) -> bool
func start_default() -> void; func start(dir: String, build_id: String, platform: String, require_error: bool) -> void
func set_kind(kind: StringName) -> void; func set_content_hash(hex: String) -> void; func send_pending(consent: bool) -> void
class_name CrashStore extends RefCounted   # user://crash: session.json (running), tail.log, pending.json (the report)
const SESSION: String; const TAIL: String; const PENDING: String; const SIGNAL_UNCLEAN: String; const SIGNAL_HANDLER: String; const HANDLER_MARKS: PackedStringArray; const ERROR_MARK: String
var dir: String; var tail_max_bytes: int
func begin(build_id: String, platform: String, require_error: bool) -> void; func tail_path() -> String
func note(key: String, value: String) -> void; func resume() -> void; func suspend() -> void; func pending() -> Dictionary; func discard() -> void
class_name CrashTail extends Logger        # the last tail_max_bytes of engine log, written to a file
const WRITES_PER_SECOND: int; const MSEC_PER_SECOND: int
var path: String; var max_bytes: int; var line_max_chars: int; var dirty: bool
func add_line(text: String, urgent: bool = false) -> void; func flush() -> void
class_name CrashScrub extends RefCounted
const PATTERNS: PackedStringArray; const REPLACEMENTS: PackedStringArray; const MIN_NAME_CHARS: int
static func os_user_names() -> PackedStringArray; static func scrub(text: String, names: PackedStringArray = PackedStringArray()) -> String; static func tail(text: String, max_bytes: int) -> String
```

## Invariants

- C1: nothing is sent without consent: the `crash_reports` setting (Settings, Account tab; default off, device-local) and a stored age band that is not `under_13` or empty. Without consent the pending report is deleted at the next boot, so switching the setting on never sends an earlier crash.
- C2: a report has exactly `build_id`, `platform`, `signal`, `log_tail` (scrubbed, <= 16 KB), `session_kind`; no account, device id or name.
- C3: a crash is a session that left `session.json` behind. Mobile and web remove it in the background (the OS may end the app); web also needs an `ERROR` line in the tail (a closed tab cannot be told apart).
- C4: one send per launch, after the settings load. 204 deletes the report, 400 / 413 drop it, anything else keeps it for the next launch; a newer crash replaces it. `https://` only, or loopback for tests.

## Test entry points

- `godot/test/unit/app/test_crash_store.gd`, `test_crash_reporter.gd`
- `godot/test/unit/app/crash_probe.gd` (not a suite: the client half of the end-to-end run; FleetManager side `npm run test:e2e` with `PW_E2E_GODOT`)
