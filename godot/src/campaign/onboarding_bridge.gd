class_name OnboardingBridge extends RefCounted
## Feeds a running mission's objective states and result into the tutorial prompter (UX-36; `campaign` may depend on `ui`).


static func sync(prompter: OnboardingPrompter, states: Array[ObjectiveState], result: MissionRuntime.Result) -> void:
	for o: ObjectiveState in states:
		if o.status == ObjectiveState.Status.DONE:
			prompter.objective_done(o.id)
		elif o.progress > 0.0:
			prompter.objective_progress(o.id, o.progress)
	if result == MissionRuntime.Result.WON:
		prompter.finish("completed")
	elif result == MissionRuntime.Result.LOST:
		prompter.finish("failed")
