class_name OnboardingSignals extends RefCounted
## Turns the tick's SimEvents into the prompter's transient signals (06 s12, UX-36). Mission objectives are fed through
## `campaign` (OnboardingBridge); camera, alert jump and pitch come from the host.


static func from_events(events: Array[SimEvent], view: SimView, slot: int) -> Array[StringName]:
	var out: Array[StringName] = []
	for e: SimEvent in events:
		match e.kind:
			SimEvent.Kind.POSSESSED:
				if e.b == slot:
					out.append(&"event:possessed")
			SimEvent.Kind.RELEASED:
				if e.b == slot:
					out.append(&"event:released")
			SimEvent.Kind.LOCK_BROKEN:
				if view.owner(e.b) == slot:     # a = shooter, b = the target that escaped
					out.append(&"event:lock_broken")
	return out


static func feed(prompter: OnboardingPrompter, events: Array[SimEvent], view: SimView, slot: int) -> void:
	for n: StringName in from_events(events, view, slot):
		prompter.notify(n)
