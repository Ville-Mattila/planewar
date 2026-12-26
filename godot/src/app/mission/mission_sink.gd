class_name MissionSink extends CommandSinkBase
## APP-03: the `CommandSinkBase` of a `MissionRuntime` hosted in process: its Commands go to the world as a peer's do.

var world: SimWorld = null


func _init(p_world: SimWorld) -> void:
	world = p_world


func submit(cmd: Command) -> CommandResult:
	return world.apply_command(cmd)
