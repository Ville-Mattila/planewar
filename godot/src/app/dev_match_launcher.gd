class_name DevMatchLauncher extends Node
## UX-66: the only script on `scenes/app/dev_match.tscn`. It does not name the sim script graph at parse time (a scene
## script that does makes the exporter leak the graph at exit, see UX-65); `DevMatch` is loaded when the scene runs.

const DEV_SCRIPT: String = "res://src/app/dev_match.gd"
const ONLINE_SCRIPT: String = "res://src/app/dev_match_online.gd"   ## APP-02: `--connect=<address>`
const SERVER_SCRIPT: String = "res://src/app/dev_match_server.gd"   ## APP-02: `--serve=<port>` (dev ENet server)


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for a: String in args:
		if a.begins_with("--serve="):
			_serve(args, int(a.get_slice("=", 1)))
			return
	var online: bool = false
	for a: String in args:
		online = online or a.begins_with("--connect=")
	var n: Node = _make(ONLINE_SCRIPT if online else DEV_SCRIPT)
	if n != null:
		n.name = "DevMatch"
		add_child(n)


func _make(path: String) -> Node:
	var s: GDScript = load(path) as GDScript
	var inst: Variant = s.new()
	return inst if inst is Node else null


func _serve(args: PackedStringArray, port: int) -> void:
	var server: Node = _make(SERVER_SCRIPT)
	server.name = "DevMatchServer"
	add_child(server)
	if ContentDB.content_set() == null:
		var loaded: Result = ContentDB.load_all()
		if not loaded.ok:
			push_error("dev_match server: %s" % loaded.message)
			get_tree().quit(1)
			return
	var res: Result = server.call(&"start", DevMatchOptions.parse(args), port, ContentDB.content_set())
	if not res.ok:
		push_error("dev_match server: %s" % res.message)
		get_tree().quit(1)
	else:
		print("dev_match server listening on %d" % port)
