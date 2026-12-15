class_name BootLauncher extends Node
## The only script on `scenes/app/boot.tscn` (the main scene). It does not name `BootRoot` at parse time: boot reaches
## the autoloads (`ContentDB`, `Log`, `App`), which do not compile under `validate_scenes.gd`'s `-s` mode; `BootRoot`
## is loaded when the scene runs (same pattern as `DevMatchLauncher`).

const ROOT_SCRIPT: String = "res://src/app/boot_root.gd"

var root: Node = null


func _ready() -> void:
	var s: GDScript = load(ROOT_SCRIPT) as GDScript
	var inst: Variant = s.new()
	if inst is Node:
		root = inst
		root.name = "BootRoot"
		add_child(root)
