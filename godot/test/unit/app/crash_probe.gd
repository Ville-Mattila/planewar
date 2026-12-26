extends SceneTree
## NET-41 end-to-end probe, not a test suite: driven by server-ops/fleet-manager/test/crash_client_e2e.ts.
## `-- --mode=crash|fault|send|quit --dir=user://... --url=http://127.0.0.1:...`. `crash` kills its own process mid-session, `fault` dies in the engine crash handler,
## `send` posts what that left (consent given), `quit` is a session that ends cleanly.

var _reporter: CrashReporter = null


func _initialize() -> void:
	await process_frame
	var args: Dictionary = {}
	for a: String in OS.get_cmdline_user_args():
		args[a.get_slice("=", 0)] = a.substr(a.find("=") + 1)
	print("probe: dir=", ProjectSettings.globalize_path(str(args.get("--dir", "user://crash_probe"))))
	_reporter = CrashReporter.new()
	root.add_child(_reporter)
	_reporter.url = str(args.get("--url", ""))
	_reporter.start(str(args.get("--dir", "user://crash_probe")), "0.1.0+0", OS.get_name().to_lower(), false)
	match str(args.get("--mode", "")):
		"crash":
			print("probe: about to die, user C:/Users/probe-person/file and probe@example.com")
			push_error("probe: forced crash")
			_reporter.tail.flush()
			var _k: Error = OS.kill(OS.get_process_id())
		"fault":
			OS.crash("probe: engine crash")
		"send":
			var _c: int = _reporter.send_finished.connect(_on_sent)
			_reporter.send_pending(true)
			if _reporter.store.pending().is_empty():
				print("probe: nothing pending")
				quit(0)
		_:
			quit(0)


func _on_sent(sent: bool) -> void:
	print("probe: sent=%s" % sent)
	quit(0 if sent else 1)
