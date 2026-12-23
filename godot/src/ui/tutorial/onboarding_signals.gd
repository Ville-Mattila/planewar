class_name OnboardingSignals extends RefCounted
## Turns the tick's SimEvents into the prompter's transient signals (06 s12, UX-36). Mission objectives are fed through
## `campaign` (OnboardingBridge); camera, alert jump and pitch come from the host. Possess / release count only for towers
## (M3 "possess the Autocannon"), so that leaving or entering a ship never completes a tower beat.

const KIND_STRUCTURE: int = 0       ## EntityStore.K_STRUCTURE (SimView.def_kind): towers are structures; test-pinned


static func from_events(events: Array[SimEvent], view: SimView, slot: int) -> Array[StringName]:
	var out: Array[StringName] = []
	for e: SimEvent in events:
		match e.kind:
			SimEvent.Kind.POSSESSED:
				if e.b == slot and view.def_kind(e.a) == KIND_STRUCTURE:
					out.append(&"event:possessed_tower")
			SimEvent.Kind.RELEASED:
				var kind: int = view.def_kind(e.a)     # < 0: destroyed; the prompter ignores it unless in a tower
				if e.b == slot and (kind == KIND_STRUCTURE or kind < 0):
					out.append(&"event:released_tower")
			SimEvent.Kind.LOCK_BROKEN:
				if view.owner(e.b) == slot:     # a = shooter, b = the target that escaped
					out.append(&"event:lock_broken")
	return out


static func feed(prompter: OnboardingPrompter, events: Array[SimEvent], view: SimView, slot: int) -> void:
	for n: StringName in from_events(events, view, slot):
		prompter.notify(n)
