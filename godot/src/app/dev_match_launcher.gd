class_name DevMatchLauncher extends Node
## UX-66: the only script on `scenes/app/dev_match.tscn`. It does not name the sim script graph at parse time (a scene
## script that does makes the exporter leak the graph at exit, see UX-65); `DevMatch` is loaded when the scene runs.

const DEV_SCRIPT: String = "res://src/app/dev_match.gd"


func _ready() -> void:
	var s: GDScript = load(DEV_SCRIPT) as GDScript
	var n: Node = s.new() as Node
	n.name = "DevMatch"
	add_child(n)
