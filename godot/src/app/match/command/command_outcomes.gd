class_name CommandOutcomes extends RefCounted
## APP-05: every command of the command layer goes out here and gets one outcome, shown once: accepted (only then does
## the caller say so), refused with its reason, or no answer. Offline the answer is immediate; online it comes from
## `OnlineMatchController.ledger`, also for commands other parts sent through the same controller.

var controller: MatchController = null
var refuse: Callable = Callable()          ## Callable(text): the line that says why a command did not happen

var _accepted: Dictionary[int, Callable] = {}
var _failed: Dictionary[int, Callable] = {}


func bind(p_controller: MatchController) -> void:
	controller = p_controller
	var online: OnlineMatchController = controller as OnlineMatchController
	if online != null:
		ScreenKit.on(online.ledger.answered, _on_answered)


## `accepted` () runs once the command is accepted. `failed` (CommandResult, null for no answer) replaces the default
## reason line of a refusal and cleans up after no answer. True when the command was accepted or sent.
func submit(cmd: Command, accepted: Callable = Callable(), failed: Callable = Callable()) -> bool:
	var r: CommandResult = controller.submit(cmd)
	if r.code != CommandResult.Code.ACCEPTED:
		_reject(r, failed)
		return false
	var online: OnlineMatchController = controller as OnlineMatchController
	if online == null:
		_run(accepted)
		return true
	_accepted[online.sent_seq()] = accepted
	_failed[online.sent_seq()] = failed
	return true


func _on_answered(seq: int, kind: int, outcome: int, code: int, detail: int) -> void:
	var accepted: Callable = _accepted.get(seq, Callable())
	var failed: Callable = _failed.get(seq, Callable())
	var _a: bool = _accepted.erase(seq)
	var _b: bool = _failed.erase(seq)
	if kind == Command.Kind.POSSESS:
		return   # `possess_rejected` tells that story
	match outcome:
		CommandLedger.Outcome.ACCEPTED:
			_run(accepted)
		CommandLedger.Outcome.REFUSED:
			var r: CommandResult = CommandResult.new()
			r.code = code as CommandResult.Code
			r.reject = detail
			_reject(r, failed)
		CommandLedger.Outcome.NO_ANSWER:
			_tell(TranslationServer.translate(&"ui.cmd.no_answer"))
			if failed.is_valid():
				failed.call(null)


func _reject(r: CommandResult, failed: Callable) -> void:
	if failed.is_valid():
		failed.call(r)
	else:
		_tell(CommandOrders.refusal(r.code))


func _run(c: Callable) -> void:
	if c.is_valid():
		c.call()


func _tell(text: String) -> void:
	if refuse.is_valid():
		refuse.call(text)
