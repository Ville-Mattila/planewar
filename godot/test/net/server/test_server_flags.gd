extends GdUnitTestSuite
## NET-15: server/main.gd flags (04 s7, s9.2, s12.2): `--role server --pool-slot N [--enet-port P] [--ws-port P]`, port
## defaults 30000 + N / 31000 + N, `--flag=value` form, FleetAgent's engine-argument list cut at `--role`, and every bad
## command line refused with a reason (never a silent default). main.tscn instantiates with the flag holder unset.


func test_pool_slot_alone_takes_the_04_port_plan() -> void:
	var f: ServerFlags = ServerFlags.parse(PackedStringArray(["--role", "server", "--pool-slot", "3"]))
	assert_bool(f.ok()).is_true()
	assert_str(String(f.role)).is_equal("server")
	assert_int(f.pool_slot).is_equal(3)
	assert_int(f.enet_port).is_equal(30003)
	assert_int(f.ws_port).is_equal(31003)


func test_explicit_ports_and_inline_values() -> void:
	var f: ServerFlags = ServerFlags.parse(PackedStringArray(["--role=server", "--pool-slot=6", "--enet-port", "40000",
			"--ws-port=0"]))
	assert_bool(f.ok()).is_true()
	assert_int(f.pool_slot).is_equal(6)
	assert_int(f.enet_port).is_equal(40000)
	assert_int(f.ws_port).is_equal(0)


func test_engine_arguments_are_cut_at_role() -> void:
	var all: PackedStringArray = PackedStringArray(["--headless", "--path", "/opt/planewar/1.0", "--role", "server",
			"--pool-slot", "0"])
	var f: ServerFlags = ServerFlags.parse(ServerFlags.from_role(all))
	assert_bool(f.ok()).is_true()
	assert_int(f.enet_port).is_equal(30000)
	assert_bool(ServerFlags.from_role(PackedStringArray(["--headless"])).is_empty()).is_true()


func test_bad_command_lines_are_refused_with_a_reason() -> void:
	var bad: Array[PackedStringArray] = [
		PackedStringArray([]),
		PackedStringArray(["--role", "client", "--pool-slot", "0"]),
		PackedStringArray(["--role", "server"]),
		PackedStringArray(["--role", "server", "--pool-slot", "7"]),
		PackedStringArray(["--role", "server", "--pool-slot", "x"]),
		PackedStringArray(["--role", "server", "--pool-slot", "1", "--enet-port", "70000"]),
		PackedStringArray(["--role", "server", "--pool-slot", "1", "--enet-port", "5000", "--ws-port", "5000"]),
		PackedStringArray(["--role", "server", "--pool-slot", "1", "--verbose", "1"]),
		PackedStringArray(["--role", "server", "--pool-slot"]),
		PackedStringArray(["--role", "server", "stray", "--pool-slot", "1"]),
	]
	for args: PackedStringArray in bad:
		var f: ServerFlags = ServerFlags.parse(args)
		assert_bool(f.ok()).override_failure_message("accepted %s" % str(args)).is_false()
		assert_str(f.error).is_not_empty()


func test_main_scene_instantiates_without_a_session() -> void:
	var packed: PackedScene = load("res://src/server/main.tscn")
	assert_object(packed).is_not_null()
	var n: Node = packed.instantiate()
	assert_object(n).is_instanceof(ServerMain)
	var m: ServerMain = n as ServerMain
	assert_object(m.session).is_null()
	m.free()
