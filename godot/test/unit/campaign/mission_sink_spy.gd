class_name MissionSinkSpy extends CommandSinkBase
## Remembers every submitted Command (GD-29 tests).

var submitted: Array[Command] = []


func submit(cmd: Command) -> CommandResult:
	submitted.append(cmd)
	var r: CommandResult = CommandResult.new()
	r.code = CommandResult.Code.ACCEPTED
	return r
