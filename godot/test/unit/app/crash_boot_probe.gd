extends SceneTree
## NET-41, not a test suite: the real boot scene with its first frame held back, run as its own process by
## `test_crash_boot.gd`. `-- --dir=user://... --delay-ms=N`. The dir holds the crash config (`crash.json`), the boot
## prefs and settings (`settings.cfg`) and the pending crash bookkeeping.
## timing: runaway guards only (R0 B.17 A-97)

const WAIT_MS: int = 20000

var _sent: Array = []


func _initialize() -> void:
	var args: Dictionary = {}
	for a: String in OS.get_cmdline_user_args():
		args[a.get_slice("=", 0)] = a.substr(a.find("=") + 1)
	var dir: String = str(args.get("--dir", ""))
	CrashReporter.directory = dir
	CrashReporter.config_path = dir.path_join("crash.json")
	var launcher: Node = (load("res://scenes/app/boot.tscn") as PackedScene).instantiate()
	var _r: int = launcher.ready.connect(_on_boot_ready.bind(launcher, dir, str(args.get("--delay-ms", "0")).to_int()))
	root.add_child(launcher)


## Runs after `BootRoot._ready` (the early send is asked) and before the first processed frame. No app class is named
## here: in a `-s` script that would compile the autoload users before the autoloads exist.
func _on_boot_ready(launcher: Node, dir: String, delay_ms: int) -> void:
	var boot_root: Node = launcher.get("root")
	var boot: Node = boot_root.get("boot")
	var prefs: RefCounted = load("res://src/app/boot_prefs.gd").new(dir.path_join("settings.cfg"))
	prefs.call("load_file")
	boot.set("benchmark_enabled", false)
	boot.set("settings_path", dir.path_join("settings.cfg"))
	boot.set("prefs", prefs)
	boot_root.get("crash").connect("send_finished", func(sent: bool) -> void: _sent.append(sent))
	OS.delay_msec(delay_ms)
	_report.call_deferred(dir)


func _report(dir: String) -> void:
	var deadline: int = Time.get_ticks_msec() + WAIT_MS
	while _sent.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	var out: FileAccess = FileAccess.open(dir.path_join("result.txt"), FileAccess.WRITE)
	out.store_string(str(_sent))
	out.close()
	quit()
